import CoreGraphics
import Foundation

/// Bookmark state for parent-folder sandbox access.
public enum BookmarkState: Equatable, Sendable {
    case none
    case active
    case staleNeedsRefresh
    case invalidRequiresReselection
}

/// Access mode governing whether sibling-image navigation is enabled.
public enum AccessMode: Equatable, Sendable {
    case singleFile(url: URL)
    case folder(rootURL: URL, bookmarkState: BookmarkState)
}

/// Canonicalized regular file entry inside a browsed directory.
public struct ImageEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let url: URL
    public let detectedFormat: ImageFormat?
    public let fileSizeBytes: Int64

    public init(id: String, url: URL, detectedFormat: ImageFormat?, fileSizeBytes: Int64) {
        self.id = id
        self.url = url
        self.detectedFormat = detectedFormat
        self.fileSizeBytes = fileSizeBytes
    }
}

/// Observable value-type state for an active viewer session.
public struct ViewerSession: Equatable, Sendable {
    public static let minZoom: Double = ViewTransform.minZoom
    public static let maxZoom: Double = ViewTransform.maxZoom
    public static let maxPanCoordinate: Double = ViewTransform.maxPanCoordinate
    public static let minSlideshowInterval: Double = 0.5
    public static let maxSlideshowInterval: Double = 60.0

    public var accessMode: AccessMode
    public var entries: [ImageEntry]
    public var currentIndex: Int?
    public var generation: UInt64
    public var transform: ViewTransform
    public var slideshowIntervalSeconds: Double
    public var isSlideshowActive: Bool
    public var localePreference: AppLocale
    /// Not persisted (always starts hidden on launch per 008 clarification).
    public var isInfoHUDVisible: Bool
    /// Not persisted (always starts hidden on launch per 008 clarification).
    public var isSidebarVisible: Bool

    public var zoomScale: Double {
        get { transform.zoomScale }
        set { transform.setZoom(newValue) }
    }

    public var panOffset: CGPoint {
        get { transform.panOffset }
        set { transform.setPan(newValue) }
    }

    public init(
        accessMode: AccessMode,
        entries: [ImageEntry] = [],
        currentIndex: Int? = nil,
        generation: UInt64 = 0,
        zoomScale: Double = 1.0,
        panOffset: CGPoint = .zero,
        slideshowIntervalSeconds: Double = 3.0,
        isSlideshowActive: Bool = false,
        localePreference: AppLocale = .system,
        isInfoHUDVisible: Bool = false,
        isSidebarVisible: Bool = false
    ) {
        self.accessMode = accessMode
        self.entries = entries
        self.currentIndex = currentIndex
        self.generation = generation
        self.transform = ViewTransform(zoomScale: zoomScale, panOffset: panOffset)
        self.slideshowIntervalSeconds = Self.clampSlideshow(slideshowIntervalSeconds)
        self.isSlideshowActive = isSlideshowActive
        self.localePreference = localePreference
        self.isInfoHUDVisible = isInfoHUDVisible
        self.isSidebarVisible = isSidebarVisible
    }

    public var canNavigateSiblings: Bool {
        if case .folder = accessMode, entries.count > 1 {
            return true
        }
        return false
    }

    public var isZoomedIn: Bool {
        transform.fitMode == .manual && transform.zoomScale > 1.0
    }

    public var currentEntry: ImageEntry? {
        guard let currentIndex, entries.indices.contains(currentIndex) else {
            return nil
        }
        return entries[currentIndex]
    }

    public mutating func setZoom(_ value: Double) {
        transform.setZoom(value)
    }

    public mutating func setPan(_ offset: CGPoint) {
        transform.setPan(offset)
    }

    public mutating func fitToWindow() {
        transform.fitToWindow()
    }

    public mutating func actualSize() {
        transform.actualSize()
    }

    public mutating func rotateClockwise() {
        transform.rotateClockwise()
    }

    public mutating func rotateCounterClockwise() {
        transform.rotateCounterClockwise()
    }

    public mutating func setSlideshowInterval(_ seconds: Double) {
        slideshowIntervalSeconds = Self.clampSlideshow(seconds)
    }

    @discardableResult
    public mutating func selectIndex(_ index: Int) -> Bool {
        guard entries.indices.contains(index) else { return false }
        currentIndex = index
        transform.reset()
        generation &+= 1
        return true
    }

    @discardableResult
    public mutating func nextImage() -> Bool {
        guard canNavigateSiblings, let idx = currentIndex else { return false }
        currentIndex = (idx + 1) % entries.count
        transform.reset()
        generation &+= 1
        return true
    }

    @discardableResult
    public mutating func previousImage() -> Bool {
        guard canNavigateSiblings, let idx = currentIndex else { return false }
        currentIndex = (idx - 1 + entries.count) % entries.count
        transform.reset()
        generation &+= 1
        return true
    }

    private static func clampSlideshow(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return 3.0 }
        return min(max(seconds, minSlideshowInterval), maxSlideshowInterval)
    }
}

/// Monotonic generation token actor preventing stale out-of-order decode overwrites.
public actor GenerationCoordinator {
    private var current: UInt64 = 0

    public init() {}

    public func advance() -> UInt64 {
        current &+= 1
        return current
    }

    public func isCurrent(_ token: UInt64) -> Bool {
        token == current
    }
}
