import Testing
@testable import ImageViewerCore

@Suite("018 WheelInputRouter (T030, contract C5)")
struct WheelInputRouterTests {
    /// (deltaY, precise, momentum, time) fixture sequences: discrete ticks, Mos-style precise
    /// bursts, momentum tails, and cooldown collisions.
    static let sequences: [[(Double, Bool, Bool, Double)]] = [
        [(-1, false, false, 0.0), (-1, false, false, 0.05), (-1, false, false, 0.2), (2, false, false, 0.4)],
        [(-3, true, false, 0.0), (-4, true, false, 0.01), (-4, true, false, 0.02), (-12, true, false, 0.3)],
        [(-20, true, false, 0.0), (-20, true, true, 0.1), (5, true, false, 0.4), (6, true, false, 0.41)],
    ]

    @Test("Sensitivity 3 in navigate mode matches the existing debouncer on every fixture")
    func regressionAtDefault() {
        for sequence in Self.sequences {
            var legacy = WheelNavigationDebouncer()
            var router = WheelInputRouter(mode: .navigate, sensitivity: 3)
            for (dy, precise, momentum, t) in sequence {
                let expected = legacy.consume(deltaY: dy, hasPreciseDeltas: precise, isMomentum: momentum, now: t)
                let routed = router.route(deltaY: dy, hasPreciseDeltas: precise, isPhased: false, isMomentum: momentum, optionDown: false, now: t)
                if momentum && precise {
                    #expect(routed == .passthrough)
                } else {
                    #expect(routed == .navigate(expected))
                }
            }
        }
    }

    @Test("Threshold and zoom-rate tables follow sensitivity 1…5")
    func tables() {
        #expect([1, 2, 3, 4, 5].map(WheelInputRouter.threshold(for:)) == [20, 14, 10, 7, 5])
        // Out-of-range values use the nearest limit (data-model §1 `wheelSensitivity`).
        #expect(WheelInputRouter.threshold(for: 9) == 5)
        #expect(WheelInputRouter.threshold(for: 0) == 20)
        #expect(abs(WheelInputRouter.zoomFactor(deltaY: 10, sensitivity: 3) - 1.1) < 1e-12)
        #expect(abs(WheelInputRouter.zoomFactor(deltaY: 10, sensitivity: 5) - 1.2) < 1e-12)
        #expect(abs(WheelInputRouter.zoomFactor(deltaY: -10, sensitivity: 1) - 0.95) < 1e-12)
        #expect(WheelInputRouter.zoomFactor(deltaY: 1_000, sensitivity: 5) == 1.5)  // clamped step
    }

    @Test("Option inverts the mode for that event only")
    func optionInverts() {
        var router = WheelInputRouter(mode: .navigate, sensitivity: 3)
        #expect(router.route(deltaY: 10, hasPreciseDeltas: false, isPhased: false, isMomentum: false, optionDown: true, now: 0) == .zoom(WheelInputRouter.zoomFactor(deltaY: 10, sensitivity: 3)))
        #expect(router.route(deltaY: -1, hasPreciseDeltas: false, isPhased: false, isMomentum: false, optionDown: false, now: 1) == .navigate(.next))
        var zoom = WheelInputRouter(mode: .zoom, sensitivity: 3)
        #expect(zoom.route(deltaY: -1, hasPreciseDeltas: false, isPhased: false, isMomentum: false, optionDown: true, now: 0) == .navigate(.next))
    }

    @Test("Phased precise (trackpad) events pass through at every setting")
    func trackpadPassthrough() {
        for mode in WheelMode.allCases {
            for sensitivity in 1...5 {
                var router = WheelInputRouter(mode: mode, sensitivity: sensitivity)
                #expect(router.route(deltaY: -8, hasPreciseDeltas: true, isPhased: true, isMomentum: false, optionDown: false, now: 0) == .passthrough)
            }
        }
    }

    @Test("Higher sensitivity navigates on a smaller precise burst")
    func sensitivityChangesThreshold() {
        var high = WheelInputRouter(mode: .navigate, sensitivity: 5)
        var low = WheelInputRouter(mode: .navigate, sensitivity: 1)
        #expect(high.route(deltaY: -6, hasPreciseDeltas: true, isPhased: false, isMomentum: false, optionDown: false, now: 0) == .navigate(.next))
        #expect(low.route(deltaY: -6, hasPreciseDeltas: true, isPhased: false, isMomentum: false, optionDown: false, now: 0) == .navigate(.none))
    }
}
