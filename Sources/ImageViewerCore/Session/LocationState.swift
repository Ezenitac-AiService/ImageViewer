import Foundation

/// What one look at the location of a tab tells (`019` FR-008, FR-008a, data-model §3). It says no more than
/// the app knows.
public enum LocationState: Equatable, Sendable {
    /// There with the right kind, and it can be opened for reading.
    case available
    /// Does not exist, or something of another kind is there now.
    case notFound
    /// Exists, but cannot be opened for reading.
    case unreadable
    /// Not reachable now, so nobody can say whether it exists.
    case noAnswer

    /// Opens the item once and closes it again. It neither lists nor reads its content. On a network volume this
    /// can take any time, so it never belongs on the main actor.
    public static func of(_ url: URL, isFolder: Bool) -> LocationState {
        // Without `O_NONBLOCK` a named pipe would wait for a writer.
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            switch errno {
            case ENOENT, ENOTDIR: return isVolumeConnected(of: url) ? .notFound : .noAnswer
            case EINTR, ETIMEDOUT, EHOSTDOWN, EHOSTUNREACH, ENETDOWN, ENETUNREACH, ENOTCONN, ESTALE, ENXIO: return .noAnswer
            default: return .unreadable
            }
        }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else { return .unreadable }
        // A pipe or a device is no file: reading it could wait without an end.
        return (info.st_mode & S_IFMT) == (isFolder ? S_IFDIR : S_IFREG) ? .available : .notFound
    }

    /// Whether the volume that the path names is there. macOS takes the folder in `/Volumes` away with the volume.
    static func isVolumeConnected(of url: URL) -> Bool {
        let parts = url.standardizedFileURL.pathComponents
        guard parts.count > 2, parts[1] == "Volumes" else { return true }
        return FileManager.default.fileExists(atPath: "/Volumes/" + parts[2])
    }
}
