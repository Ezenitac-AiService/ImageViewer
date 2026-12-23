import CoreGraphics
import Testing
@testable import ImageViewerCore

@Suite("018 EdgeClickZone (T031, contract C5)")
struct EdgeClickZoneTests {
    private let rect = CGRect(x: 100, y: 50, width: 400, height: 300)  // edge = 60 pt

    private func action(_ x: CGFloat, fit: Bool = true, on: Bool = true, view: GalleryViewMode = .single) -> EdgeClickAction? {
        EdgeClickZone.action(for: CGPoint(x: x, y: 200), in: rect, isAtFit: fit, isEnabled: on, viewMode: view)
    }

    @Test("Outer 15% maps to previous/next; the middle does nothing")
    func zones() {
        #expect(action(110) == .previous)
        #expect(action(490) == .next)
        #expect(action(300) == nil)
    }

    @Test("Points exactly on the boundaries are inside their zone or the image")
    func boundaries() {
        #expect(action(160) == .previous)  // minX + 15%
        #expect(action(440) == .next)      // maxX - 15%
        #expect(action(100) == .previous)  // image edge
        #expect(action(500) == .next)
        #expect(action(99) == nil)         // outside the image
    }

    @Test("Only at fit, only when enabled, only in single view")
    func gating() {
        #expect(action(110, fit: false) == nil)
        #expect(action(110, on: false) == nil)
        #expect(action(110, view: .browser) == nil)
    }
}
