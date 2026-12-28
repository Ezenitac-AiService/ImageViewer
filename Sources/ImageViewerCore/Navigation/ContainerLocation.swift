import Foundation

/// Security-scope lease policy (`017`, R1): one lease on the authorized root for the whole session.
public enum SecurityScopePolicy {
    /// Opening an archive keeps the root lease when the archive's folder lies inside the authorized root.
    public static func shouldReleaseScope(openingArchive archiveURL: URL, authorizedRoot: URL?) -> Bool {
        guard let authorizedRoot else { return true }
        let parent = ContainerLocation.canonicalize(archiveURL.deletingLastPathComponent())
        return !ContainerLocation.isInside(parent, root: authorizedRoot)
    }
}

/// A browsable container: an authorized folder or a read-only `.zip`/`.cbz` virtual container (`017`, R1).
/// Every value is canonical (symlink-resolved, standardized) and validated against the authorized root.
public enum ContainerLocation: Hashable, Sendable {
    case folder(URL)
    case archive(URL, parentFolder: URL)

    // MARK: - Validated construction

    /// Returns a folder location only when `url` equals `authorizedRoot` or lies strictly inside it (CWE-22).
    public static func folder(_ url: URL, authorizedRoot: URL) -> ContainerLocation? {
        let canonical = canonicalize(url)
        guard isInside(canonical, root: authorizedRoot) else { return nil }
        return .folder(canonical)
    }

    /// Returns an archive location for a `zip`/`cbz` file whose containing folder is inside the root.
    public static func archive(_ url: URL, authorizedRoot: URL) -> ContainerLocation? {
        let canonical = canonicalize(url)
        guard DirectoryEnumerator.archiveExtensions.contains(canonical.pathExtension.lowercased()) else { return nil }
        let parent = canonicalize(canonical.deletingLastPathComponent())
        guard isInside(parent, root: authorizedRoot) else { return nil }
        return .archive(canonical, parentFolder: parent)
    }

    // MARK: - Disk-free construction from already-canonical paths (027 T008, R5)

    /// Pure string normalization (no filesystem call): strips trailing slash except for `/`.
    public static func normalizeCanonicalPath(_ path: String) -> String {
        var result = URL(fileURLWithPath: path, isDirectory: false).standardized.path
        if result.count > 1, result.hasSuffix("/") { result.removeLast() }
        return result
    }

    /// Delimiter-aware containment check over already-canonical paths without touching the disk.
    public static func isCanonicalPath(_ path: String, insideCanonicalRoot rootPath: String) -> Bool {
        let normalizedPath = normalizeCanonicalPath(path)
        let normalizedRoot = normalizeCanonicalPath(rootPath)
        if normalizedPath == normalizedRoot { return true }
        let prefix = normalizedRoot.hasSuffix("/") ? normalizedRoot : normalizedRoot + "/"
        return normalizedPath.hasPrefix(prefix)
    }

    /// Builds a folder location from already-canonical URLs without touching the disk.
    public static func canonicalFolder(_ canonicalURL: URL, canonicalRoot: URL) -> ContainerLocation? {
        let path = normalizeCanonicalPath(canonicalURL.path)
        guard isCanonicalPath(path, insideCanonicalRoot: canonicalRoot.path) else { return nil }
        return .folder(URL(fileURLWithPath: path, isDirectory: false))
    }

    /// Builds an archive location from already-canonical URLs without touching the disk.
    public static func canonicalArchive(_ canonicalURL: URL, canonicalRoot: URL) -> ContainerLocation? {
        let path = normalizeCanonicalPath(canonicalURL.path)
        let url = URL(fileURLWithPath: path, isDirectory: false)
        guard DirectoryEnumerator.archiveExtensions.contains(url.pathExtension.lowercased()) else { return nil }
        let parentPath = normalizeCanonicalPath(url.deletingLastPathComponent().path)
        guard isCanonicalPath(parentPath, insideCanonicalRoot: canonicalRoot.path) else { return nil }
        return .archive(url, parentFolder: URL(fileURLWithPath: parentPath, isDirectory: false))
    }

    /// Symlink-resolved, standardized, and without a trailing slash, so equal paths compare equal.
    public static func canonicalize(_ url: URL) -> URL {
        URL(fileURLWithPath: url.resolvingSymlinksInPath().standardizedFileURL.path, isDirectory: false)
    }

    /// Delimiter-aware containment check: `/root-evil` is never inside `/root`.
    public static func isInside(_ url: URL, root: URL) -> Bool {
        let path = canonicalize(url).path
        let rootPath = canonicalize(root).path
        if path == rootPath { return true }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return path.hasPrefix(prefix)
    }

    // MARK: - Properties

    public var url: URL {
        switch self {
        case .folder(let url): return url
        case .archive(let url, _): return url
        }
    }

    public var isArchive: Bool {
        if case .archive = self { return true }
        return false
    }

    /// The folder that contains this container (`nil` only for the filesystem root).
    public var parentFolderURL: URL? {
        switch self {
        case .folder(let url):
            let parent = Self.canonicalize(url.deletingLastPathComponent())
            return parent.path == url.path ? nil : parent
        case .archive(_, let parent):
            return parent
        }
    }

    public var displayName: String {
        LogRedactor.sanitize(url.lastPathComponent)
    }

    public func isInside(root: URL) -> Bool {
        switch self {
        case .folder(let url): return Self.isInside(url, root: root)
        case .archive(_, let parent): return Self.isInside(parent, root: root)
        }
    }

    /// Go Up target (`Q13`): archive → containing folder; folder → parent folder; `nil` at the root.
    public func parent(authorizedRoot: URL) -> ContainerLocation? {
        switch self {
        case .archive(_, let parent):
            return Self.folder(parent, authorizedRoot: authorizedRoot)
        case .folder(let url):
            guard url.path != Self.canonicalize(authorizedRoot).path,
                  let parent = parentFolderURL else { return nil }
            return Self.folder(parent, authorizedRoot: authorizedRoot)
        }
    }

    /// Breadcrumb segments. Ancestors above the authorized root are locked and never navigable.
    public func breadcrumb(authorizedRoot: URL) -> [BreadcrumbSegment] {
        let root = Self.canonicalize(authorizedRoot)
        var segments: [BreadcrumbSegment] = []

        // Locked ancestors above the root (display only).
        let rootComponents = root.pathComponents.filter { $0 != "/" }
        for name in rootComponents.dropLast() {
            segments.append(BreadcrumbSegment(name: LogRedactor.sanitize(name), location: nil, isLocked: true, isCurrent: false))
        }

        // Navigable segments from the root down to the current container.
        var chain: [ContainerLocation] = []
        var cursor: ContainerLocation? = self
        while let current = cursor, current.isInside(root: root) {
            chain.append(current)
            cursor = current.parent(authorizedRoot: root)
        }
        for (index, location) in chain.reversed().enumerated() {
            segments.append(BreadcrumbSegment(
                name: location.displayName,
                location: location,
                isLocked: false,
                isCurrent: index == chain.count - 1
            ))
        }
        return segments
    }

    /// Disk-free Go Up target using already-canonical paths (`027` T008, R5).
    public func canonicalParent(canonicalRoot: URL) -> ContainerLocation? {
        let rootPath = Self.normalizeCanonicalPath(canonicalRoot.path)
        switch self {
        case .archive(_, let parent):
            return Self.canonicalFolder(parent, canonicalRoot: URL(fileURLWithPath: rootPath, isDirectory: false))
        case .folder(let url):
            let currentPath = Self.normalizeCanonicalPath(url.path)
            guard currentPath != rootPath else { return nil }
            let parentPath = Self.normalizeCanonicalPath(url.deletingLastPathComponent().path)
            guard parentPath != currentPath else { return nil }
            return Self.canonicalFolder(
                URL(fileURLWithPath: parentPath, isDirectory: false),
                canonicalRoot: URL(fileURLWithPath: rootPath, isDirectory: false)
            )
        }
    }

    /// Disk-free breadcrumb segments using already-canonical paths (`027` T008, R5).
    public func canonicalBreadcrumb(canonicalRoot: URL) -> [BreadcrumbSegment] {
        let root = URL(fileURLWithPath: Self.normalizeCanonicalPath(canonicalRoot.path), isDirectory: false)
        var segments: [BreadcrumbSegment] = []

        let rootComponents = root.pathComponents.filter { $0 != "/" }
        for name in rootComponents.dropLast() {
            segments.append(BreadcrumbSegment(name: LogRedactor.sanitize(name), location: nil, isLocked: true, isCurrent: false))
        }

        var chain: [ContainerLocation] = []
        var cursor: ContainerLocation? = self
        while let current = cursor, Self.isCanonicalPath(current.url.path, insideCanonicalRoot: root.path) {
            if case .archive(_, let parent) = current, !Self.isCanonicalPath(parent.path, insideCanonicalRoot: root.path) {
                break
            }
            chain.append(current)
            cursor = current.canonicalParent(canonicalRoot: root)
        }
        for (index, location) in chain.reversed().enumerated() {
            segments.append(BreadcrumbSegment(
                name: location.displayName,
                location: location,
                isLocked: false,
                isCurrent: index == chain.count - 1
            ))
        }
        return segments
    }
}

public struct BreadcrumbSegment: Equatable, Sendable {
    public let name: String
    public let location: ContainerLocation?
    public let isLocked: Bool
    public let isCurrent: Bool

    public init(name: String, location: ContainerLocation?, isLocked: Bool, isCurrent: Bool) {
        self.name = name
        self.location = location
        self.isLocked = isLocked
        self.isCurrent = isCurrent
    }
}
