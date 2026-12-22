import CoreGraphics
import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 ToolbarCollapsePlanner (T043, Q23)")
struct ToolbarCollapsePlannerTests {
    private let measured = ToolbarMeasurements(
        alwaysVisible: 200, summaryFull: 220, summaryShort: 90,
        breadcrumbsFull: 300, breadcrumbsMinimum: 120, rightControls: 160
    )

    @Test("Levels follow the Q23 order as the width shrinks")
    func order() {
        // full = 200 + 220 + 300 + 160 = 880
        #expect(ToolbarCollapsePlanner.level(forWidth: 1280, measured: measured) == .full)
        #expect(ToolbarCollapsePlanner.level(forWidth: 880, measured: measured) == .full)
        #expect(ToolbarCollapsePlanner.level(forWidth: 800, measured: measured) == .shortSummary)   // 750
        #expect(ToolbarCollapsePlanner.level(forWidth: 700, measured: measured) == .noSummary)      // 660
        #expect(ToolbarCollapsePlanner.level(forWidth: 500, measured: measured) == .truncatedBreadcrumbs) // 480
        #expect(ToolbarCollapsePlanner.level(forWidth: 400, measured: measured) == .overflowRightControls)
        #expect(ToolbarCollapsePlanner.level(forWidth: 0, measured: measured) == .overflowRightControls)
        let widths: [CGFloat] = stride(from: 1300, through: 0, by: -10).map { CGFloat($0) }
        let levels = widths.map { ToolbarCollapsePlanner.level(forWidth: $0, measured: measured) }
        #expect(levels == levels.sorted())
    }

    @Test("Back/Forward, Browser/Single and More are visible at every level")
    func alwaysVisible() {
        for level in ToolbarCollapseLevel.allCases {
            let controls = ToolbarCollapsePlanner.visibleControls(at: level)
            #expect(controls.isSuperset(of: [.backForward, .browserToggle, .more]))
        }
        #expect(ToolbarCollapsePlanner.visibleControls(at: .full).contains(.fullSummary))
        #expect(ToolbarCollapsePlanner.visibleControls(at: .shortSummary).contains(.shortSummary))
        #expect(!ToolbarCollapsePlanner.visibleControls(at: .noSummary).contains(.shortSummary))
        #expect(ToolbarCollapsePlanner.visibleControls(at: .noSummary).contains(.rightControls))
        #expect(!ToolbarCollapsePlanner.visibleControls(at: .overflowRightControls).contains(.rightControls))
    }
}
