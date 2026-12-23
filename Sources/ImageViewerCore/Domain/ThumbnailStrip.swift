import Foundation

/// Visibility mode for the bottom horizontal thumbnail strip (`FR-001`, `FR-002`, `data-model.md` §1).
/// Defaults to `.alwaysShow` so users never experience unwanted auto-hide (`U8`).
public enum ThumbnailStripMode: String, CaseIterable, Codable, Sendable {
    case alwaysShow
    case autoHide
    case hidden

    public func nextMode() -> ThumbnailStripMode {
        switch self {
        case .alwaysShow: return .autoHide
        case .autoHide: return .hidden
        case .hidden: return .alwaysShow
        }
    }
}

/// Cache key for a decoded thumbnail (`data-model.md` §2).
///
/// `entryID` is kept exactly as listed: a recursive listing tells equal file names apart only by
/// their folder. Printing the key gives a sanitized basename, so it is safe to log.
public struct ThumbnailCacheKey: Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public static let minPixelSize = 32
    /// Raised from `256` for browser cards up to `360 pt × 2×` (`017`, research R4).
    public static let maxPixelSizeAllowed = 768
    public static let defaultPixelSize = 160

    public let entryID: String
    public let maxPixelSize: Int

    public init(entryID: String, maxPixelSize: Int = ThumbnailCacheKey.defaultPixelSize) {
        self.entryID = entryID
        self.maxPixelSize = min(max(maxPixelSize, Self.minPixelSize), Self.maxPixelSizeAllowed)
    }

    public var description: String {
        "\(LogRedactor.sanitize((entryID as NSString).lastPathComponent))@\(maxPixelSize)"
    }

    public var debugDescription: String { description }
}

/// Finite browser thumbnail sizes so cache keys stay bounded while the slider moves (`017`, R4).
public enum ThumbnailSizeBucket {
    public static let all = [160, 320, 512, 768]

    /// Smallest bucket `>= cardSize × scale`, capped at `768`.
    public static func pixelSize(forCardSize cardSize: Double, scale: Double) -> Int {
        let needed = cardSize * max(scale, 1)
        return all.first { Double($0) >= needed } ?? all[all.count - 1]
    }
}

/// Which bounded thumbnail cache a coordinator uses (`017`, R4).
public enum ThumbnailCacheProfile: Sendable {
    /// Bottom strip: `<= 64` entries / `<= 16 MB` (unchanged from `010`).
    case strip
    /// Gallery browser: `<= 512` entries / `<= 96 MB`.
    case browser

    public var maxEntries: Int { self == .strip ? 64 : 512 }
    public var maxTotalBytes: Int64 { self == .strip ? 16_777_216 : 96 * 1_048_576 }
}

/// Per-entry observable state inside the bottom thumbnail strip (`data-model.md` §3).
public enum ThumbnailItemState: Equatable, Sendable {
    case idle
    case loading
    case ready
    case failedPlaceholder
}

/// Fail-closed policy gating idle thumbnail prefetch strictly to local volumes (`P1`, `FR-005`).
public enum ThumbnailPrefetchPolicy {
    public static let lookaheadRadius = 6
    public static let maxConcurrentVisible = 2
    public static let maxConcurrentPrefetch = 1

    public static func shouldPrefetch(isLocalVolume: Bool?) -> Bool {
        isLocalVolume == true
    }

    public static func lookaheadIndices(around currentIndex: Int, totalCount: Int) -> [Int] {
        guard totalCount > 0, currentIndex >= 0, currentIndex < totalCount else { return [] }
        var result: [Int] = []
        for delta in 1...lookaheadRadius {
            let forward = currentIndex + delta
            if forward < totalCount {
                result.append(forward)
            }
            let backward = currentIndex - delta
            if backward >= 0 {
                result.append(backward)
            }
        }
        return result
    }
}

/// Strictly bounded LRU cache for small thumbnails (`<= 64` entries, `<= 16 MB`).
/// Kept completely separate from the full-resolution `LRUDecodedCache` (`<= 8`).
public struct ThumbnailLRUCache<Value> {
    /// Strip defaults (`010`).
    public static var hardMaxEntries: Int { ThumbnailCacheProfile.strip.maxEntries }
    public static var hardMaxTotalBytes: Int64 { ThumbnailCacheProfile.strip.maxTotalBytes } // 16 MB
    /// Absolute ceiling across profiles (`017` browser cache).
    public static var absoluteMaxEntries: Int { ThumbnailCacheProfile.browser.maxEntries }
    public static var absoluteMaxTotalBytes: Int64 { ThumbnailCacheProfile.browser.maxTotalBytes }

    private struct Entry {
        var value: Value
        var bytes: Int64
    }

    public let maxEntries: Int
    public let maxTotalBytes: Int64
    private var storage: [ThumbnailCacheKey: Entry] = [:]
    private var order: [ThumbnailCacheKey] = []
    public private(set) var totalBytes: Int64 = 0

    public var count: Int { storage.count }

    public init(maxEntries: Int = hardMaxEntries, maxTotalBytes: Int64 = hardMaxTotalBytes) {
        self.maxEntries = max(1, min(maxEntries, Self.absoluteMaxEntries))
        self.maxTotalBytes = max(1, min(maxTotalBytes, Self.absoluteMaxTotalBytes))
    }

    public init(profile: ThumbnailCacheProfile) {
        self.init(maxEntries: profile.maxEntries, maxTotalBytes: profile.maxTotalBytes)
    }

    public mutating func value(for key: ThumbnailCacheKey) -> Value? {
        guard let entry = storage[key] else { return nil }
        moveToFront(key)
        return entry.value
    }

    public mutating func insert(_ value: Value, for key: ThumbnailCacheKey, byteCount: Int64) {
        let clampedBytes = max(0, byteCount)
        guard clampedBytes <= maxTotalBytes else { return }

        if let existing = storage[key] {
            totalBytes -= existing.bytes
        }
        storage[key] = Entry(value: value, bytes: clampedBytes)
        totalBytes += clampedBytes
        moveToFront(key)
        evictIfNeeded()
    }

    public mutating func removeAll() {
        storage.removeAll(keepingCapacity: false)
        order.removeAll(keepingCapacity: false)
        totalBytes = 0
    }

    @discardableResult
    public mutating func removeValue(forKey key: ThumbnailCacheKey) -> Value? {
        guard let removed = storage.removeValue(forKey: key) else { return nil }
        order.removeAll { $0 == key }
        totalBytes = max(0, totalBytes - removed.bytes)
        return removed.value
    }

    /// Drops every size cached for `entryIDs`, scanning only what the bounded cache holds (`018` T081).
    public mutating func removeValues(forEntryIDs entryIDs: Set<String>) {
        for key in order where entryIDs.contains(key.entryID) { removeValue(forKey: key) }
    }

    private mutating func moveToFront(_ key: ThumbnailCacheKey) {
        order.removeAll { $0 == key }
        order.insert(key, at: 0)
    }

    private mutating func evictIfNeeded() {
        while order.count > maxEntries || totalBytes > maxTotalBytes {
            guard let oldest = order.popLast() else { break }
            if let removed = storage.removeValue(forKey: oldest) {
                totalBytes = max(0, totalBytes - removed.bytes)
            }
        }
    }
}
