import Foundation
import Testing
@testable import ImageViewerCore

@Suite("LRUDecodedCache & GenerationCoordinator Tests")
struct CacheAndGenerationTests {
    @Test("LRU cache enforces <= 8 entry ceiling and evicts least-recently-used")
    func lruEviction() async {
        let cache = LRUDecodedCache<String>(capacity: 3)
        await cache.set("A", forKey: "1")
        await cache.set("B", forKey: "2")
        await cache.set("C", forKey: "3")
        _ = await cache.get("1") // Touch "1" -> "2" is oldest
        await cache.set("D", forKey: "4")

        #expect(await cache.get("2") == nil)
        #expect(await cache.get("1") == "A")
        #expect(await cache.get("3") == "C")
        #expect(await cache.get("4") == "D")
        #expect(await cache.count == 3)
    }

    @Test("Cache capacity is clamped strictly into 1...8")
    func capacityClamp() async {
        let capped = LRUDecodedCache<Int>(capacity: 50)
        for i in 0..<12 {
            await capped.set(i, forKey: "\(i)")
        }
        #expect(await capped.count == 8)
    }

    @Test("GenerationCoordinator rejects stale out-of-order completions")
    func generationCancellation() async {
        let coord = GenerationCoordinator()
        let g1 = await coord.advance()
        let g2 = await coord.advance()
        #expect(g2 > g1)
        #expect(!(await coord.isCurrent(g1)))
        #expect(await coord.isCurrent(g2))
    }

    @Test("ViewerSession clamps zoomScale, panOffset, and slideshowIntervalSeconds")
    func viewerSessionClamps() {
        var session = ViewerSession(accessMode: .singleFile(url: URL(fileURLWithPath: "/a.png")))
        session.setZoom(999.0)
        #expect(session.zoomScale == 32.0)
        session.setZoom(.nan)
        #expect(session.zoomScale == 1.0)
        session.setZoom(0.001)
        #expect(session.zoomScale == 0.1)

        session.setPan(CGPoint(x: 999_999, y: -999_999))
        #expect(session.panOffset.x == 100_000)
        #expect(session.panOffset.y == -100_000)

        session.setSlideshowInterval(120.0)
        #expect(session.slideshowIntervalSeconds == 60.0)
        session.setSlideshowInterval(0.05)
        #expect(session.slideshowIntervalSeconds == 0.5)
    }

    @Test("WheelNavigationDebouncer coalesces Mos-style precise scroll bursts and ignores momentum")
    func wheelDebouncerPreventsDoubleSkip() {
        var debouncer = WheelNavigationDebouncer(threshold: 10.0, cooldownSeconds: 0.15)
        #expect(debouncer.consume(deltaY: -12.0, hasPreciseDeltas: true, isMomentum: true, now: 1.0) == .none)
        #expect(debouncer.consume(deltaY: -4.0, hasPreciseDeltas: true, isMomentum: false, now: 1.01) == .none)
        #expect(debouncer.consume(deltaY: -7.0, hasPreciseDeltas: true, isMomentum: false, now: 1.02) == .next)
        // Within 150ms cooldown window -> ignored
        #expect(debouncer.consume(deltaY: -20.0, hasPreciseDeltas: true, isMomentum: false, now: 1.08) == .none)
        // After cooldown expires -> advances once
        #expect(debouncer.consume(deltaY: 15.0, hasPreciseDeltas: true, isMomentum: false, now: 1.25) == .previous)
    }
}
