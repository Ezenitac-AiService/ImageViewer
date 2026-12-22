import Foundation
import ImageViewerCore
import os

/// Runs one batch kind over `n` items, item by item, cooperatively cancellable between items,
/// with progress shown only after `1 s` and a full rollback on cancel or failure
/// (`018` FR-015a, data-model.md §7, contract C7).
@MainActor
public final class BatchOperationRunner: ObservableObject {
    public enum Kind: String, Sendable {
        case trash, move, copy, group
        /// Undo of a multi-item action and multi-item tagging (FR-015b): progress, but no Cancel.
        case undo, tag
    }

    public enum State: Equatable, Sendable {
        case idle
        case running(done: Int, total: Int)
        case cancelling
        case failing
        case completed
        case rolledBack
        case rollbackFailed([String])
    }

    public enum Outcome<Done: Sendable>: Sendable {
        case completed([Done])
        /// `failedItemName` is nil when the user cancelled.
        case rolledBack(failedItemName: String?, error: Error?)
        /// The rollback stopped at a failing step; both errors are reported, nothing is deleted.
        case rollbackFailed([String])
    }

    @Published public private(set) var state: State = .idle
    @Published public private(set) var kind: Kind?
    /// True once a running batch has taken longer than `progressDelay`.
    @Published public private(set) var isProgressVisible = false

    public let progressDelay: Duration
    private let clock: MonotonicClock
    private var cancelRequested = false
    private var startedAt: ContinuousClock.Instant

    /// Undo and tagging cannot be cancelled: stopping midway would leave a mixed state (FR-015b).
    public var canCancel: Bool { kind != .undo && kind != .tag }

    public init(clock: MonotonicClock = SystemMonotonicClock(), progressDelay: Duration = .seconds(1)) {
        self.clock = clock
        self.startedAt = clock.now()
        self.progressDelay = progressDelay
    }

    public var isRunning: Bool {
        switch state {
        case .running, .cancelling, .failing: return true
        default: return false
        }
    }

    public var progress: (done: Int, total: Int)? {
        if case .running(let done, let total) = state { return (done, total) }
        return nil
    }

    /// Requests a cooperative cancel; it takes effect before the next item.
    public func cancel() {
        guard isRunning, canCancel else { return }
        cancelRequested = true
        state = .cancelling
    }

    /// `perform`, `rollback`, and `finalRollback` run off the main actor, one item at a time, so
    /// progress and Cancel stay responsive while a single slow item is in flight (T070).
    public func run<Item: Sendable, Done: Sendable>(
        kind: Kind,
        items: [Item],
        name: (Item) -> String,
        perform: @escaping @Sendable (Item) throws -> Done,
        rollback: @escaping @Sendable (Done) throws -> Void,
        finalRollback: (@Sendable () throws -> Void)? = nil
    ) async -> Outcome<Done> {
        self.kind = kind
        cancelRequested = false
        isProgressVisible = false
        let start = clock.now()
        var done: [Done] = []
        state = .running(done: 0, total: items.count)
        let ticker = Task { @MainActor [weak self, progressDelay] in
            // The clock decides; the sleep only wakes this up once the delay may have passed.
            try? await Task.sleep(for: progressDelay + .milliseconds(5))
            guard !Task.isCancelled else { return }
            self?.showProgressIfDue(since: start)
        }
        defer {
            ticker.cancel()
            isProgressVisible = false
        }

        for item in items {
            await Task.yield()
            if cancelRequested || Task.isCancelled {
                return await rollBack(done, rollback: rollback, finalRollback: finalRollback, failedName: nil, error: nil)
            }
            do {
                done.append(try await Self.offMain { try perform(item) })
            } catch {
                state = .failing
                return await rollBack(done, rollback: rollback, finalRollback: finalRollback,
                                      failedName: LogRedactor.sanitize(name(item)), error: error)
            }
            if cancelRequested {
                return await rollBack(done, rollback: rollback, finalRollback: finalRollback, failedName: nil, error: nil)
            }
            state = .running(done: done.count, total: items.count)
            showProgressIfDue(since: start)
        }
        state = .completed
        return .completed(done)
    }

    // MARK: Undo and tagging (FR-015b)

    /// Claims the runner for `performAll`, so no other file action can start before the caller has
    /// applied the results and called `finish()`. Returns `false` while something else runs.
    func begin(_ kind: Kind, total: Int) -> Bool {
        guard !isRunning else { return false }
        self.kind = kind
        cancelRequested = false
        isProgressVisible = false
        startedAt = clock.now()
        state = .running(done: 0, total: total)
        return true
    }

    /// Runs every item off the main actor and keeps going after a failure. `prepare` runs first,
    /// also off the main actor, for work that needs the whole list.
    func performAll<Item: Sendable, Context: Sendable, Done: Sendable>(
        _ items: [Item],
        prepare: @escaping @Sendable ([Item]) -> Context,
        perform: @escaping @Sendable (Int, Item, Context) throws -> Done
    ) async -> [Result<Done, Error>] {
        let counter = ProgressCounter()
        let total = items.count
        let ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self, self.isRunning else { return }
                let done = counter.value
                if self.state != .running(done: done, total: total) { self.state = .running(done: done, total: total) }
                self.showProgressIfDue(since: self.startedAt)
            }
        }
        defer { ticker.cancel() }
        return await Task.detached(priority: .userInitiated) {
            let context = prepare(items)
            return items.enumerated().map { index, item in
                autoreleasepool {
                    defer { counter.increment() }
                    return Result { try perform(index, item, context) }
                }
            }
        }.value
    }

    /// Ends a `begin`: other file actions are available again.
    func finish() {
        isProgressVisible = false
        state = .completed
    }

    private func showProgressIfDue(since start: ContinuousClock.Instant) {
        guard isRunning, !isProgressVisible, start.duration(to: clock.now()) > progressDelay else { return }
        isProgressVisible = true
    }

    private nonisolated static func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated, operation: work).value
    }

    private func rollBack<Done: Sendable>(
        _ done: [Done],
        rollback: @escaping @Sendable (Done) throws -> Void,
        finalRollback: (@Sendable () throws -> Void)?,
        failedName: String?,
        error: Error?
    ) async -> Outcome<Done> {
        var errors: [String] = []
        if let failedName, let partial = error as? PartialCopyError {
            // The failed item could not be cleaned up: stop here and report both errors (T084).
            errors = partial.descriptions.map { "\(failedName): \($0)" }
            state = .rollbackFailed(errors)
            return .rollbackFailed(errors)
        }
        if let failedName, let error { errors.append("\(failedName): \(Self.describe(error))") }
        for item in done.reversed() {
            do {
                try await Self.offMain { try rollback(item) }
            } catch let rollbackError {
                errors.append(Self.describe(rollbackError))
                state = .rollbackFailed(errors)
                return .rollbackFailed(errors)
            }
        }
        if let finalRollback {
            do {
                try await Self.offMain(finalRollback)
            } catch let rollbackError {
                errors.append(Self.describe(rollbackError))
                state = .rollbackFailed(errors)
                return .rollbackFailed(errors)
            }
        }
        state = .rolledBack
        return .rolledBack(failedItemName: failedName, error: error)
    }

    nonisolated static func describe(_ error: Error) -> String {
        if let error = error as? FileOrganizationError { return "\(error)" }
        if let error = error as? TrashDeletionError { return "\(error)" }
        return "failed"
    }
}

/// Items finished so far, written off the main actor and read by the progress ticker.
private final class ProgressCounter: Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)
    func increment() { count.withLock { $0 += 1 } }
    var value: Int { count.withLock { $0 } }
}
