import Foundation
import Testing
@testable import ImageViewerCore

@Suite("Viewer Performance & Responsiveness Floor Tests")
struct ViewerPerformanceTests {
    @Test("LRU cache handles 10,000 operations under 1 second responsiveness floor")
    func lruCacheResponsivenessFloor() async {
        let cache = LRUDecodedCache<Int>(capacity: 8)
        let clock = ContinuousClock()
        let elapsed = await clock.measure {
            for i in 0..<10_000 {
                await cache.set(i, forKey: "img-\(i)")
                _ = await cache.get("img-\(i)")
            }
        }
        PerfBudget.report("10,000 cache operations", elapsed, limit: .seconds(1))
        #expect(elapsed < .seconds(1))
    }

    @Test("MagicByteSniffer validates 10,000 PNG headers rapidly")
    func magicByteSniffingThroughput() {
        let pngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for _ in 0..<10_000 {
                _ = try? MagicByteSniffer.detect(leadingBytes: pngHeader)
            }
        }
        PerfBudget.report("10,000 PNG headers", elapsed, limit: .seconds(1))
        #expect(elapsed < .seconds(1))
    }
}
