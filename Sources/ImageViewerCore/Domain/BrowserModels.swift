import Foundation

/// Top-level presentation mode switching between single-image canvas and thumbnail browser (`013`).
public enum BrowserViewMode: String, Codable, Equatable, Sendable {
    case singleImage
    case browser
}

/// User-selectable Thumbnail Browser layout style (`013`, `Q1: A`).
public enum BrowserLayoutStyle: String, Codable, CaseIterable, Equatable, Sendable {
    case grid      // default uniform tile grid
    case waterfall // multi-column LazyVStack masonry ("Column Waterfall")
    case justified // `017` row-balanced flush rows (`JustifiedRowLayout`)
}

/// Archive container format badge (`017`).
public enum ArchiveFormat: String, Codable, Equatable, Hashable, Sendable {
    case zip
    case cbz

    public init?(pathExtension: String) {
        self.init(rawValue: pathExtension.lowercased())
    }
}

/// Kind of a browser item (`017`, data-model §1 `BrowserItem.kind`).
public enum ItemKind: Equatable, Hashable, Sendable {
    case folder
    case archive(ArchiveFormat)
    case image
    case video

    public var isContainer: Bool {
        switch self {
        case .folder, .archive: return true
        case .image, .video: return false
        }
    }
}

/// One card in the gallery browser (`017`, data-model §1 `BrowserItem`).
public struct BrowserItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: ItemKind
    public let name: String
    public let url: URL
    /// Pre-folded once at scan time (R6).
    public let searchKey: String
    public let fileSize: Int64?
    public let modifiedAt: Date?
    public var tags: Set<FinderColorTag>
    /// `nil` until known; containers are always `1.0`.
    public var aspectRatio: Double?
    /// Filled asynchronously from XPC metadata (R7).
    public var captureDate: Date?
    public var isEncryptedArchive: Bool
    public let entry: ImageEntry?

    public init(
        id: String,
        kind: ItemKind,
        name: String,
        url: URL,
        fileSize: Int64? = nil,
        modifiedAt: Date? = nil,
        tags: Set<FinderColorTag> = [],
        aspectRatio: Double? = nil,
        captureDate: Date? = nil,
        isEncryptedArchive: Bool = false,
        entry: ImageEntry? = nil
    ) {
        self.id = id
        self.kind = kind
        self.name = name
        self.url = url
        self.searchKey = Self.foldedSearchKey(name)
        self.fileSize = fileSize
        self.modifiedAt = modifiedAt
        self.tags = tags
        self.aspectRatio = kind.isContainer ? 1.0 : aspectRatio
        self.captureDate = captureDate
        self.isEncryptedArchive = isEncryptedArchive
        self.entry = entry
    }

    /// The same file under a new name in the same folder (`019` T109).
    public func renamed(to id: String) -> BrowserItem {
        let name = String(id[(id.lastIndex(of: "/").map { id.index(after: $0) } ?? id.startIndex)...])
        let newURL = url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: kind == .folder)
        return BrowserItem(id: id, kind: kind, name: name, url: newURL, fileSize: fileSize, modifiedAt: modifiedAt, tags: tags,
                           aspectRatio: aspectRatio, captureDate: captureDate, isEncryptedArchive: isEncryptedArchive,
                           entry: entry?.relocated(to: newURL))
    }

    public static func foldedSearchKey(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}

/// Exact counts used for the filtered half of the toolbar summary.
public struct MediaCounts: Equatable, Sendable {
    public var folders: Int
    public var archives: Int
    public var images: Int
    public var videos: Int

    public init(folders: Int = 0, archives: Int = 0, images: Int = 0, videos: Int = 0) {
        self.folders = folders
        self.archives = archives
        self.images = images
        self.videos = videos
    }

    public init(items: [BrowserItem]) {
        self.init()
        for item in items {
            switch item.kind {
            case .folder: folders += 1
            case .archive: archives += 1
            case .image: images += 1
            case .video: videos += 1
            }
        }
    }
}

/// Toolbar media summary (`017`, data-model §1 `MediaSummary`). `nil` counts mean "counting…" (Q14).
public struct MediaSummary: Equatable, Sendable {
    public var folders: Int?
    public var archives: Int?
    public var images: Int?
    public var videos: Int?
    /// Present while a filter is active (`12 / 45 images`, Q7).
    public var filtered: MediaCounts?

    public static let counting = MediaSummary(folders: nil, archives: nil, images: nil, videos: nil)

    public init(folders: Int?, archives: Int?, images: Int?, videos: Int?, filtered: MediaCounts? = nil) {
        self.folders = folders
        self.archives = archives
        self.images = images
        self.videos = videos
        self.filtered = filtered
    }

    /// Archive count is omitted while recursive mode is on (Q21).
    public init(items: [BrowserItem], recursive: Bool, filteredItems: [BrowserItem]? = nil) {
        let counts = MediaCounts(items: items)
        self.init(
            folders: counts.folders,
            archives: recursive ? nil : counts.archives,
            images: counts.images,
            videos: counts.videos,
            filtered: filteredItems.map { MediaCounts(items: $0) }
        )
    }

    public var isCounting: Bool {
        images == nil || videos == nil || folders == nil
    }
}

/// Clean-room pure masonry column distributor avoiding eager SwiftUI `Layout` passes (`P1`).
public enum MasonryColumnDistributor {
    public static func columnCount(forWidth width: Double, minCardWidth: Double = 180.0) -> Int {
        guard width.isFinite, width > 0, minCardWidth.isFinite, minCardWidth > 0 else {
            return 2
        }
        return max(1, min(8, Int(floor(width / minCardWidth))))
    }

    public static func distribute(
        entries: [ImageEntry],
        aspectRatios: [String: Double],
        columnCount: Int,
        columnWidth: Double,
        spacing: Double = 10.0
    ) -> [[ImageEntry]] {
        let count = max(1, min(8, columnCount))
        var columns = Array(repeating: [ImageEntry](), count: count)
        var heights = Array(repeating: 0.0, count: count)
        let safeWidth = max(40.0, columnWidth.isFinite ? columnWidth : 180.0)

        for entry in entries {
            var shortestIdx = 0
            for i in 1..<count where heights[i] < heights[shortestIdx] {
                shortestIdx = i
            }
            columns[shortestIdx].append(entry)
            let rawRatio = aspectRatios[entry.id] ?? 1.0
            let clampedRatio = (rawRatio.isFinite && rawRatio > 0.1) ? min(rawRatio, 10.0) : 1.0
            heights[shortestIdx] += (safeWidth / clampedRatio) + spacing
        }
        return columns
    }
}
