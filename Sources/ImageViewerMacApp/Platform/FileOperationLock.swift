import Foundation

/// Only one file-changing operation runs in the app at a time (`019` FR-005, R4). The window or tab
/// that runs it owns the lock until the operation has ended, however it ends.
@MainActor
public final class FileOperationLock: ObservableObject {
    @Published public private(set) var owner: UUID?

    public init() {}

    /// Claims the lock. Returns `false` while any operation runs, also one of the same session.
    public func acquire(by session: UUID) -> Bool {
        guard owner == nil else { return false }
        owner = session
        return true
    }

    public func release(by session: UUID) {
        if owner == session { owner = nil }
    }

    public func isHeld(byOtherThan session: UUID) -> Bool {
        owner.map { $0 != session } ?? false
    }
}
