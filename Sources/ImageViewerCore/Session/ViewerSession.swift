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
    case archive(archiveURL: URL, entryCount: Int)
}

/// Canonicalized regular file or read-only archive entry.
public struct ImageEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let url: URL
    public let detectedFormat: ImageFormat?
    public let fileSizeBytes: Int64
    public let archiveDescriptor: ArchiveEntryDescriptor?
    public let mediaKind: MediaKind

    public init(
        id: String,
        url: URL,
        detectedFormat: ImageFormat?,
        fileSizeBytes: Int64,
        archiveDescriptor: ArchiveEntryDescriptor? = nil,
        mediaKind: MediaKind = .image
    ) {
        self.id = id
        self.url = url
        self.detectedFormat = detectedFormat
        self.fileSizeBytes = fileSizeBytes
        self.archiveDescriptor = archiveDescriptor
        self.mediaKind = mediaKind
    }

    /// The same file under a new name in the same folder. A recursive listing uses the relative path
    /// as the ID, so only its last component changes.
    public func relocated(to newURL: URL) -> ImageEntry {
        let folder = id.lastIndex(of: "/").map { String(id[...$0]) } ?? ""
        return ImageEntry(id: folder + newURL.lastPathComponent, url: newURL, detectedFormat: detectedFormat,
                          fileSizeBytes: fileSizeBytes, archiveDescriptor: archiveDescriptor, mediaKind: mediaKind)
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
        switch accessMode {
        case .folder, .archive:
            return entries.count > 1
        case .singleFile:
            return false
        }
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

    /// Removes the entry with `id` and advances `currentIndex` safely to the next entry,
    /// previous entry (when deleting the last item), or `nil` (when empty).
    @discardableResult
    public mutating func removeEntry(id: String) -> (entry: ImageEntry, index: Int)? {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = entries.remove(at: idx)
        if entries.isEmpty {
            currentIndex = nil
        } else if idx >= entries.count {
            currentIndex = entries.count - 1
        } else {
            currentIndex = idx
        }
        transform.reset()
        generation &+= 1
        return (removed, idx)
    }

    /// Restores a previously trashed entry back into the session and selects it.
    public mutating func insertRestoredEntry(_ entry: ImageEntry, at index: Int) {
        guard !entries.contains(where: { $0.id == entry.id }) else { return }
        let clamped = max(0, min(index, entries.count))
        entries.insert(entry, at: clamped)
        currentIndex = clamped
        transform.reset()
        generation &+= 1
    }

    /// Removes every entry in `ids` in one pass (`018` T081) and returns the removed entries with
    /// their index before the removal. The current entry stays current when it survives; otherwise
    /// the next surviving entry (or the last one) becomes current.
    @discardableResult
    public mutating func removeEntries(ids: Set<String>) -> [(entry: ImageEntry, index: Int)] {
        var removed: [(entry: ImageEntry, index: Int)] = []
        var kept: [ImageEntry] = []
        kept.reserveCapacity(entries.count)
        var newCurrent: Int?
        for (index, entry) in entries.enumerated() {
            if index == currentIndex { newCurrent = kept.count }
            if ids.contains(entry.id) { removed.append((entry, index)) } else { kept.append(entry) }
        }
        guard !removed.isEmpty else { return [] }
        entries = kept
        currentIndex = kept.isEmpty ? nil : min(newCurrent ?? 0, kept.count - 1)
        transform.reset()
        generation &+= 1
        return removed
    }

    /// Puts entries back at their original indexes in one pass and selects the first of them.
    /// Entries already listed are skipped.
    public mutating func insertRestoredEntries(_ restored: [(entry: ImageEntry, index: Int)]) {
        var known = Set(entries.map(\.id))
        let pending = restored.filter { known.insert($0.entry.id).inserted }.sorted { $0.index < $1.index }
        guard !pending.isEmpty else { return }
        var merged: [ImageEntry] = []
        merged.reserveCapacity(entries.count + pending.count)
        var rest = entries[...]
        var firstRestored: Int?
        for item in pending {
            while merged.count < item.index, let next = rest.popFirst() { merged.append(next) }
            if firstRestored == nil { firstRestored = merged.count }
            merged.append(item.entry)
        }
        merged.append(contentsOf: rest)
        entries = merged
        currentIndex = firstRestored
        transform.reset()
        generation &+= 1
    }

    /// Replaces an existing entry in-place (used for Rename and Rename Undo, `015`).
    @discardableResult
    public mutating func replaceEntry(id: String, with updated: ImageEntry) -> Int? {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return nil }
        entries[idx] = updated
        generation &+= 1
        return idx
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
