import CoreGraphics
import Foundation
import Testing
@testable import ImageViewerCore

@Suite("018 ViewLockPolicy (T021, contract C4)")
struct ViewLockPolicyTests {
    @Test("Locks off return the default transform unchanged")
    func locksOff() {
        let locks = ViewLockState(rotation: false, zoom: false, quarterTurns: 2, zoomScale: 3)
        let result = ViewLockPolicy.initialTransform(defaultTransform: ViewTransform(), locks: locks)
        #expect(result.transform == ViewTransform())
        #expect(result.clamped == false)
    }

    @Test("Rotation lock applies the locked turns; zoom lock applies the scale centered")
    func applyLocks() {
        let rotation = ViewLockPolicy.initialTransform(
            defaultTransform: ViewTransform(),
            locks: ViewLockState(rotation: true, zoom: false, quarterTurns: 1, zoomScale: 1)
        ).transform
        #expect(rotation.quarterTurns == 1)
        #expect(rotation.fitMode == .fitToWindow)

        let zoom = ViewLockPolicy.initialTransform(
            defaultTransform: ViewTransform(panOffset: CGPoint(x: 40, y: 40)),
            locks: ViewLockState(rotation: false, zoom: true, quarterTurns: 0, zoomScale: 2)
        ).transform
        #expect(zoom.fitMode == .manual)
        #expect(zoom.zoomScale == 2)
        #expect(zoom.panOffset == .zero)
        #expect(zoom.quarterTurns == 0)
    }

    @Test("A locked zoom outside minZoom…maxZoom clamps to the nearest limit and reports it")
    func clamps() {
        for (raw, expected) in [(100.0, ViewTransform.maxZoom), (0.01, ViewTransform.minZoom)] {
            let result = ViewLockPolicy.initialTransform(
                defaultTransform: ViewTransform(),
                locks: ViewLockState(rotation: false, zoom: true, quarterTurns: 0, zoomScale: raw)
            )
            #expect(result.transform.zoomScale == expected)
            #expect(result.clamped)
        }
    }

    @Test("The locked zoom mode is applied and followed (T085)", arguments: [FitMode.fitToWindow, .actualSize, .manual])
    func fitMode(mode: FitMode) {
        let locks = ViewLockState(rotation: false, zoom: true, quarterTurns: 0, zoomScale: 2, fitMode: mode)
        let shown = ViewLockPolicy.initialTransform(
            defaultTransform: ViewTransform(panOffset: CGPoint(x: 9, y: 9)), locks: locks
        ).transform
        #expect(shown.fitMode == mode)
        #expect(shown.zoomScale == (mode == .manual ? 2 : 1))
        #expect(shown.panOffset == .zero)
        let start = ViewLockState(rotation: false, zoom: true, quarterTurns: 0, zoomScale: 5)
        #expect(ViewLockPolicy.updating(start, after: shown).fitMode == mode)
        // A scale left over from another mode is never reported as clamped.
        let stale = ViewLockState(rotation: false, zoom: true, quarterTurns: 0, zoomScale: 100, fitMode: mode)
        #expect(ViewLockPolicy.initialTransform(defaultTransform: ViewTransform(), locks: stale).clamped == (mode == .manual))
    }

    @Test("updating(after:) follows the user's latest rotation and zoom while locked (Q4: A)")
    func followsUser() {
        let locks = ViewLockState(rotation: true, zoom: true, quarterTurns: 1, zoomScale: 2)
        var user = ViewTransform(quarterTurns: 3)
        user.setZoom(3)
        let updated = ViewLockPolicy.updating(locks, after: user)
        #expect(updated.quarterTurns == 3)
        #expect(updated.zoomScale == 3)

        let unlocked = ViewLockState(rotation: false, zoom: false, quarterTurns: 1, zoomScale: 2)
        #expect(ViewLockPolicy.updating(unlocked, after: user) == unlocked)

        // A fit-to-window transform records zoom 1.0 (the fit baseline).
        var fit = ViewTransform()
        fit.fitToWindow()
        #expect(ViewLockPolicy.updating(locks, after: fit).zoomScale == 1.0)
    }

    @Test("Video entries skip the policy")
    func videoSkips() {
        let locks = ViewLockState(rotation: true, zoom: true, quarterTurns: 1, zoomScale: 2)
        let result = ViewLockPolicy.initialTransform(defaultTransform: ViewTransform(), locks: locks, isVideo: true)
        #expect(result.transform == ViewTransform())
        #expect(result.clamped == false)
    }

    @Test("ViewLockState round-trips through AppSettings")
    func settingsRoundTrip() {
        var settings = AppSettings.default
        let locks = ViewLockState(rotation: true, zoom: true, quarterTurns: 2, zoomScale: 4)
        locks.write(to: &settings)
        #expect(ViewLockState(settings: settings) == locks)
        #expect(settings.lockedQuarterTurns == 2)
    }
}
