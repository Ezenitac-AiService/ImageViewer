import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 BoundaryAdvanceArbiter (T019, Q17)")
struct BoundaryAdvanceArbiterTests {
    private let target = ContainerLocation.folder(URL(fileURLWithPath: "/root/next"))
    private let other = ContainerLocation.folder(URL(fileURLWithPath: "/root/other"))

    @Test("confirmThenAdvance: first press arms, second press within 2 s advances")
    func twoPressAdvance() {
        let clock = SteppingClock()
        var a = BoundaryAdvanceArbiter(clock: clock)
        #expect(a.handlePress(.next, isAtBoundary: true, target: target, behavior: .confirmThenAdvance) == .armed(target, .next))
        #expect(a.isArmed)
        clock.advance(by: .milliseconds(1_900))
        #expect(a.handlePress(.next, isAtBoundary: true, target: target, behavior: .confirmThenAdvance) == .advance(target, .next))
        #expect(!a.isArmed)
    }

    @Test("A press after the 2 s window re-arms instead of advancing")
    func timeoutRearms() {
        let clock = SteppingClock()
        var a = BoundaryAdvanceArbiter(clock: clock)
        _ = a.handlePress(.next, isAtBoundary: true, target: target, behavior: .confirmThenAdvance)
        clock.advance(by: .milliseconds(2_100))
        #expect(a.handlePress(.next, isAtBoundary: true, target: target, behavior: .confirmThenAdvance) == .armed(target, .next))
    }

    @Test("Only a press in the same direction within 2 s would confirm the hint (`019` T170)")
    func waitsForConfirmation() {
        let clock = SteppingClock()
        var a = BoundaryAdvanceArbiter(clock: clock)
        #expect(!a.isWaitingForConfirmation(.next))
        _ = a.handlePress(.next, isAtBoundary: true, target: target, behavior: .confirmThenAdvance)
        #expect(a.isWaitingForConfirmation(.next) && !a.isWaitingForConfirmation(.previous))
        clock.advance(by: .milliseconds(2_100))
        #expect(!a.isWaitingForConfirmation(.next) && a.isArmed)
    }

    @Test("Opposite direction, other input, modal or text focus disarm the pending press")
    func disarming() {
        let clock = SteppingClock()
        var a = BoundaryAdvanceArbiter(clock: clock)
        _ = a.handlePress(.next, isAtBoundary: true, target: target, behavior: .confirmThenAdvance)
        #expect(a.handlePress(.previous, isAtBoundary: true, target: other, behavior: .confirmThenAdvance) == .armed(other, .previous))
        a.disarm()
        #expect(!a.isArmed)
        #expect(a.handlePress(.previous, isAtBoundary: true, target: other, behavior: .confirmThenAdvance) == .armed(other, .previous))
        #expect(a.handlePress(.previous, isAtBoundary: false, target: other, behavior: .confirmThenAdvance) == .notAtBoundary)
        #expect(!a.isArmed)
    }

    @Test("Backward advance reports .previous so the caller opens the target's last image")
    func backwardAdvance() {
        let clock = SteppingClock()
        var a = BoundaryAdvanceArbiter(clock: clock)
        _ = a.handlePress(.previous, isAtBoundary: true, target: target, behavior: .confirmThenAdvance)
        #expect(a.handlePress(.previous, isAtBoundary: true, target: target, behavior: .confirmThenAdvance) == .advance(target, .previous))
        #expect(BoundaryAdvanceArbiter.landingPosition(for: .previous) == .last)
        #expect(BoundaryAdvanceArbiter.landingPosition(for: .next) == .first)
    }

    @Test("No qualifying target yields .noMoreItems in every non-wrap mode")
    func noTarget() {
        for behavior in [ContainerBoundaryBehavior.confirmThenAdvance, .stop, .autoAdvance] {
            var a = BoundaryAdvanceArbiter(clock: SteppingClock())
            #expect(a.handlePress(.next, isAtBoundary: true, target: nil, behavior: behavior) == .noMoreItems(.next))
        }
    }

    @Test("stop, autoAdvance and wrapWithinContainer modes")
    func otherModes() {
        var a = BoundaryAdvanceArbiter(clock: SteppingClock())
        #expect(a.handlePress(.next, isAtBoundary: true, target: target, behavior: .stop) == .noMoreItems(.next))
        #expect(a.handlePress(.next, isAtBoundary: true, target: target, behavior: .autoAdvance) == .advance(target, .next))
        #expect(a.handlePress(.next, isAtBoundary: true, target: target, behavior: .wrapWithinContainer) == .wrap)
        #expect(a.handlePress(.next, isAtBoundary: true, target: nil, behavior: .wrapWithinContainer) == .wrap)
    }

    @Test("With an active filter the boundary is the end of the filtered set; the target ignores the filter (Q17, Q20)")
    func filteredBoundary() {
        let all = ["a.png", "b.png", "c.png", "d.png"]
        let filtered = ["a.png", "c.png"]
        // `c.png` is the last filtered item although `d.png` exists in the unfiltered container.
        #expect(BoundaryAdvanceArbiter.isAtBoundary(currentID: "c.png", navigationSet: filtered, direction: .next))
        #expect(!BoundaryAdvanceArbiter.isAtBoundary(currentID: "c.png", navigationSet: all, direction: .next))
        #expect(BoundaryAdvanceArbiter.isAtBoundary(currentID: "a.png", navigationSet: filtered, direction: .previous))
        #expect(!BoundaryAdvanceArbiter.isAtBoundary(currentID: "a.png", navigationSet: filtered, direction: .next))
        // An empty navigation set is always at a boundary.
        #expect(BoundaryAdvanceArbiter.isAtBoundary(currentID: nil, navigationSet: [], direction: .next))
    }
}
