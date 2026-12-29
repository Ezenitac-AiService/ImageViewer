import Foundation

/// Canonical volume identity used to scope `FileOperationLock` (`028` FR-005, FR-009, R4).
/// Keyed by `(mountPath, fsID)` so a volume remounted at the same path cannot collide with a prior mount.
public struct VolumeLockKey: Hashable, Comparable, Sendable {
    public let mountPath: String
    public let fsID: VolumeFSID?

    /// Fail-closed sentinel used when the mount table cannot be read or the target mount is disconnected.
    public static let unknownFallback = VolumeLockKey(mountPath: "", fsID: nil)

    public init(mountPath: String, fsID: VolumeFSID?) {
        self.mountPath = mountPath.isEmpty ? "" : MountedVolume.normalizedPath(mountPath)
        self.fsID = fsID
    }

    public static func < (lhs: VolumeLockKey, rhs: VolumeLockKey) -> Bool {
        if lhs.mountPath != rhs.mountPath { return lhs.mountPath < rhs.mountPath }
        switch (lhs.fsID, rhs.fsID) {
        case (nil, nil): return false
        case (nil, .some): return true
        case (.some, nil): return false
        case (.some(let l), .some(let r)):
            if l.val0 != r.val0 { return l.val0 < r.val0 }
            return l.val1 < r.val1
        }
    }

    /// Resolves the volume lock key for `url` without blocking on the target volume.
    /// Calls `volumes.refresh()` once if `volume(for:)` is initially `nil`.
    /// Returns `.unknownFallback` when the target or its resolved symlink destination is disconnected
    /// or absent from the mount table.
    public static func resolve(for url: URL, in volumes: MountedVolumes) -> VolumeLockKey {
        guard !url.path.isEmpty else { return .unknownFallback }
        if volumes.volume(for: url) == nil {
            volumes.refresh()
        }
        guard !volumes.isDisconnectedMount(for: url),
              let initialVolume = volumes.volume(for: url) else {
            return .unknownFallback
        }
        // Check a direct symlink target first so even a dangling symlink pointing into a disconnected
        // mount fails closed to `.unknownFallback`.
        if let targetPath = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
            let targetURL: URL = targetPath.hasPrefix("/")
                ? URL(fileURLWithPath: targetPath).standardizedFileURL
                : url.deletingLastPathComponent().appendingPathComponent(targetPath).standardizedFileURL
            guard !volumes.isDisconnectedMount(for: targetURL),
                  let targetVolume = volumes.volume(for: targetURL) else {
                return .unknownFallback
            }
            return VolumeLockKey(mountPath: targetVolume.mountPath, fsID: targetVolume.fsID)
        }
        let resolvedURL = url.resolvingSymlinksInPath()
        if resolvedURL.path != url.path {
            guard !volumes.isDisconnectedMount(for: resolvedURL),
                  let resolvedVolume = volumes.volume(for: resolvedURL) else {
                return .unknownFallback
            }
            return VolumeLockKey(mountPath: resolvedVolume.mountPath, fsID: resolvedVolume.fsID)
        }
        return VolumeLockKey(mountPath: initialVolume.mountPath, fsID: initialVolume.fsID)
    }
}

/// Coordinates file-changing operations per canonical volume (`019` FR-005, `028` FR-005, FR-009, R4).
/// Operations on distinct volumes run concurrently; multi-key acquires sort deterministically and
/// roll back cleanly without holding partial keys on conflict.
/// `.unknownFallback` acts as a fail-closed global sentinel whenever a volume cannot be identified.
@MainActor
public final class FileOperationLock: ObservableObject {
    @Published public private(set) var owners: [VolumeLockKey: UUID] = [:]
    /// Counts the moments when an operation left its files in their final place. A folder listing
    /// read before such a moment is out of date (`019` T101).
    private(set) var settledCount = 0
    /// Keys whose owner still moves files: some may be between two places, or go back after a failure.
    private var movingKeys: Set<VolumeLockKey> = []
    private var waiters: [VolumeLockKey: [CheckedContinuation<Void, Never>]] = [:]

    public init() {}

    /// Backward-compatible view of the active lock owner.
    /// Prefers `.unknownFallback` when held; otherwise returns an active volume owner, or `nil`.
    public var owner: UUID? {
        owners[.unknownFallback] ?? owners.values.first
    }

    /// Returns the session currently holding `key`, if any.
    public func owner(on key: VolumeLockKey) -> UUID? {
        owners[key]
    }

    /// Whether any volume currently has files in motion.
    var isMovingFiles: Bool { !movingKeys.isEmpty }

    func isMovingFiles(on key: VolumeLockKey) -> Bool {
        movingKeys.contains(key) || movingKeys.contains(.unknownFallback)
    }

    func isMovingFiles(for session: UUID) -> Bool {
        movingKeys.contains { owners[$0] == session }
    }

    func isMovingFiles(for session: UUID, on key: VolumeLockKey) -> Bool {
        if movingKeys.contains(key), owners[key] == session { return true }
        if movingKeys.contains(.unknownFallback), owners[.unknownFallback] == session { return true }
        return false
    }

    /// Backward-compatible single-lock acquire on `.unknownFallback`.
    public func acquire(by session: UUID) -> Bool {
        acquire(by: session, on: [.unknownFallback])
    }

    /// Atomically claims the lock on the sorted unique set of `keys`.
    /// Returns `false` without holding any partial key if any key is already held (including by `session`),
    /// or if the fail-closed `.unknownFallback` sentinel conflicts with any active lock.
    public func acquire(by session: UUID, on keys: [VolumeLockKey]) -> Bool {
        let sortedKeys = Self.normalizedKeys(keys)
        if sortedKeys.contains(.unknownFallback) {
            guard owners.isEmpty else { return false }
            owners[.unknownFallback] = session
            movingKeys.insert(.unknownFallback)
            return true
        }
        guard owners[.unknownFallback] == nil else { return false }
        for key in sortedKeys where owners[key] != nil {
            return false
        }
        for key in sortedKeys {
            owners[key] = session
            movingKeys.insert(key)
        }
        return true
    }

    /// Backward-compatible single-lock release on `.unknownFallback`.
    public func release(by session: UUID) {
        release(by: session, on: [.unknownFallback])
    }

    /// Releases every key in `keys` owned by `session`, settling any still marked as moving.
    public func release(by session: UUID, on keys: [VolumeLockKey]) {
        let sortedKeys = Self.normalizedKeys(keys)
        var toSettle: [VolumeLockKey] = []
        for key in sortedKeys where owners[key] == session {
            owners.removeValue(forKey: key)
            if movingKeys.contains(key) {
                toSettle.append(key)
            }
        }
        if !toSettle.isEmpty {
            settle(on: toSettle)
        }
    }

    /// Backward-compatible settle for `.unknownFallback` (or all moving keys if fallback is not held).
    func settle() {
        if movingKeys.contains(.unknownFallback) {
            settle(on: [.unknownFallback])
        } else if !movingKeys.isEmpty {
            settle(on: Array(movingKeys))
        }
    }

    /// The files of the operation on `keys` are in place, and the operation reports them now.
    func settle(on keys: [VolumeLockKey]) {
        let sortedKeys = Self.normalizedKeys(keys)
        var resumed: [CheckedContinuation<Void, Never>] = []
        var didSettle = false
        for key in sortedKeys {
            if movingKeys.remove(key) != nil {
                didSettle = true
            }
            if let keyWaiters = waiters.removeValue(forKey: key) {
                resumed.append(contentsOf: keyWaiters)
            }
        }
        if didSettle || !resumed.isEmpty {
            settledCount += 1
        }
        for waiter in resumed {
            waiter.resume()
        }
    }

    /// Backward-compatible wait until `.unknownFallback` (or an active moving key) settles.
    func waitUntilSettled() async {
        guard !movingKeys.isEmpty else { return }
        if movingKeys.contains(.unknownFallback) {
            await waitUntilSettled(on: .unknownFallback)
        } else if let key = movingKeys.first {
            await waitUntilSettled(on: key)
        }
    }

    /// Waits until `key` (or the fail-closed `.unknownFallback` sentinel, if moving) settles.
    func waitUntilSettled(on key: VolumeLockKey) async {
        if movingKeys.contains(.unknownFallback) {
            await withCheckedContinuation { waiters[.unknownFallback, default: []].append($0) }
            return
        }
        guard movingKeys.contains(key) else { return }
        await withCheckedContinuation { waiters[key, default: []].append($0) }
    }

    /// Backward-compatible check whether any lock is held by a session other than `session`.
    public func isHeld(byOtherThan session: UUID) -> Bool {
        owners.values.contains { $0 != session }
    }

    /// Returns whether `key` (or `.unknownFallback`) is currently held by a session other than `session`.
    public func isHeld(byOtherThan session: UUID, on key: VolumeLockKey) -> Bool {
        if key == .unknownFallback {
            return owners.values.contains { $0 != session }
        }
        if let fallbackOwner = owners[.unknownFallback], fallbackOwner != session {
            return true
        }
        if let keyOwner = owners[key], keyOwner != session {
            return true
        }
        return false
    }

    private static func normalizedKeys(_ keys: [VolumeLockKey]) -> [VolumeLockKey] {
        guard !keys.isEmpty else { return [.unknownFallback] }
        return Array(Set(keys)).sorted()
    }
}
