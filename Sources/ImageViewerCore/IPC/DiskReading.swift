import Darwin
import Foundation

/// Pure read-only filesystem implementation shared by `FileReaderService.xpc` and unit tests (`027` R3, T059).
/// Zero write, move, delete, image-parsing, or Vision calls live here.
/// Every error is path-free (`DiskReadingError`, CWE-532).
public enum DiskReading {
    public struct OpenedFileResult: Sendable {
        public let handle: FileHandle
        public let snapshot: DiskFileSnapshot
        public let canonicalPath: String
        public let canonicalRoot: String
    }

    // MARK: - Bookmark resolution (plain bookmark inside the reader)

    public static func resolveBookmark(_ bookmark: Data) throws(DiskReadingError) -> URL {
        guard !bookmark.isEmpty else { throw .bookmarkUnresolvable }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withoutUI, .withoutMounting],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            throw .bookmarkUnresolvable
        }
        return url
    }

    // MARK: - Containment (CWE-22)

    /// Validates that `targetPath` contains no `..` traversal component and resolves canonically inside `rootPath`.
    public static func validateContainedPath(
        targetPath: String,
        rootPath: String,
        rejectTrailingSymlink: Bool = false
    ) throws(DiskReadingError) -> (canonicalTarget: String, canonicalRoot: String) {
        guard !targetPath.isEmpty, !rootPath.isEmpty,
              !targetPath.utf8.contains(0), !rootPath.utf8.contains(0) else {
            throw .pathEscapeRejected
        }
        let targetComponents = targetPath.split(separator: "/", omittingEmptySubsequences: true)
        guard !targetComponents.contains("..") else {
            throw .pathEscapeRejected
        }

        let targetURL = URL(fileURLWithPath: targetPath, isDirectory: false)
        if rejectTrailingSymlink {
            var info = stat()
            if lstat(targetURL.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFLNK {
                throw .symlinkRejected
            }
        }

        let canonicalRoot = ContainerLocation.canonicalize(URL(fileURLWithPath: rootPath, isDirectory: false)).path
        let canonicalTarget = ContainerLocation.canonicalize(targetURL).path
        guard ContainerLocation.isCanonicalPath(canonicalTarget, insideCanonicalRoot: canonicalRoot) else {
            throw .pathEscapeRejected
        }
        return (canonicalTarget, canonicalRoot)
    }

    // MARK: - Read-only queries

    public static func kind(targetPath: String, rootPath: String) throws(DiskReadingError) -> DiskItemKind {
        let (canonicalTarget, _) = try validateContainedPath(targetPath: targetPath, rootPath: rootPath)
        var info = stat()
        guard lstat(canonicalTarget, &info) == 0 else {
            throw mapErrno(errno)
        }
        switch info.st_mode & S_IFMT {
        case S_IFDIR:
            return .folder
        case S_IFREG:
            let ext = URL(fileURLWithPath: canonicalTarget, isDirectory: false).pathExtension.lowercased()
            if DirectoryEnumerator.archiveExtensions.contains(ext) { return .archive }
            if DirectoryEnumerator.videoExtensions.contains(ext) { return .video }
            if DirectoryEnumerator.candidateExtensions.contains(ext) { return .image }
            return .unsupported
        default:
            return .unsupported
        }
    }

    public static func listFolder(
        targetPath: String,
        rootPath: String,
        recursive: Bool,
        sortMode: NaturalSortMode,
        maxEntries: Int = FileReaderLimits.maxEntries,
        maxDepth: Int = FileReaderLimits.maxRecursiveDepth
    ) throws(DiskReadingError) -> DiskReadingListingReply {
        let (canonicalTarget, canonicalRoot) = try validateContainedPath(
            targetPath: targetPath,
            rootPath: rootPath
        )
        let targetURL = URL(fileURLWithPath: canonicalTarget, isDirectory: true)
        let scanner = ContainerScanner(maxEntries: maxEntries, maxDepth: maxDepth)
        let items: [BrowserItem]
        do {
            items = try scanner.scanFolder(targetURL, recursive: recursive, sortMode: sortMode)
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain {
                if nsError.code == NSFileReadNoSuchFileError || nsError.code == NSFileNoSuchFileError {
                    throw .notFound
                }
                if nsError.code == NSFileReadNoPermissionError {
                    throw .accessDenied
                }
            }
            throw .readFailed
        }

        let writable = access(canonicalTarget, W_OK) == 0
        var entries: [DiskReadingItem] = []
        var cards: [DiskReadingItem] = []
        for item in items {
            let mappedKind: DiskItemKind
            let archiveFormatRaw: String?
            switch item.kind {
            case .folder:
                mappedKind = .folder
                archiveFormatRaw = nil
            case .archive(let format):
                mappedKind = .archive
                archiveFormatRaw = format.rawValue
            case .video:
                mappedKind = .video
                archiveFormatRaw = nil
            case .image:
                mappedKind = .image
                archiveFormatRaw = nil
            }
            let record = DiskReadingItem(
                id: item.id,
                name: item.name,
                kind: mappedKind,
                fileSize: item.fileSize ?? 0,
                modifiedAt: item.modifiedAt,
                tagRawValues: item.tags.map(\.rawValue).sorted(),
                archiveFormatRaw: archiveFormatRaw
            )
            if item.kind.isContainer {
                cards.append(record)
            } else {
                entries.append(record)
            }
        }
        return DiskReadingListingReply(
            canonicalPath: canonicalTarget,
            canonicalRoot: canonicalRoot,
            isWritable: writable,
            entries: entries,
            cards: cards
        )
    }

    public static func openFile(targetPath: String, rootPath: String) throws(DiskReadingError) -> OpenedFileResult {
        let (canonicalTarget, canonicalRoot) = try validateContainedPath(
            targetPath: targetPath,
            rootPath: rootPath,
            rejectTrailingSymlink: true
        )
        let targetURL = URL(fileURLWithPath: canonicalTarget, isDirectory: false)
        let handle: FileHandle
        do {
            handle = try OrdinaryFile.open(targetURL)
        } catch {
            if let viewerError = error as? ViewerError {
                switch viewerError {
                case .symlinkRejected: throw .symlinkRejected
                case .unsupportedFormat: throw .unsupportedFormat
                case .sandboxAccessDenied: throw .accessDenied
                default: throw .readFailed
                }
            }
            throw .readFailed
        }
        guard let snapshot = DiskFileSnapshot(of: handle) else {
            try? handle.close()
            throw .readFailed
        }
        return OpenedFileResult(
            handle: handle,
            snapshot: snapshot,
            canonicalPath: canonicalTarget,
            canonicalRoot: canonicalRoot
        )
    }

    public static func fileState(targetPath: String, rootPath: String) -> DiskFileState {
        guard let (canonicalTarget, _) = try? validateContainedPath(targetPath: targetPath, rootPath: rootPath) else {
            return .unreadable
        }
        var info = stat()
        guard lstat(canonicalTarget, &info) == 0 else {
            return (errno == ENOENT || errno == ENOTDIR) ? .notFound : .unreadable
        }
        return .available
    }

    public static func readLeadingBytes(
        targetPath: String,
        rootPath: String,
        maxBytes: Int
    ) throws(DiskReadingError) -> Data {
        let bounded = max(0, min(maxBytes, FileReaderLimits.maxLeadingBytes))
        let opened = try openFile(targetPath: targetPath, rootPath: rootPath)
        defer { try? opened.handle.close() }
        do {
            return try opened.handle.read(upToCount: bounded) ?? Data()
        } catch {
            throw .readFailed
        }
    }

    /// Recursively sums regular file sizes inside `targetPath` without leaving `rootPath`.
    ///
    /// Returns a non-negative byte count when every directory and entry could be inspected.
    /// If any directory or entry could not be read (e.g. `EACCES`), returns the partial sum
    /// encoded as its bitwise complement (`~total`, strictly negative) so the existing
    /// `Int64` XPC protocol carries both the partial sum and partial flag without changing wire shape.
    public static func folderSize(
        targetPath: String,
        rootPath: String,
        maxEntries: Int = FileReaderLimits.maxEntries
    ) throws(DiskReadingError) -> Int64 {
        let (canonicalTarget, _) = try validateContainedPath(
            targetPath: targetPath,
            rootPath: rootPath
        )
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey, .fileSizeKey]
        let keySet = Set(keys)
        var total: Int64 = 0
        var partial = false
        var seen = 0
        var stack: [URL] = [URL(fileURLWithPath: canonicalTarget, isDirectory: true)]
        while let current = stack.popLast(), seen < maxEntries {
            guard let children = try? FileManager.default.contentsOfDirectory(
                at: current,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
            ) else {
                partial = true
                continue
            }
            for child in children {
                guard seen < maxEntries else { break }
                guard let values = try? child.resourceValues(forKeys: keySet) else {
                    partial = true
                    continue
                }
                guard values.isSymbolicLink != true else { continue }
                if values.isDirectory == true {
                    stack.append(child)
                } else if values.isRegularFile == true {
                    seen += 1
                    let (sum, overflow) = total.addingReportingOverflow(Int64(max(0, values.fileSize ?? 0)))
                    if overflow {
                        total = Int64.max
                        partial = true
                    } else {
                        total = sum
                    }
                }
            }
        }
        return partial ? ~total : total
    }

    private static func mapErrno(_ code: Int32) -> DiskReadingError {
        switch code {
        case ENOENT, ENOTDIR: return .notFound
        case EACCES, EPERM: return .accessDenied
        case ELOOP: return .symlinkRejected
        default: return .readFailed
        }
    }
}
