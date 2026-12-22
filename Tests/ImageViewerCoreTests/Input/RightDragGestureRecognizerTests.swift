import CoreGraphics
import Testing
@testable import ImageViewerCore

@Suite("018 RightDragGestureRecognizer (T029, contract C2)")
struct RightDragGestureRecognizerTests {
    private func run(_ to: CGPoint) -> RightDragGestureState {
        var r = RightDragGestureRecognizer(isEnabled: true, viewMode: .single)
        r.begin(at: .zero)
        return r.end(at: to)
    }

    @Test("Each direction maps to its command past 40 pt on a dominant axis")
    func mapping() {
        #expect(run(CGPoint(x: -40, y: 0)) == .committed(.containerJumpPrevious))
        #expect(run(CGPoint(x: 60, y: 10)) == .committed(.containerJumpNext))
        #expect(run(CGPoint(x: 5, y: 45)) == .committed(.goUp))  // y up
        #expect(run(CGPoint(x: 0, y: -80)) == .committed(.historyBack))
    }

    @Test("Below 40 pt or off the dominant axis (ratio < 2) cancels")
    func thresholds() {
        #expect(run(CGPoint(x: 39, y: 0)) == .cancelled)
        #expect(run(CGPoint(x: 60, y: 31)) == .cancelled)  // 60 < 2 × 31
        #expect(run(CGPoint(x: 60, y: 30)) == .committed(.containerJumpNext))  // exactly 2×
    }

    @Test("Pending shows the live direction; dragging back under the threshold clears it")
    func pending() {
        var r = RightDragGestureRecognizer(isEnabled: true, viewMode: .single)
        r.begin(at: CGPoint(x: 100, y: 100))
        #expect(r.update(to: CGPoint(x: 120, y: 100)) == .pending(nil))
        #expect(r.update(to: CGPoint(x: 150, y: 100)) == .pending(.right))
        #expect(r.update(to: CGPoint(x: 110, y: 100)) == .pending(nil))
        #expect(r.end(at: CGPoint(x: 110, y: 100)) == .cancelled)
        #expect(!r.isEngaged)
    }

    @Test("Disabled or browser mode never engages")
    func neverEngages() {
        var off = RightDragGestureRecognizer(isEnabled: false, viewMode: .single)
        #expect(off.begin(at: .zero) == false)
        #expect(off.end(at: CGPoint(x: 100, y: 0)) == .cancelled)
        var browser = RightDragGestureRecognizer(isEnabled: true, viewMode: .browser)
        #expect(browser.begin(at: .zero) == false)
        #expect(!browser.isEngaged)
    }
}
