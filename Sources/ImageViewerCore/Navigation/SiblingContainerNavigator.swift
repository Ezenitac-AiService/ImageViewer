import Foundation

/// Verdict of the jump-target rule for an archive (`017`, Q8; data-model §4 `ArchiveQualification`).
public enum ArchiveQualification: Equatable, Sendable {
    case hasImages
    /// Encrypted archives qualify and present the password overlay on arrival.
    case encrypted
    case empty
    case corrupt
    /// Helper crash/timeout: skipped now, but not cached so a later jump may retry.
    case transientFailure

    public var qualifies: Bool { self == .hasImages || self == .encrypted }
    public var isCacheable: Bool { self != .transientFailure }
}

/// Narrow boundary for reading an archive's central directory (contract C3).
/// Production: `XPCArchiveQualifier` (inside `DecoderService.xpc`). Tests: real in-process `ZipArchiveReader`.
public protocol ArchiveQualifying: Sendable {
    func qualify(archiveURL: URL) async -> ArchiveQualification
}

/// Session verdict cache keyed by canonical archive path: no retry storms on corrupt archives.
public actor ArchiveQualificationCache {
    private var verdicts: [String: ArchiveQualification] = [:]

    public init() {}

    public func verdict(for url: URL) -> ArchiveQualification? {
        verdicts[ContainerLocation.canonicalize(url).path]
    }

    public func qualify(_ url: URL, using qualifier: ArchiveQualifying) async -> ArchiveQualification {
        let key = ContainerLocation.canonicalize(url).path
        if let cached = verdicts[key] { return cached }
        let result = await qualifier.qualify(archiveURL: url)
        if result.isCacheable { verdicts[key] = result }
        return result
    }

    public func removeAll() {
        verdicts.removeAll()
    }
}

/// Result of searching for an adjacent qualifying container (`027` T018).
/// Distinguishes found, nothing qualifying, and unreadable list/folder/archive.
public enum SiblingSearchResult: Equatable, Sendable {
    case found(ContainerLocation)
    case none
    /// Nothing qualifying was found, and at least one directory listing, candidate folder,
    /// or archive could not be read. `name` is the display name of the first unreadable place.
    case unreadable(name: String)
}

/// Direct child entry returned by `SiblingDirectoryListing` (`027` T018).
public struct SiblingChildEntry: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case folder
        case archive
        case image
        case video
        case other
    }

    public let url: URL
    public let name: String
    public let kind: Kind

    public init(url: URL, name: String, kind: Kind) {
        self.url = url
        self.name = name
        self.kind = kind
    }
}

/// Narrow boundary for listing a folder's direct children during sibling search (`027` T018).
/// Production: `PlaceReaderSiblingListing` in `ImageViewerMacApp` (via `FileReaderService.xpc`).
public protocol SiblingDirectoryListing: Sendable {
    func listDirectChildren(of folder: URL, sortMode: NaturalSortMode) async throws -> [SiblingChildEntry]
}

/// Default direct `FileManager` listing for Core callers and tests.
/// Throws instead of swallowing read errors so callers can report `error.placeUnread`.
public struct FileManagerSiblingDirectoryListing: SiblingDirectoryListing {
    public init() {}

    public func listDirectChildren(of folder: URL, sortMode: NaturalSortMode) async throws -> [SiblingChildEntry] {
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]
        let children = try FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        )
        let entries: [SiblingChildEntry] = children.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true else { return nil }
            let name = url.lastPathComponent
            if values.isDirectory == true {
                return SiblingChildEntry(url: url, name: name, kind: .folder)
            }
            guard values.isRegularFile == true else { return nil }
            let ext = url.pathExtension.lowercased()
            if DirectoryEnumerator.archiveExtensions.contains(ext) {
                return SiblingChildEntry(url: url, name: name, kind: .archive)
            }
            if DirectoryEnumerator.videoExtensions.contains(ext) {
                return SiblingChildEntry(url: url, name: name, kind: .video)
            }
            if DirectoryEnumerator.candidateExtensions.contains(ext) {
                return SiblingChildEntry(url: url, name: name, kind: .image)
            }
            return nil
        }
        return NaturalFilenameComparator.sorted(entries, mode: sortMode) { $0.name }
    }
}

/// Mixed folder + `.zip`/`.cbz` sibling traversal (`017`, R2, FR-006; data-model §4 `SiblingContainerNavigator`).
/// Never lists anything at or above the authorized root and never follows symlinks (CWE-22).
public struct SiblingContainerNavigator: Sendable {
    public let qualifier: ArchiveQualifying
    public let cache: ArchiveQualificationCache

    public init(qualifier: ArchiveQualifying, cache: ArchiveQualificationCache = ArchiveQualificationCache()) {
        self.qualifier = qualifier
        self.cache = cache
    }

    public func adjacent(
        from location: ContainerLocation,
        root: URL,
        direction: FolderNavigationDirection,
        naturalSortMode: NaturalSortMode
    ) async -> ContainerLocation? {
        switch await searchAdjacent(
            from: location,
            root: root,
            direction: direction,
            naturalSortMode: naturalSortMode
        ) {
        case .found(let target): return target
        case .none, .unreadable: return nil
        }
    }

    /// Searches for the next/previous qualifying container, distinguishing `.found`, `.none`, and `.unreadable`.
    /// Unreadable archives (`.transientFailure`) and unreadable folders are skipped and never cached as corrupt.
    public func searchAdjacent(
        from location: ContainerLocation,
        root: URL,
        direction: FolderNavigationDirection,
        naturalSortMode: NaturalSortMode,
        listing: SiblingDirectoryListing = FileManagerSiblingDirectoryListing()
    ) async -> SiblingSearchResult {
        let canonicalRoot = ContainerLocation.canonicalize(root)
        let normalizedLocationPath = ContainerLocation.normalizeCanonicalPath(location.url.path)
        if case .folder = location, normalizedLocationPath == canonicalRoot.path { return .none }
        guard let parent = location.parentFolderURL,
              ContainerLocation.isInside(parent, root: canonicalRoot) else { return .none }

        let rawChildren: [SiblingChildEntry]
        do {
            rawChildren = try await listing.listDirectChildren(of: parent, sortMode: naturalSortMode)
        } catch {
            return .unreadable(name: parent.lastPathComponent)
        }

        let candidates: [ContainerLocation] = NaturalFilenameComparator.sorted(
            rawChildren.compactMap { entry -> ContainerLocation? in
                switch entry.kind {
                case .folder:
                    return ContainerLocation.canonicalFolder(entry.url, canonicalRoot: canonicalRoot)
                        ?? ContainerLocation.folder(entry.url, authorizedRoot: canonicalRoot)
                case .archive:
                    return ContainerLocation.canonicalArchive(entry.url, canonicalRoot: canonicalRoot)
                        ?? ContainerLocation.archive(entry.url, authorizedRoot: canonicalRoot)
                case .image, .video, .other:
                    return nil
                }
            },
            mode: naturalSortMode
        ) { $0.url.lastPathComponent }

        guard let currentIndex = candidates.firstIndex(where: {
            ContainerLocation.normalizeCanonicalPath($0.url.path) == normalizedLocationPath
        }) else { return .none }

        let step = direction == .next ? 1 : -1
        var index = currentIndex + step
        var firstUnreadableName: String?

        while index >= 0 && index < candidates.count {
            let candidate = candidates[index]
            switch candidate {
            case .folder(let url):
                do {
                    let children = try await listing.listDirectChildren(of: url, sortMode: naturalSortMode)
                    if children.contains(where: { $0.kind == .image || $0.kind == .video }) {
                        return .found(candidate)
                    }
                } catch {
                    if firstUnreadableName == nil { firstUnreadableName = url.lastPathComponent }
                }
            case .archive(let url, _):
                let verdict = await cache.qualify(url, using: qualifier)
                if verdict.qualifies { return .found(candidate) }
                if verdict == .transientFailure && firstUnreadableName == nil {
                    firstUnreadableName = url.lastPathComponent
                }
            }
            index += step
        }
        if let name = firstUnreadableName {
            return .unreadable(name: name)
        }
        return .none
    }

    /// Direct children of the container's parent folder that could be jump targets, in natural order.
    /// Empty when `location` is the authorized root itself or its parent lies outside the root.
    public static func siblingCandidates(
        of location: ContainerLocation,
        root: URL,
        sortMode: NaturalSortMode
    ) -> [ContainerLocation] {
        let canonicalRoot = ContainerLocation.canonicalize(root)
        if case .folder(let url) = location, url.path == canonicalRoot.path { return [] }
        guard let parent = location.parentFolderURL,
              ContainerLocation.isInside(parent, root: canonicalRoot) else { return [] }

        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: parent,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        ) else { return [] }

        let candidates: [ContainerLocation] = children.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true else { return nil }
            if values.isDirectory == true {
                return ContainerLocation.folder(url, authorizedRoot: canonicalRoot)
            }
            if values.isRegularFile == true,
               DirectoryEnumerator.archiveExtensions.contains(url.pathExtension.lowercased()) {
                return ContainerLocation.archive(url, authorizedRoot: canonicalRoot)
            }
            return nil
        }
        return NaturalFilenameComparator.sorted(candidates, mode: sortMode) { $0.url.lastPathComponent }
    }

    /// A folder qualifies only if its direct children contain >= 1 supported image or video (Q8).
    public static func folderQualifies(_ folder: URL) -> Bool {
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isRegularFileKey]
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        ) else { return false }
        return children.contains { url in
            let ext = url.pathExtension.lowercased()
            guard DirectoryEnumerator.candidateExtensions.contains(ext)
                || DirectoryEnumerator.videoExtensions.contains(ext) else { return false }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return false }
            return values.isSymbolicLink != true && values.isRegularFile == true
        }
    }
}
