import CoreGraphics
import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 BrowserRowNavigator (T031, FR-012, Q19)")
struct BrowserRowNavigationTests {
    /// 3-column grid, 7 items: rows [0 1 2] [3 4 5] [6].
    private let grid: [CGRect] = (0..<7).map { i in
        CGRect(x: CGFloat(i % 3) * 110, y: CGFloat(i / 3) * 110, width: 100, height: 100)
    }

    @Test("Grid: ↓/↑ keep the column; the short last row picks the nearest center; edges clamp")
    func gridNavigation() {
        #expect(BrowserRowNavigator.target(from: 1, frames: grid, direction: .down, layout: .grid) == 4)
        #expect(BrowserRowNavigator.target(from: 4, frames: grid, direction: .up, layout: .grid) == 1)
        #expect(BrowserRowNavigator.target(from: 5, frames: grid, direction: .down, layout: .grid) == 6)
        #expect(BrowserRowNavigator.target(from: 6, frames: grid, direction: .down, layout: .grid) == 6)
        #expect(BrowserRowNavigator.target(from: 2, frames: grid, direction: .up, layout: .grid) == 2)
    }

    @Test("Justified: ↓ selects the nearest horizontal center in the next row")
    func justifiedNavigation() {
        let rows = JustifiedRowLayout.rows(aspectRatios: [1.5, 0.7, 1.0, 2.0, 0.8, 1.2, 1.0], containerWidth: 640, targetHeight: 180, spacing: 8)
        let frames = rows.flatMap(\.frames)
        let first = try! #require(rows.first)
        let second = try! #require(rows.dropFirst().first)
        let from = first.range.lowerBound
        let target = BrowserRowNavigator.target(from: from, frames: frames, direction: .down, layout: .justified)
        #expect(second.range.contains(target))
        let center = frames[from].midX
        let best = second.range.min { abs(frames[$0].midX - center) < abs(frames[$1].midX - center) }
        #expect(target == best)
    }

    @Test("Waterfall: ↓/↑ move within the same column")
    func waterfallNavigation() {
        // Column A: 0 (0–150), 2 (158–258); column B: 1 (0–80), 3 (88–300).
        let frames = [
            CGRect(x: 0, y: 0, width: 100, height: 150),
            CGRect(x: 108, y: 0, width: 100, height: 80),
            CGRect(x: 0, y: 158, width: 100, height: 100),
            CGRect(x: 108, y: 88, width: 100, height: 212),
        ]
        #expect(BrowserRowNavigator.target(from: 0, frames: frames, direction: .down, layout: .waterfall) == 2)
        #expect(BrowserRowNavigator.target(from: 1, frames: frames, direction: .down, layout: .waterfall) == 3)
        #expect(BrowserRowNavigator.target(from: 3, frames: frames, direction: .up, layout: .waterfall) == 1)
        #expect(BrowserRowNavigator.target(from: 2, frames: frames, direction: .down, layout: .waterfall) == 2)
    }

    @Test("Out-of-range indexes and empty frames are returned unchanged")
    func guards() {
        #expect(BrowserRowNavigator.target(from: 0, frames: [], direction: .down, layout: .grid) == 0)
        #expect(BrowserRowNavigator.target(from: 9, frames: grid, direction: .down, layout: .grid) == 9)
    }
}
