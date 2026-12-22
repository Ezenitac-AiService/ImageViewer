import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 NavigationHistory (T018, Q10)")
struct NavigationHistoryTests {
    private func entry(_ n: Int, anchor: String? = nil) -> HistoryEntry {
        HistoryEntry(location: .folder(URL(fileURLWithPath: "/root/f\(n)")), scrollAnchorID: anchor, selectedItemID: anchor)
    }

    @Test("Capacity is 50 combined entries; the oldest is evicted first")
    func capacity() {
        var h = NavigationHistory()
        for i in 0..<60 { h.push(entry(i)) }
        #expect(h.entries.count == NavigationHistory.capacity)
        #expect(h.entries.first == entry(10))
        #expect(h.current == entry(59))
    }

    @Test("Back then push truncates the Forward tail")
    func pushTruncatesForward() {
        var h = NavigationHistory()
        for i in 0..<4 { h.push(entry(i)) }
        #expect(h.back(isValid: { _ in true }) == entry(2))
        #expect(h.back(isValid: { _ in true }) == entry(1))
        #expect(h.canGoForward)
        h.push(entry(9))
        #expect(!h.canGoForward)
        #expect(h.entries == [entry(0), entry(1), entry(9)])
    }

    @Test("Back/Forward skip entries that are no longer valid (outside root / unresolvable)")
    func skipsInvalid() {
        var h = NavigationHistory()
        for i in 0..<4 { h.push(entry(i)) }
        let valid: (HistoryEntry) -> Bool = { $0 != entry(2) && $0 != entry(1) }
        #expect(h.back(isValid: valid) == entry(0))
        #expect(h.forward(isValid: valid) == entry(3))
        #expect(h.forward(isValid: valid) == nil)
    }

    @Test("Scroll anchor and selection round-trip through updateCurrent")
    func anchorRoundTrip() {
        var h = NavigationHistory()
        h.push(entry(0))
        h.push(entry(1))
        h.updateCurrent(scrollAnchorID: "row-7", selectedItemID: "img7.png")
        _ = h.back(isValid: { _ in true })
        let forward = h.forward(isValid: { _ in true })
        #expect(forward?.scrollAnchorID == "row-7")
        #expect(forward?.selectedItemID == "img7.png")
        #expect(!NavigationHistory().canGoBack)
    }
}
