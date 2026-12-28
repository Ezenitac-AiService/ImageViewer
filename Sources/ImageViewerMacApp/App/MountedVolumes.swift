import Darwin
import Foundation
import Synchronization

/// Value representation of BSD `fsid_t` so volumes remounted at the same path are distinct (`027`, R4).
public struct VolumeFSID: Hashable, Sendable {
    public let val0: Int32
    public let val1: Int32

    public init(val0: Int32, val1: Int32) {
        self.val0 = val0
        self.val1 = val1
    }
}

/// One entry from the kernel mount table (`getfsstat` with `MNT_NOWAIT`).
public struct MountedVolume: Hashable, Sendable {
    public let mountPath: String
    public let fsID: VolumeFSID
    public let isLocal: Bool

    public init(mountPath: String, fsID: VolumeFSID, isLocal: Bool) {
        self.mountPath = Self.normalizedPath(mountPath)
        self.fsID = fsID
        self.isLocal = isLocal
    }

    static func normalizedPath(_ path: String) -> String {
        guard path.count > 1, path.hasSuffix("/") else { return path }
        return String(path.dropLast())
    }

    func contains(path candidate: String) -> Bool {
        if mountPath == "/" { return candidate.hasPrefix("/") }
        if candidate == mountPath { return true }
        return candidate.hasPrefix(mountPath + "/")
    }
}

/// Reads the mounted-volumes table without contacting any volume (`getfsstat` + `MNT_NOWAIT`, `027` R4/R6).
/// Remembers non-root mount paths observed during this app run so disconnected mounts outside `/Volumes`
/// can still be distinguished from deleted folders.
public final class MountedVolumes: Sendable {
    public typealias Provider = @Sendable () -> [MountedVolume]?

    private struct State {
        var current: [MountedVolume]?
        var rememberedMountPaths: Set<String> = []
    }

    private let provider: Provider
    private let state = Mutex<State>(State())

    public init(provider: @escaping Provider = MountedVolumes.readSystemTable) {
        self.provider = provider
    }

    /// Reads the mount table now and updates remembered mount paths. Returns whether the read succeeded.
    @discardableResult
    public func refresh() -> Bool {
        let fetched = provider()
        state.withLock { s in
            s.current = fetched
            if let fetched {
                for volume in fetched where volume.mountPath != "/" {
                    s.rememberedMountPaths.insert(volume.mountPath)
                }
            }
        }
        return fetched != nil
    }

    /// The longest matching mounted volume for `url`, or `nil` when the table could not be read.
    public func volume(for url: URL) -> MountedVolume? {
        let target = MountedVolume.normalizedPath(url.path)
        return state.withLock { s in
            guard let current = s.current else { return nil }
            return current
                .filter { $0.contains(path: target) }
                .max(by: { $0.mountPath.count < $1.mountPath.count })
        }
    }

    /// Whether the volume containing `url` carries `MNT_LOCAL`. Returns `false` when the table is unknown.
    public func isLocal(for url: URL) -> Bool {
        volume(for: url)?.isLocal ?? false
    }

    /// Whether `url` is at or below a non-root mount path that was observed earlier in this run and is
    /// no longer mounted. Returns `false` when the table could not be read.
    public func isDisconnectedMount(for url: URL) -> Bool {
        let target = MountedVolume.normalizedPath(url.path)
        return state.withLock { s in
            guard let current = s.current else { return false }
            let activePaths = Set(current.map(\.mountPath))
            for mountPath in s.rememberedMountPaths where !activePaths.contains(mountPath) {
                if target == mountPath || target.hasPrefix(mountPath + "/") {
                    return true
                }
            }
            return false
        }
    }

    /// Whether `url` is exactly a mount path that was observed earlier in this run (active or disconnected).
    public func isRememberedMountPath(_ url: URL) -> Bool {
        let target = MountedVolume.normalizedPath(url.path)
        return state.withLock { s in
            s.rememberedMountPaths.contains(target)
        }
    }

    /// Queries the kernel's cached mount table without blocking on any filesystem (`MNT_NOWAIT`).
    public static func readSystemTable() -> [MountedVolume]? {
        typealias FS = statfs
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count >= 0 else { return nil }
        guard count > 0 else { return [] }

        let capacity = Int(count) + 4
        let byteCount = Int32(capacity * MemoryLayout<FS>.stride)
        var buffer = Array<FS>(repeating: FS(), count: capacity)
        let actual = buffer.withUnsafeMutableBufferPointer { ptr in
            getfsstat(ptr.baseAddress, byteCount, MNT_NOWAIT)
        }
        guard actual >= 0 else { return nil }

        return buffer.prefix(Int(actual)).map { entry in
            let path = withUnsafeBytes(of: entry.f_mntonname) { raw -> String in
                let bytes = raw.prefix(while: { $0 != 0 })
                return String(decoding: bytes, as: UTF8.self)
            }
            let fsID = VolumeFSID(val0: entry.f_fsid.val.0, val1: entry.f_fsid.val.1)
            let isLocal = (Int32(entry.f_flags) & MNT_LOCAL) != 0
            return MountedVolume(mountPath: path, fsID: fsID, isLocal: isLocal)
        }
    }
}
