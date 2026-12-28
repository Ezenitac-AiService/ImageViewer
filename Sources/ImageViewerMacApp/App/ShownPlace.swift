import Foundation
import ImageViewerCore

/// Cached canonical identity of the folder, archive, or file currently shown in a tab (`027` T009).
/// Drawing, shortcuts, breadcrumbs, sidebar rows, file-change routing, and group validation read
/// these cached values instead of resolving symlinks or querying writability on the disk.
public struct ShownPlace: Equatable, Sendable {
    /// Canonical (symlink-resolved, standardized, no trailing slash) URL of the shown location.
    public let url: URL
    /// Canonical URL of the authorized root folder (or the folder itself / single file's parent).
    public let root: URL
    /// Whether the shown folder was writable when opened.
    public let isWritable: Bool

    public init(url: URL, root: URL, isWritable: Bool) {
        self.url = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(url.path), isDirectory: false)
        self.root = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(root.path), isDirectory: false)
        self.isWritable = isWritable
    }

    /// Canonical path of `url`.
    public var path: String { url.path }
    /// Canonical path of `root`.
    public var rootPath: String { root.path }
}
