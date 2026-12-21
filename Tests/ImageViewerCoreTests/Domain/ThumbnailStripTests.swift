import Foundation
import Testing
@testable import ImageViewerCore

@Suite("010 Thumbnail Strip Domain & Cache Tests")
struct ThumbnailStripTests {
    @Test("ThumbnailStripMode defaults to alwaysShow and cycles predictably")
    func modeCycle() {
        #expect(ThumbnailStripMode.alwaysShow.nextMode() == .autoHide)
        #expect(ThumbnailStripMode.autoHide.nextMode() == .hidden)
        #expect(ThumbnailStripMode.hidden.nextMode() == .alwaysShow)
    }

    @Test("ThumbnailCacheKey sanitizes basename and clamps maxPixelSize into 32...256")
    func cacheKeySanitization() {
        let key = ThumbnailCacheKey(entryID: "/Users/alice/secret\r\n.png", maxPixelSize: 9999)
        #expect(!key.entryID.contains("/Users/alice"))
        #expect(!key.entryID.contains("\r"))
        #expect(!key.entryID.contains("\n"))
        #expect(key.maxPixelSize == 256)

        let small = ThumbnailCacheKey(entryID: "a.png", maxPixelSize: 4)
        #expect(small.maxPixelSize == 32)
    }

    @Test("ThumbnailLRUCache enforces <= 64 entry and <= 16 MB byte caps with LRU eviction")
    func lruCacheBounds() {
        var cache = ThumbnailLRUCache<Data>(maxEntries: 64, maxTotalBytes: 16_777_216)
        for i in 0..<80 {
            let key = ThumbnailCacheKey(entryID: "img-\(i).png", maxPixelSize: 160)
            cache.insert(Data(count: 1024), for: key, byteCount: 1024)
        }
        #expect(cache.count <= 64)
        let firstKey = ThumbnailCacheKey(entryID: "img-0.png", maxPixelSize: 160)
        #expect(cache.value(for: firstKey) == nil)
        let lastKey = ThumbnailCacheKey(entryID: "img-79.png", maxPixelSize: 160)
        #expect(cache.value(for: lastKey) != nil)

        // Byte cap eviction.
        var byteBounded = ThumbnailLRUCache<Data>(maxEntries: 64, maxTotalBytes: 2048)
        let k1 = ThumbnailCacheKey(entryID: "1.png", maxPixelSize: 160)
        let k2 = ThumbnailCacheKey(entryID: "2.png", maxPixelSize: 160)
        let k3 = ThumbnailCacheKey(entryID: "3.png", maxPixelSize: 160)
        byteBounded.insert(Data(count: 1024), for: k1, byteCount: 1024)
        byteBounded.insert(Data(count: 1024), for: k2, byteCount: 1024)
        byteBounded.insert(Data(count: 1024), for: k3, byteCount: 1024)
        #expect(byteBounded.totalBytes <= 2048)
        #expect(byteBounded.value(for: k1) == nil)
        #expect(byteBounded.value(for: k3) != nil)

        let removed = byteBounded.removeValue(forKey: k3)
        #expect(removed != nil)
        #expect(byteBounded.value(for: k3) == nil)
        #expect(byteBounded.count == 1)
        #expect(byteBounded.totalBytes == 1024)
    }

    @Test("AppSettings loads legacy JSON without thumbnailStripMode and unknown strings as alwaysShow")
    func settingsBackwardCompatibility() throws {
        let legacyJSON = """
        {"schemaVersion":1,"locale":"ko","maxPixelMegapixels":150,"slideshowIntervalSeconds":3.0}
        """.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        #expect(decodedLegacy.thumbnailStripMode == .alwaysShow)

        let unknownJSON = """
        {"schemaVersion":1,"locale":"en","maxPixelMegapixels":150,"slideshowIntervalSeconds":3.0,"thumbnailStripMode":"bogusValue"}
        """.data(using: .utf8)!
        let decodedUnknown = try JSONDecoder().decode(AppSettings.self, from: unknownJSON)
        #expect(decodedUnknown.thumbnailStripMode == .alwaysShow)
    }

    @Test("Volume local-only prefetch helper fails closed on nil or false")
    func prefetchLocalOnlyGate() {
        #expect(ThumbnailPrefetchPolicy.shouldPrefetch(isLocalVolume: true))
        #expect(!ThumbnailPrefetchPolicy.shouldPrefetch(isLocalVolume: false))
        #expect(!ThumbnailPrefetchPolicy.shouldPrefetch(isLocalVolume: nil))
    }
}
