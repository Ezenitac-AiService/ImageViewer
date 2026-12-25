import ImageViewerCore
import Testing

@Suite("WheelInputRouter — Vertical Consistent & Horizontal Direction-Aware")
struct WheelInputSpreadTests {
    @Test("Horizontal wheel follows LTR and RTL reading directions")
    func horizontalDirection() {
        var ltrRouter = WheelInputRouter(mode: .navigate, sensitivity: 3)
        #expect(ltrRouter.routeHorizontal(deltaX: -20, readingDirection: .leftToRight, hasPreciseDeltas: false, isPhased: false, isMomentum: false, now: 1.0) == .previous)
        #expect(ltrRouter.routeHorizontal(deltaX: 20, readingDirection: .leftToRight, hasPreciseDeltas: false, isPhased: false, isMomentum: false, now: 2.0) == .next)

        var rtlRouter = WheelInputRouter(mode: .navigate, sensitivity: 3)
        #expect(rtlRouter.routeHorizontal(deltaX: -20, readingDirection: .rightToLeft, hasPreciseDeltas: false, isPhased: false, isMomentum: false, now: 1.0) == .next)
        #expect(rtlRouter.routeHorizontal(deltaX: 20, readingDirection: .rightToLeft, hasPreciseDeltas: false, isPhased: false, isMomentum: false, now: 2.0) == .previous)
    }

    @Test("Trackpad phased horizontal gestures pass through and non-finite deltas are ignored")
    func safetyAndPassthrough() {
        var router = WheelInputRouter(mode: .navigate, sensitivity: 3)
        #expect(router.routeHorizontal(deltaX: -20, readingDirection: .rightToLeft, hasPreciseDeltas: true, isPhased: true, isMomentum: false, now: 1.0) == .none)
        #expect(router.routeHorizontal(deltaX: .nan, readingDirection: .rightToLeft, hasPreciseDeltas: false, isPhased: false, isMomentum: false, now: 2.0) == .none)
    }
}
