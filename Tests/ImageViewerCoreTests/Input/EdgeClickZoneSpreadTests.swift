import CoreGraphics
import ImageViewerCore
import Testing

@Suite("EdgeClickZone — LTR & RTL Spread Navigation")
struct EdgeClickZoneSpreadTests {
    private let rect = CGRect(x: 0, y: 0, width: 1000, height: 600)

    @Test("LTR maps left edge to previous and right edge to next")
    func ltrEdges() {
        let left = EdgeClickZone.action(for: CGPoint(x: 50, y: 300), in: rect, isAtFit: true, isEnabled: true, viewMode: .single, readingDirection: .leftToRight)
        let right = EdgeClickZone.action(for: CGPoint(x: 950, y: 300), in: rect, isAtFit: true, isEnabled: true, viewMode: .single, readingDirection: .leftToRight)
        let center = EdgeClickZone.action(for: CGPoint(x: 500, y: 300), in: rect, isAtFit: true, isEnabled: true, viewMode: .single, readingDirection: .leftToRight)
        #expect(left == .previous)
        #expect(right == .next)
        #expect(center == nil)
    }

    @Test("RTL reverses outer edge clicks: left = next, right = previous")
    func rtlEdges() {
        let left = EdgeClickZone.action(for: CGPoint(x: 50, y: 300), in: rect, isAtFit: true, isEnabled: true, viewMode: .single, readingDirection: .rightToLeft)
        let right = EdgeClickZone.action(for: CGPoint(x: 950, y: 300), in: rect, isAtFit: true, isEnabled: true, viewMode: .single, readingDirection: .rightToLeft)
        #expect(left == .next)
        #expect(right == .previous)
    }

    @Test("Default parameter preserves backward-compatible LTR behavior")
    func defaultBackwardCompat() {
        let left = EdgeClickZone.action(for: CGPoint(x: 50, y: 300), in: rect, isAtFit: true, isEnabled: true, viewMode: .single)
        let right = EdgeClickZone.action(for: CGPoint(x: 950, y: 300), in: rect, isAtFit: true, isEnabled: true, viewMode: .single)
        #expect(left == .previous)
        #expect(right == .next)
    }
}
