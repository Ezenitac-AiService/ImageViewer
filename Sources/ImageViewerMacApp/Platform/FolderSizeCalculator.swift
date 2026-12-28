import Foundation
import ImageViewerCore
import Synchronization

/// Recursive folder size for Show Info (`018` FR-017, data-model.md §6, research R12, `027` T023).
///
/// Skips symlinks, never leaves `root`, counts regular files' `totalFileSize` (falling back to
/// `fileSize`), treats unreadable entries as zero and marks the result partial, and checks for
/// cancellation every 256 entries.
public enum FolderSizeCalculator {
    public static let cancellationBatch = 256

    public struct Result: Equatable, Sendable {
        public let bytes: Int64
        public let isPartial: Bool
        /// Entries visited (diagnostics and tests).
        public let visitedEntries: Int
    }

    /// Computes folder sizes through `PlaceReader` without touching the main actor or Swift's shared pool (`027` T023).
    static func sum(_ folders: [URL], root: URL, using placeReader: PlaceReader, bookmark: Data?) async throws -> Result {
        guard !folders.isEmpty else { return Result(bytes: 0, isPartial: false, visitedEntries: 0) }
        try Task.checkCancellation()
        let resolvedBookmark: Data
        if let bookmark, !bookmark.isEmpty {
            resolvedBookmark = bookmark
        } else {
            let createPlain = placeReader.access.plainBookmark
            let access = try await PlaceAccess.make(
                for: root,
                savedBookmark: Data(),
                createPlain: createPlain,
                createSaved: { _ in Data() }
            )
            resolvedBookmark = access.forReader
        }
        var total: Int64 = 0
        var partial = false
        for folder in folders {
            try Task.checkCancellation()
            let folderResult: Swift.Result<Int64, DiskReadingError> = await withCheckedContinuation { continuation in
                let readerAccess = placeReader.access
                let thread = Thread {
                    readerAccess.folderSize(resolvedBookmark, folder.path) { result in
                        continuation.resume(returning: result)
                    }
                }
                thread.name = "Folder size"
                thread.qualityOfService = .utility
                thread.start()
            }
            try Task.checkCancellation()
            switch folderResult {
            case .success(let rawBytes):
                // `DiskReading.folderSize` encodes unreadable subtrees as bitwise complement `~bytes` (< 0).
                if rawBytes < 0 {
                    total += ~rawBytes
                    partial = true
                } else {
                    total += rawBytes
                }
            case .failure(.serviceUnavailable):
                placeReader.resetAfterServiceEnd()
                partial = true
            case .failure:
                partial = true
            }
        }
        return Result(bytes: total, isPartial: partial, visitedEntries: folders.count)
    }

    /// Runs `sumSync` on a dedicated thread so it never holds Swift's shared cooperative thread pool.
    public static func sum(_ folders: [URL], root: URL) async throws -> Result {
        let cancelled = Mutex<Bool>(false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let thread = Thread {
                    do {
                        let result = try sumSync(folders, root: root, isCancelled: { cancelled.withLock { $0 } })
                        continuation.resume(returning: result)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
                thread.name = "Folder size"
                thread.qualityOfService = .utility
                thread.start()
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    /// Synchronous core, also used directly by tests.
    public static func sumSync(_ folders: [URL], root: URL, isCancelled: () -> Bool = { Task.isCancelled }) throws -> Result {
        let rootPath = ContainerLocation.canonicalize(root).path
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey, .totalFileSizeKey, .fileSizeKey]
        var total: Int64 = 0
        var partial = false
        var visited = 0
        for folder in folders {
            let canonical = ContainerLocation.canonicalize(folder)
            guard isInside(canonical.path, rootPath) else { partial = true; continue }
            if (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true { continue }
            guard let enumerator = FileManager.default.enumerator(
                at: canonical,
                includingPropertiesForKeys: keys,
                options: [],
                errorHandler: { _, _ in partial = true; return true }
            ) else {
                partial = true
                continue
            }
            for case let url as URL in enumerator {
                visited += 1
                if visited % cancellationBatch == 0, isCancelled() { throw CancellationError() }
                guard let values = try? url.resourceValues(forKeys: Set(keys)) else {
                    partial = true
                    continue
                }
                if values.isSymbolicLink == true {
                    // Never followed; a symlinked folder is not descended into.
                    if values.isDirectory == true { enumerator.skipDescendants() }
                    continue
                }
                guard isInside(url.standardizedFileURL.path, rootPath) else {
                    enumerator.skipDescendants()
                    continue
                }
                if values.isRegularFile == true {
                    total += Int64(values.totalFileSize ?? values.fileSize ?? 0)
                }
            }
        }
        if isCancelled() { throw CancellationError() }
        return Result(bytes: total, isPartial: partial, visitedEntries: visited)
    }

    private static func isInside(_ path: String, _ rootPath: String) -> Bool {
        path == rootPath || path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
    }
}

extension Task where Failure == Error {
    /// Awaits the value and forwards the caller's cancellation into the detached task.
    fileprivate func valueWithCancellation() async throws -> Success {
        try await withTaskCancellationHandler {
            try await value
        } onCancel: {
            cancel()
        }
    }
}
