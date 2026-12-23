import Foundation

/// Resolved folder bookmark state returned by `FolderBookmarkStoring`.
public struct ResolvedFolderBookmark: Equatable, Sendable {
    public let url: URL
    public let isStale: Bool

    public init(url: URL, isStale: Bool) {
        self.url = url
        self.isStale = isStale
    }
}

/// Result of loading persisted settings (always returns finite safe settings).
public struct SettingsLoadResult: Equatable, Sendable {
    public let settings: AppSettings
    public let recoveredFromError: ViewerError?
    /// The file held an out-of-range `lockedZoomScale`; `settings` has the clamped value (`018` T076).
    public let didClampLockedZoom: Bool

    public init(settings: AppSettings, recoveredFromError: ViewerError? = nil, didClampLockedZoom: Bool = false) {
        self.settings = settings
        self.recoveredFromError = recoveredFromError
        self.didClampLockedZoom = didClampLockedZoom
    }
}

/// Inspects and safely decodes validated raster/animated inputs.
public protocol ImageDecoding: Sendable {
    func inspectMetadata(url: URL, limits: ResourceLimits) throws -> ImageMetadata
    func decodeFrame(url: URL, index: Int, maxPixelSize: Int?, limits: ResourceLimits) throws -> DecodedImageFrame
}

/// Manages macOS App Sandbox Security-Scoped Bookmarks for parent folders.
public protocol FolderBookmarkStoring: Sendable {
    func createBookmark(for folderURL: URL) throws -> Data
    func resolveBookmark(_ data: Data) throws -> ResolvedFolderBookmark
}

/// Enumerates regular non-symlink image files inside a root directory.
public protocol DirectoryEnumerating: Sendable {
    func enumerateImages(in rootURL: URL) throws -> [ImageEntry]
}

/// Persists validated `AppSettings` atomically with 64 KB cap and symlink rejection.
public protocol SettingsPersisting: Sendable {
    func load() -> SettingsLoadResult
    func save(_ settings: AppSettings) throws
}

/// Presents native file/folder panels (macOS `NSOpenPanel` boundary).
@MainActor
public protocol FilePanelPresenting {
    func chooseImageOrFolder() -> URL?
    func chooseParentFolder(suggestedURL: URL?) -> URL?
}
