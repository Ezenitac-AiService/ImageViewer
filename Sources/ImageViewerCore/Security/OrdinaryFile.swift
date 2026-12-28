import Foundation

/// Opens a file that the user chose (`019` T171, contract C6). A named pipe or a device could hold whoever opens or reads it,
/// so only an ordinary file is opened, and opening never waits for another program.
public enum OrdinaryFile {
    /// Throws `unsupportedFormat` for anything that is no ordinary file, `symlinkRejected` for a symlink,
    /// `sandboxAccessDenied` when permission is missing, and `fileReadFailed` for other open/`fstat` errors.
    public static func open(_ url: URL) throws -> FileHandle {
        let descriptor = Foundation.open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else {
            throw mapErrno(errno)
        }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            let err = errno
            close(descriptor)
            throw mapErrno(err)
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else {
            close(descriptor)
            throw ViewerError.unsupportedFormat
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    /// Maps an `open(2)` or `fstat(2)` `errno` value to a `ViewerError`.
    public static func mapErrno(_ errorNumber: Int32) -> ViewerError {
        switch errorNumber {
        case ELOOP:
            return .symlinkRejected
        case EACCES, EPERM:
            return .sandboxAccessDenied
        case EOPNOTSUPP:
            return .unsupportedFormat
        default:
            return .fileReadFailed
        }
    }
}
