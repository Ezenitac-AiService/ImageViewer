import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `018` SC-004, the time limit of `ViewLockFlowTests`.
@Suite("018 Hold-to-zoom, time limit (T022)", .serialized, .takesTurns)
@MainActor
struct ViewLockPerfTests {
    @Test("A hold applies its zoom in less than 100 ms")
    func holdApplies() async throws {
        let (root, _, model) = try await ViewLockFlowTests().setUp()
        defer { try? FileManager.default.removeItem(at: root) }
        model.toggleZoomLock()
        model.zoomBy(factor: 1.7)
        model.rotateCounterClockwise()
        model.panBy(delta: CGPoint(x: 13, y: -7))

        let elapsed = ContinuousClock().measure { model.beginHold(.left, anchoredPan: CGPoint(x: 5, y: 5)) }
        let limit = PerfBudget.scaled(.milliseconds(100))
        PerfBudget.report("hold applies its zoom", elapsed, limit: limit)
        #expect(elapsed < limit, "hold apply: \(elapsed)")
        #expect(model.session.transform.fitMode == .actualSize)
    }
}
