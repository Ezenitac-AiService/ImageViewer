import Foundation
import ImageViewerCore

/// Runs one batch kind over `n` items, item by item, cooperatively cancellable between items,
/// with progress shown only after `1 s` and a full rollback on cancel or failure
/// (`018` FR-015a, data-model.md §7, contract C7).
@MainActor
public final class BatchOperationRunner: ObservableObject {
    public enum Kind: String, Sendable {
        case trash, move, copy, group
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

    public enum Outcome<Done> {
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

    public init(clock: MonotonicClock = SystemMonotonicClock(), progressDelay: Duration = .seconds(1)) {
        self.clock = clock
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
        guard isRunning else { return }
        cancelRequested = true
        state = .cancelling
    }

    public func run<Item, Done>(
        kind: Kind,
        items: [Item],
        name: (Item) -> String,
        perform: (Item) throws -> Done,
        rollback: (Done) throws -> Void,
        finalRollback: (() throws -> Void)? = nil
    ) async -> Outcome<Done> {
        self.kind = kind
        cancelRequested = false
        isProgressVisible = false
        let start = clock.now()
        var done: [Done] = []
        state = .running(done: 0, total: items.count)
        defer { isProgressVisible = false }

        for item in items {
            await Task.yield()
            if cancelRequested || Task.isCancelled {
                return rollBack(done, rollback: rollback, finalRollback: finalRollback, failedName: nil, error: nil)
            }
            do {
                done.append(try perform(item))
            } catch {
                state = .failing
                return rollBack(done, rollback: rollback, finalRollback: finalRollback,
                                failedName: LogRedactor.sanitize(name(item)), error: error)
            }
            if cancelRequested {
                return rollBack(done, rollback: rollback, finalRollback: finalRollback, failedName: nil, error: nil)
            }
            state = .running(done: done.count, total: items.count)
            if !isProgressVisible, start.duration(to: clock.now()) > progressDelay {
                isProgressVisible = true
            }
        }
        state = .completed
        return .completed(done)
    }

    private func rollBack<Done>(
        _ done: [Done],
        rollback: (Done) throws -> Void,
        finalRollback: (() throws -> Void)?,
        failedName: String?,
        error: Error?
    ) -> Outcome<Done> {
        var errors: [String] = []
        if let failedName, let error { errors.append("\(failedName): \(Self.describe(error))") }
        for item in done.reversed() {
            do {
                try rollback(item)
            } catch let rollbackError {
                errors.append(Self.describe(rollbackError))
                state = .rollbackFailed(errors)
                return .rollbackFailed(errors)
            }
        }
        if let finalRollback {
            do {
                try finalRollback()
            } catch let rollbackError {
                errors.append(Self.describe(rollbackError))
                state = .rollbackFailed(errors)
                return .rollbackFailed(errors)
            }
        }
        state = .rolledBack
        return .rolledBack(failedItemName: failedName, error: error)
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? FileOrganizationError { return "\(error)" }
        if let error = error as? TrashDeletionError { return "\(error)" }
        return "failed"
    }
}
