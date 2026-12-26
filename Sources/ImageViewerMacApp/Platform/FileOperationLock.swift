import Foundation

/// Only one file-changing operation runs in the app at a time (`019` FR-005, R4). The window or tab
/// that runs it owns the lock until the operation has ended, however it ends.
@MainActor
public final class FileOperationLock: ObservableObject {
    @Published public private(set) var owner: UUID?
    /// Counts the moments when an operation left its files in their final place. A folder listing
    /// read before such a moment is out of date (`019` T101).
    private(set) var settledCount = 0
    /// The owner still moves files: some may be between two places, or go back after a failure.
    private(set) var isMovingFiles = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    /// Claims the lock. Returns `false` while any operation runs, also one of the same session.
    public func acquire(by session: UUID) -> Bool {
        guard owner == nil else { return false }
        owner = session
        isMovingFiles = true
        return true
    }

    public func release(by session: UUID) {
        guard owner == session else { return }
        owner = nil
        if isMovingFiles { settle() }  // nothing was reported: refused, failed, or rolled back
    }

    /// The files of the operation are in place, and the operation reports them now.
    func settle() {
        settledCount += 1
        isMovingFiles = false
        let resumed = waiters
        waiters = []
        for waiter in resumed { waiter.resume() }
    }

    func waitUntilSettled() async {
        guard isMovingFiles else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func isMovingFiles(for session: UUID) -> Bool { isMovingFiles && owner == session }

    public func isHeld(byOtherThan session: UUID) -> Bool {
        owner.map { $0 != session } ?? false
    }
}
