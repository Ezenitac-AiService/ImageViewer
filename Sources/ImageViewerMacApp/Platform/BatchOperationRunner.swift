import Foundation
import ImageViewerCore
import os

/// One item a rollback could not deal with, and why (`018` T102). Views localize the reason.
public struct BatchFailure: Equatable, Sendable {
    public enum Reason: Equatable, Sendable {
        case organize(FileOrganizationError)
        case trash(TrashDeletionError)
        case other
    }

    /// Redacted basename.
    public let itemName: String
    public let reason: Reason

    public init(itemName: String, error: Error) {
        self.itemName = LogRedactor.sanitize(itemName)
        if let error = error as? FileOrganizationError { reason = .organize(error) }
        else if let error = error as? TrashDeletionError { reason = .trash(error) }
        else { reason = .other }
    }
}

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
        case rollbackFailed([BatchFailure])
        case timedOutUnverified
        case rollbackUnverified

        public var isRunning: Bool {
            switch self {
            case .running, .cancelling, .failing: return true
            default: return false
            }
        }
    }

    public struct Progress: Equatable, Sendable {
        public let done: Int
        public let total: Int
    }

    public enum Outcome<Done: Sendable>: Sendable {
        case completed([Done])
        /// `failedItemName` is nil when the user cancelled.
        case rolledBack(failedItemName: String?, error: Error?)
        /// The rollback stopped at a failing step; both errors are reported, nothing is deleted.
        case rollbackFailed([BatchFailure])
        /// Waiting ended at the timeout deadline before completion could be verified (`028` FR-007, FR-008).
        case timedOutUnverified
        /// Rollback could not confirm completion on a silent volume (`028` FR-008).
        case rollbackUnverified
    }

    @Published public private(set) var state: State = .idle {
        didSet {
            guard !isRunning, !idleWaiters.isEmpty else { return }
            let waiters = idleWaiters
            idleWaiters = []
            for waiter in waiters { waiter.resume() }
        }
    }
    /// Items put back so far while a cancelled or failed batch rolls back (T101).
    @Published public private(set) var rollbackProgress: Progress?
    @Published public private(set) var kind: Kind?
    /// True once a running batch has taken longer than `progressDelay`.
    @Published public private(set) var isProgressVisible = false

    public let progressDelay: Duration
    private let clock: MonotonicClock
    private let fileCommandExecutor: FileCommandExecutor
    private var cancelRequested = false
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    private var startedAt: ContinuousClock.Instant

    /// Undo and tagging cannot be cancelled: stopping midway would leave a mixed state (FR-015b).
    /// A rollback cannot be cancelled either.
    public var canCancel: Bool { kind != .undo && kind != .tag && rollbackProgress == nil }

    public init(
        clock: MonotonicClock = SystemMonotonicClock(),
        progressDelay: Duration = .seconds(1),
        fileCommandExecutor: FileCommandExecutor = FileCommandExecutor()
    ) {
        self.clock = clock
        self.startedAt = clock.now()
        self.progressDelay = progressDelay
        self.fileCommandExecutor = fileCommandExecutor
    }

    public var isRunning: Bool { state.isRunning }

    /// Returns once nothing runs any more, including a rollback.
    func waitUntilIdle() async {
        guard isRunning else { return }
        await withCheckedContinuation { idleWaiters.append($0) }
    }

    public var progress: (done: Int, total: Int)? {
        if case .running(let done, let total) = state { return (done, total) }
        return nil
    }

    /// Requests a cooperative cancel; it takes effect before the next item.
    public func cancel() {
        guard case .running = state, canCancel else { return }
        cancelRequested = true
        state = .cancelling
    }

    /// `perform`, `rollback`, and `finalRollback` run off the main actor, one item at a time, so
    /// progress and Cancel stay responsive while a single slow item is in flight (T070).
    /// Every OS call is bounded by `fileCommandExecutor` (`028` FR-005, FR-007, FR-009).
    public func run<Item: Sendable, Done: Sendable>(
        kind: Kind,
        items: [Item],
        volumeKey: VolumeLockKey = .unknownFallback,
        name: (Item) -> String,
        perform: @escaping @Sendable (Item) throws -> Done,
        rollback: @escaping @Sendable (Done) throws -> Void,
        finalRollback: (@Sendable () throws -> Void)? = nil,
        finalRollbackName: String = ""
    ) async -> Outcome<Done> {
        self.kind = kind
        cancelRequested = false
        isProgressVisible = false
        let start = clock.now()
        startedAt = start
        // Names are read up front: the caller's closure is not `Sendable`, so nothing async may hold it.
        let names = items.map(name)
        var done: [Done] = []
        let executor = fileCommandExecutor
        func undoAll(failedName: String? = nil, error: Error? = nil) async -> Outcome<Done> {
            await rollBack(zip(names, done).map { ($0, $1) }, volumeKey: volumeKey, rollback: rollback,
                           finalRollback: finalRollback, finalRollbackName: finalRollbackName,
                           failedName: failedName, error: error)
        }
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
            rollbackProgress = nil
        }

        for (index, item) in items.enumerated() {
            if index > 0 { await Task.yield() }
            if cancelRequested || Task.isCancelled { return await undoAll() }
            do {
                done.append(try await executor.run(volumeKey: volumeKey) { try perform(item) })
            } catch FileCommandError.timedOutUnverified {
                state = .timedOutUnverified
                return .timedOutUnverified
            } catch FileCommandError.tooManyWaiting {
                state = .timedOutUnverified
                return .timedOutUnverified
            } catch {
                state = .failing
                return await undoAll(failedName: LogRedactor.sanitize(names[index]), error: error)
            }
            if cancelRequested { return await undoAll() }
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
        volumeKey: VolumeLockKey = .unknownFallback,
        prepare: @escaping @Sendable ([Item]) -> Context,
        perform: @escaping @Sendable (Int, Item, Context) throws -> Done
    ) async -> [Result<Done, Error>] {
        let counter = ProgressCounter()
        let total = items.count
        let executor = fileCommandExecutor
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
        do {
            return try await executor.run(volumeKey: volumeKey) {
                let context = prepare(items)
                return items.enumerated().map { index, item in
                    autoreleasepool {
                        defer { counter.increment() }
                        return Result { try perform(index, item, context) }
                    }
                }
            }
        } catch let error as FileCommandError {
            return items.map { _ in .failure(error) }
        } catch {
            return items.map { _ in .failure(error) }
        }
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
        _ done: [(name: String, value: Done)],
        volumeKey: VolumeLockKey,
        rollback: @escaping @Sendable (Done) throws -> Void,
        finalRollback: (@Sendable () throws -> Void)?,
        finalRollbackName: String,
        failedName: String?,
        error: Error?
    ) async -> Outcome<Done> {
        let executor = fileCommandExecutor
        var errors: [BatchFailure] = []
        if let failedName, let partial = error as? PartialCopyError {
            // The failed item could not be cleaned up: stop here and report both errors (T084).
            errors = partial.failures(itemName: failedName)
            state = .rollbackFailed(errors)
            return .rollbackFailed(errors)
        }
        if let failedName, let error { errors.append(BatchFailure(itemName: failedName, error: error)) }
        rollbackProgress = Progress(done: 0, total: done.count)
        showProgressIfDue(since: startedAt)
        for (count, item) in done.reversed().enumerated() {
            let value = item.value
            do {
                try await executor.run(volumeKey: volumeKey) { try rollback(value) }
            } catch FileCommandError.timedOutUnverified, FileCommandError.tooManyWaiting {
                state = .rollbackUnverified
                return .rollbackUnverified
            } catch let rollbackError {
                errors.append(BatchFailure(itemName: item.name, error: rollbackError))
                state = .rollbackFailed(errors)
                return .rollbackFailed(errors)
            }
            rollbackProgress = Progress(done: count + 1, total: done.count)
            showProgressIfDue(since: startedAt)
        }
        if let finalRollback {
            do {
                try await executor.run(volumeKey: volumeKey, finalRollback)
            } catch FileCommandError.timedOutUnverified, FileCommandError.tooManyWaiting {
                state = .rollbackUnverified
                return .rollbackUnverified
            } catch let rollbackError {
                errors.append(BatchFailure(itemName: finalRollbackName, error: rollbackError))
                state = .rollbackFailed(errors)
                return .rollbackFailed(errors)
            }
        }
        state = .rolledBack
        return .rolledBack(failedItemName: failedName, error: error)
    }
}

/// Items finished so far, written off the main actor and read by the progress ticker.
private final class ProgressCounter: Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)
    func increment() { count.withLock { $0 += 1 } }
    var value: Int { count.withLock { $0 } }
}
