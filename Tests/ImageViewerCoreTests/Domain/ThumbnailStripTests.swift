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

    @Test("ThumbnailCacheKey prints a sanitized basename and clamps maxPixelSize into 32...768")
    func cacheKeySanitization() {
        let key = ThumbnailCacheKey(entryID: "/Users/alice/secret\r\n.png", maxPixelSize: 9999)
        for text in ["\(key)", String(reflecting: key), "\([key])"] {
            #expect(text.contains("secret.png"))
            #expect(!text.contains("alice"))
            #expect(!text.contains("\r"))
            #expect(!text.contains("\n"))
        }
        #expect(key.maxPixelSize == 768)

        let small = ThumbnailCacheKey(entryID: "a.png", maxPixelSize: 4)
        #expect(small.maxPixelSize == 32)
    }

    @Test("Equal file names in different subfolders have separate keys and cache entries", arguments: [
        ("C/1.png", "D/1.png"), ("A/C/1.png", "A/D/1.png"), ("1.png", "C/1.png"), ("a\n.png", "a.png"),
    ])
    func cacheKeyIsUniquePerEntry(first: String, second: String) {
        let (firstKey, secondKey) = (ThumbnailCacheKey(entryID: first), ThumbnailCacheKey(entryID: second))
        #expect(firstKey != secondKey)

        var cache = ThumbnailLRUCache<Int>()
        cache.insert(1, for: firstKey, byteCount: 1)
        #expect(cache.value(for: secondKey) == nil)
        cache.insert(2, for: secondKey, byteCount: 1)
        cache.removeValues(forEntryIDs: [first])
        #expect(cache.value(for: firstKey) == nil)
        #expect(cache.value(for: secondKey) == 2)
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

@Suite("017 Thumbnail size buckets and browser cache (T032, R4)")
struct ThumbnailBucketTests {
    @Test("Smallest bucket >= card size × scale, capped at 768", arguments: [
        (100.0, 1.0, 160), (100.0, 2.0, 320), (160.0, 2.0, 320), (180.0, 2.0, 512),
        (256.0, 2.0, 512), (300.0, 2.0, 768), (360.0, 2.0, 768), (360.0, 3.0, 768),
    ])
    func buckets(cardSize: Double, scale: Double, expected: Int) {
        #expect(ThumbnailSizeBucket.pixelSize(forCardSize: cardSize, scale: scale) == expected)
        #expect(ThumbnailSizeBucket.all.contains(expected))
    }

    @Test("Bucketed keys accept 768 px; the strip key default stays 160")
    func keyAcceptsBrowserBuckets() {
        #expect(ThumbnailCacheKey(entryID: "a.png", maxPixelSize: 768).maxPixelSize == 768)
        #expect(ThumbnailCacheKey(entryID: "a.png").maxPixelSize == 160)
    }

    @Test("Browser cache is capped at 512 entries / 96 MB; the strip cache keeps 64 / 16 MB")
    func cacheProfiles() {
        let browser = ThumbnailLRUCache<Int>(profile: .browser)
        #expect(browser.maxEntries == 512)
        #expect(browser.maxTotalBytes == 96 * 1_048_576)
        let strip = ThumbnailLRUCache<Int>(profile: .strip)
        #expect(strip.maxEntries == 64)
        #expect(strip.maxTotalBytes == 16_777_216)
        #expect(ThumbnailLRUCache<Int>().maxEntries == 64)

        var bounded = ThumbnailLRUCache<Int>(profile: .browser)
        for i in 0..<600 {
            bounded.insert(i, for: ThumbnailCacheKey(entryID: "\(i).png", maxPixelSize: 320), byteCount: 1)
        }
        #expect(bounded.count == 512)
    }
}
