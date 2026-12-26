import Foundation
import ImageViewerCore

/// Recursive folder size for Show Info (`018` FR-017, data-model.md §6, research R12).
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

    public static func sum(_ folders: [URL], root: URL) async throws -> Result {
        try await Task.detached(priority: .utility) {
            try sumSync(folders, root: root)
        }.valueWithCancellation()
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
