import CoreGraphics
import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 BrowserLayoutFrames (T033 pure part, SC-002, Q24)")
struct BrowserLayoutFramesTests {
    @Test("No card frame exceeds the content width in any layout at 640 and 1280 pt",
          arguments: [BrowserLayoutStyle.grid, .waterfall, .justified], [CGFloat(640), 1280])
    func noClipping(style: BrowserLayoutStyle, width: CGFloat) {
        let ratios: [Double] = (0..<200).map { [0.5, 1.0, 1.5, 0.75, 2.4, 10, .nan][$0 % 7] }
        for size in [CGFloat(100), 180, 360] {
            let frames = BrowserLayoutFrames.frames(style: style, aspectRatios: ratios, containerWidth: width, cardSize: size, spacing: 10)
            #expect(frames.count == ratios.count)
            #expect(frames.allSatisfy { $0.minX >= 0 && $0.maxX <= width + 0.5 && $0.minY >= 0 })
        }
    }

    @Test("Card size is interpreted per layout: grid cell, waterfall column, justified row height")
    func sizeInterpretation() {
        let grid = BrowserLayoutFrames.frames(style: .grid, aspectRatios: [1, 1, 1, 1], containerWidth: 650, cardSize: 200, spacing: 10)
        #expect(BrowserLayoutFrames.columnCount(containerWidth: 650, cardSize: 200, spacing: 10) == 3)
        #expect(abs(grid[0].width - 210) < 0.01)
        let justified = BrowserLayoutFrames.frames(style: .justified, aspectRatios: [1], containerWidth: 650, cardSize: 200, spacing: 10)
        #expect(justified[0].height == 200)
        let waterfall = BrowserLayoutFrames.frames(style: .waterfall, aspectRatios: [1, 2, 0.5, 1], containerWidth: 650, cardSize: 200, spacing: 10)
        let columns = BrowserLayoutFrames.waterfallColumns(frames: waterfall, columnCount: 3, spacing: 10)
        #expect(columns.flatMap { $0 }.sorted() == [0, 1, 2, 3])
        #expect(columns[0].first == 0)
    }
}
