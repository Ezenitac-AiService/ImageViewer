import Foundation

/// Opens a file that the user chose (`019` T171, contract C6). A named pipe or a device could hold whoever opens or reads it,
/// so only an ordinary file is opened, and opening never waits for another program.
public enum OrdinaryFile {
    /// Throws `unsupportedFormat` for anything that is no ordinary file, and `sandboxAccessDenied` when it cannot be opened.
    public static func open(_ url: URL) throws -> FileHandle {
        let descriptor = Foundation.open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else {
            if errno == ELOOP { throw ViewerError.symlinkRejected }
            // A socket cannot be opened at all.
            throw errno == ENXIO || errno == EOPNOTSUPP ? ViewerError.unsupportedFormat : .sandboxAccessDenied
        }
        guard isOrdinary(descriptor) else {
            close(descriptor)
            throw ViewerError.unsupportedFormat
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    private static func isOrdinary(_ descriptor: Int32) -> Bool {
        var info = stat()
        return fstat(descriptor, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }
}
