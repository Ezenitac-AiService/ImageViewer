import CoreGraphics
import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 JustifiedRowLayout (T030, Q24, SC-002)")
struct JustifiedRowLayoutTests {
    /// Deterministic generator so failures reproduce (SplitMix64).
    struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private func checkInvariants(_ rows: [JustifiedRow], ratios: [Double], width: CGFloat, target: CGFloat, spacing: CGFloat) {
        // Every item placed exactly once, in order.
        let placed = rows.flatMap { Array($0.range) }
        #expect(placed == Array(ratios.indices))
        for (rowIndex, row) in rows.enumerated() {
            #expect(row.frames.count == row.range.count)
            for frame in row.frames {
                #expect(frame.minX >= -0.001)
                #expect(frame.maxX <= width + 0.5)
                #expect(frame.width > 0 && frame.height > 0)
            }
            let used = (row.frames.last?.maxX ?? 0) - (row.frames.first?.minX ?? 0)
            if row.isFull {
                #expect(abs(used - width) <= 0.5)
                if !row.isOversizeSingle {
                    #expect(row.height >= target * 0.7 - 0.001)
                    #expect(row.height <= target * 1.3 + 0.001)
                }
            } else {
                #expect(row.height == target)
                #expect(row.frames.first?.minX ?? 0 == 0)
                #expect(used <= width + 0.001)
            }
            if rowIndex > 0 {
                #expect(row.originY >= rows[rowIndex - 1].originY + rows[rowIndex - 1].height)
            }
        }
    }

    @Test("Random ratios at widths 640–1280 keep every invariant", arguments: [1, 2, 3, 4, 5, 6, 7, 8])
    func propertyInvariants(seed: UInt64) {
        var rng = SeededGenerator(state: seed)
        for _ in 0..<25 {
            let count = Int.random(in: 1...120, using: &rng)
            let ratios = (0..<count).map { _ in Double.random(in: 0.2...4.0, using: &rng) }
            let width = CGFloat(Int.random(in: 640...1280, using: &rng))
            let target = CGFloat(Int.random(in: 100...360, using: &rng))
            let rows = JustifiedRowLayout.rows(aspectRatios: ratios, containerWidth: width, targetHeight: target, spacing: 8)
            checkInvariants(rows, ratios: ratios, width: width, target: target, spacing: 8)
        }
    }

    @Test("The last incomplete row is flush left at the target height")
    func lastRowFlush() {
        let rows = JustifiedRowLayout.rows(aspectRatios: [1, 1, 1, 1, 1, 1, 1], containerWidth: 640, targetHeight: 180, spacing: 8)
        let last = try! #require(rows.last)
        #expect(!last.isFull)
        #expect(last.height == 180)
        #expect(last.frames.first?.minX == 0)
    }

    @Test("A panorama too wide even at 0.7× gets its own row scaled to the width")
    func oversizePanorama() {
        let rows = JustifiedRowLayout.rows(aspectRatios: [1, 1, 10, 1], containerWidth: 640, targetHeight: 180, spacing: 8)
        let panorama = try! #require(rows.first { $0.range.contains(2) })
        #expect(panorama.range == 2..<3)
        #expect(panorama.isOversizeSingle && panorama.isFull)
        #expect(abs(panorama.frames[0].width - 640) <= 0.5)
        checkInvariants(rows, ratios: [1, 1, 10, 1], width: 640, target: 180, spacing: 8)
    }

    @Test("Invalid and extreme ratios are sanitized to [0.1, 10] with 1.0 for non-finite values")
    func sanitizesRatios() {
        #expect(JustifiedRowLayout.sanitize(.nan) == 1)
        #expect(JustifiedRowLayout.sanitize(.infinity) == 1)
        #expect(JustifiedRowLayout.sanitize(-3) == 1)
        #expect(JustifiedRowLayout.sanitize(0) == 1)
        #expect(JustifiedRowLayout.sanitize(0.01) == 0.1)
        #expect(JustifiedRowLayout.sanitize(400) == 10)
        let rows = JustifiedRowLayout.rows(aspectRatios: [.nan, 0, 500, 0.001], containerWidth: 800, targetHeight: 200, spacing: 8)
        checkInvariants(rows, ratios: [1, 1, 1, 1], width: 800, target: 200, spacing: 8)
    }

    @Test("Empty input and degenerate widths produce no clipping")
    func degenerate() {
        #expect(JustifiedRowLayout.rows(aspectRatios: [], containerWidth: 800, targetHeight: 200, spacing: 8).isEmpty)
        let rows = JustifiedRowLayout.rows(aspectRatios: [1, 2], containerWidth: 0, targetHeight: 200, spacing: 8)
        #expect(rows.flatMap(\.frames).allSatisfy { $0.minX >= 0 })
    }
}
