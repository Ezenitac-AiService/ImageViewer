import Foundation
import ImageViewerCore

/// Narrow OS boundary enabling deterministic fault-injection testing of Trash/Undo
/// without mocking owned domain logic (`Constitution IV`).
public protocol TrashFileOperator: Sendable {
    /// Moves `url` to the system Trash directly via `FileManager.trashItem`
    /// without manual `NSFileCoordinator` wrapping (`R3`). Returns resulting Trash URL.
    func moveToTrash(at url: URL) throws -> URL

    /// Restores `trashedURL` to `originalURL` without overwriting existing files (`R2`).
    func restoreFromTrash(at trashedURL: URL, to originalURL: URL) throws
}

/// Production Trash operator backed solely by `FileManager.default.trashItem`.
/// Never calls `removeItem(at:)` under any circumstance (`R1`).
public struct SystemTrashFileOperator: TrashFileOperator {
    public init() {}

    public func moveToTrash(at url: URL) throws -> URL {
        var resultingURL: NSURL?
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
        } catch let error as NSError {
            throw Self.mapError(error)
        }
        if let moved = resultingURL as URL? {
            return moved
        }
        throw TrashDeletionError.failed
    }

    public func restoreFromTrash(at trashedURL: URL, to originalURL: URL) throws {
        // Never overwrite an existing file created at the original path (`R2`).
        guard !FileManager.default.fileExists(atPath: originalURL.path) else {
            throw TrashDeletionError.undoCollision
        }
        do {
            try FileManager.default.moveItem(at: trashedURL, to: originalURL)
        } catch let error as NSError {
            if error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError {
                throw TrashDeletionError.undoCollision
            }
            if error.domain == NSCocoaErrorDomain && error.code == NSFileWriteNoPermissionError {
                throw TrashDeletionError.undoRequiresFinder
            }
            throw TrashDeletionError.undoRequiresFinder
        }
    }

    private static func mapError(_ error: NSError) -> TrashDeletionError {
        if error.domain == NSCocoaErrorDomain {
            switch error.code {
            case NSFeatureUnsupportedError:
                return .trashUnsupportedOnVolume
            case NSFileWriteNoPermissionError, NSFileReadNoPermissionError, NSFileWriteVolumeReadOnlyError:
                return .permissionDenied
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
                return .fileMissing
            default:
                break
            }
        }
        return .failed
    }
}
