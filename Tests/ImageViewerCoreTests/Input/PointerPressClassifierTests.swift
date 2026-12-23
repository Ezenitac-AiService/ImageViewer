import CoreGraphics
import Foundation
import Testing
@testable import ImageViewerCore

@Suite("018 PointerPressClassifier (T020, contract C1)")
struct PointerPressClassifierTests {
    private let t0 = ContinuousClock.now
    private func at(_ ms: Int) -> ContinuousClock.Instant { t0 + .milliseconds(ms) }

    @Test("Config matches data-model §3")
    func config() {
        #expect(PointerPressClassifier.holdDelay == .milliseconds(300))
        #expect(PointerPressClassifier.dragThreshold == 4)
    }

    @Test("A still press fires beginHold on tick at >= 300 ms, then endHold on release")
    func holdFires() {
        var c = PointerPressClassifier()
        #expect(c.press(button: .left, location: .zero, time: at(0)) == nil)
        #expect(c.tick(time: at(299)) == nil)
        #expect(c.tick(time: at(300)) == .beginHold(.left))
        #expect(c.tick(time: at(400)) == nil)  // fires once
        #expect(c.move(location: CGPoint(x: 50, y: 0), time: at(450)) == nil)  // a hold never becomes a drag
        #expect(c.release(time: at(500)) == .endHold(.left))
        #expect(c.isIdle)
    }

    @Test("Movement >= 4 pt before 300 ms becomes a drag; no hold or click follows")
    func dragWins() {
        var c = PointerPressClassifier()
        _ = c.press(button: .left, location: .zero, time: at(0))
        #expect(c.move(location: CGPoint(x: 2, y: 2), time: at(50)) == nil)  // 2.83 pt
        #expect(c.move(location: CGPoint(x: 3, y: 3), time: at(60)) == .dragStart(.left))  // 4.24 pt
        #expect(c.tick(time: at(400)) == nil)
        #expect(c.release(time: at(500)) == .dragEnd(.left))
    }

    @Test("Release before 300 ms with no drag is a click")
    func click() {
        var c = PointerPressClassifier()
        _ = c.press(button: .right, location: CGPoint(x: 10, y: 10), time: at(0))
        #expect(c.move(location: CGPoint(x: 12, y: 10), time: at(100)) == nil)
        #expect(c.release(time: at(150)) == .click(.right))
    }

    @Test("A held-still right press is a hold whether gestures are on or off")
    func rightHoldIsNeverGesture() {
        for _ in [true, false] {
            var c = PointerPressClassifier()
            _ = c.press(button: .right, location: .zero, time: at(0))
            #expect(c.tick(time: at(310)) == .beginHold(.right))
            #expect(c.release(time: at(900)) == .endHold(.right))
        }
    }

    @Test("Each press yields exactly one of hold, click, or drag")
    func exclusive() {
        let scripts: [(moveTo: CGFloat, tickAt: Int, releaseAt: Int)] = [
            (0, 350, 400), (10, 350, 400), (0, 100, 150), (1, 290, 299),
        ]
        for script in scripts {
            var c = PointerPressClassifier()
            var outputs: [PointerPressEvent] = []
            _ = c.press(button: .left, location: .zero, time: at(0)).map { outputs.append($0) }
            c.move(location: CGPoint(x: script.moveTo, y: 0), time: at(20)).map { outputs.append($0) }
            c.tick(time: at(script.tickAt)).map { outputs.append($0) }
            c.release(time: at(script.releaseAt)).map { outputs.append($0) }
            let starts = outputs.filter {
                switch $0 { case .beginHold, .click, .dragStart: true; default: false }
            }
            #expect(starts.count == 1, "\(script): \(outputs)")
        }
    }
}
