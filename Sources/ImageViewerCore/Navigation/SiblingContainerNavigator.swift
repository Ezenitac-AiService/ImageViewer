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
        let candidates = Self.siblingCandidates(of: location, root: root, sortMode: naturalSortMode)
        guard let currentIndex = candidates.firstIndex(where: { $0.url.path == location.url.path }) else { return nil }

        let step = direction == .next ? 1 : -1
        var index = currentIndex + step
        while index >= 0 && index < candidates.count {
            let candidate = candidates[index]
            switch candidate {
            case .folder(let url):
                if Self.folderQualifies(url) { return candidate }
            case .archive(let url, _):
                if await cache.qualify(url, using: qualifier).qualifies { return candidate }
            }
            index += step
        }
        return nil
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
