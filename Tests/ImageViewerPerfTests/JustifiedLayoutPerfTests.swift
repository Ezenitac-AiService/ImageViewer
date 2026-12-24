import CoreGraphics
import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 Justified layout performance (T062, R3)")
struct JustifiedLayoutPerfTests {
    @Test("Justified layout of 10,000 items is O(n) and reported")
    func layoutTenThousand() {
        let ratios = (0..<10_000).map { Double(($0 * 37) % 300 + 30) / 100 }
        let clock = ContinuousClock()
        var rows: [JustifiedRow] = []
        let elapsed = clock.measure {
            for width in stride(from: CGFloat(640), through: 1280, by: 160) {
                rows = JustifiedRowLayout.rows(aspectRatios: ratios, containerWidth: width, targetHeight: 180, spacing: 10)
            }
        }
        let limit = PerfBudget.scaled(.seconds(1))
        PerfBudget.report("justified layout of 10,000 items, 5 widths", elapsed, limit: limit)
        #expect(rows.flatMap(\.frames).count == ratios.count)
        #expect(elapsed < limit)
    }
}
