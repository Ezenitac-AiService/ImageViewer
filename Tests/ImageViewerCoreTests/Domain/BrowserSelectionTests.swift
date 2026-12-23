import Testing
@testable import ImageViewerCore

@Suite("018 BrowserSelection (T040, contract C6)")
struct BrowserSelectionTests {
    let order = ["a", "b", "c", "d", "e", "f"]

    private func checkInvariants(_ s: BrowserSelection) {
        #expect(Set(s.ids).count == s.ids.count)
        if let anchor = s.anchor { #expect(s.ids.contains(anchor)) }
    }

    @Test("Toggle adds and removes, moving the anchor")
    func toggle() {
        var s = BrowserSelection()
        s.toggle("b")
        s.toggle("d")
        #expect(s.ids == ["b", "d"])
        #expect(s.anchor == "d")
        s.toggle("d")
        #expect(s.ids == ["b"])
        #expect(s.anchor == "b")
        s.toggle("b")
        #expect(s.isEmpty)
        #expect(s.anchor == nil)
        checkInvariants(s)
    }

    @Test("A range extends forward and backward from the anchor")
    func range() {
        var s = BrowserSelection()
        s.toggle("b")
        s.extend(to: "e", in: order)
        #expect(s.ordered(by: order) == ["b", "c", "d", "e"])
        #expect(s.anchor == "b")
        s.extend(to: "a", in: order)
        #expect(s.ordered(by: order).contains("a"))
        #expect(s.ordered(by: order).starts(with: ["a", "b"]))
        checkInvariants(s)
    }

    @Test("A range with no anchor behaves like a toggle")
    func rangeWithoutAnchor() {
        var s = BrowserSelection()
        s.extend(to: "c", in: order)
        #expect(s.ids == ["c"])
        #expect(s.anchor == "c")
    }

    @Test("Select all, clear, and retain after filtering")
    func allClearRetain() {
        var s = BrowserSelection()
        s.toggle("c")
        s.selectAll(order)
        #expect(s.ids == order)
        #expect(s.anchor == "c")
        s.retain(only: ["a", "b"])
        #expect(s.ids == ["a", "b"])
        #expect(s.anchor == nil)
        checkInvariants(s)
        s.clear()
        #expect(s.isEmpty)
        #expect(s.anchor == nil)
    }
}
