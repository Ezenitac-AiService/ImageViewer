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
    public static let minZoom: Double = 0.1
    public static let maxZoom: Double = 32.0
    public static let maxPanCoordinate: Double = 100_000.0
    public static let minSlideshowInterval: Double = 0.5
    public static let maxSlideshowInterval: Double = 60.0

    public var accessMode: AccessMode
    public var entries: [ImageEntry]
    public var currentIndex: Int?
    public var generation: UInt64
    public var zoomScale: Double
    public var panOffset: CGPoint
    public var slideshowIntervalSeconds: Double
    public var isSlideshowActive: Bool
    public var localePreference: AppLocale

    public init(
        accessMode: AccessMode,
        entries: [ImageEntry] = [],
        currentIndex: Int? = nil,
        generation: UInt64 = 0,
        zoomScale: Double = 1.0,
        panOffset: CGPoint = .zero,
        slideshowIntervalSeconds: Double = 3.0,
        isSlideshowActive: Bool = false,
        localePreference: AppLocale = .system
    ) {
        self.accessMode = accessMode
        self.entries = entries
        self.currentIndex = currentIndex
        self.generation = generation
        self.zoomScale = Self.clampZoom(zoomScale)
        self.panOffset = Self.clampPan(panOffset)
        self.slideshowIntervalSeconds = Self.clampSlideshow(slideshowIntervalSeconds)
        self.isSlideshowActive = isSlideshowActive
        self.localePreference = localePreference
    }

    public var canNavigateSiblings: Bool {
        if case .folder = accessMode, entries.count > 1 {
            return true
        }
        return false
    }

    public var currentEntry: ImageEntry? {
        guard let currentIndex, entries.indices.contains(currentIndex) else {
            return nil
        }
        return entries[currentIndex]
    }

    public mutating func setZoom(_ value: Double) {
        zoomScale = Self.clampZoom(value)
    }

    public mutating func setPan(_ offset: CGPoint) {
        panOffset = Self.clampPan(offset)
    }

    public mutating func setSlideshowInterval(_ seconds: Double) {
        slideshowIntervalSeconds = Self.clampSlideshow(seconds)
    }

    @discardableResult
    public mutating func nextImage() -> Bool {
        guard canNavigateSiblings, let idx = currentIndex else { return false }
        currentIndex = (idx + 1) % entries.count
        generation &+= 1
        return true
    }

    @discardableResult
    public mutating func previousImage() -> Bool {
        guard canNavigateSiblings, let idx = currentIndex else { return false }
        currentIndex = (idx - 1 + entries.count) % entries.count
        generation &+= 1
        return true
    }

    private static func clampZoom(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(max(value, minZoom), maxZoom)
    }

    private static func clampPan(_ point: CGPoint) -> CGPoint {
        let x = point.x.isFinite ? min(max(Double(point.x), -maxPanCoordinate), maxPanCoordinate) : 0
        let y = point.y.isFinite ? min(max(Double(point.y), -maxPanCoordinate), maxPanCoordinate) : 0
        return CGPoint(x: x, y: y)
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
