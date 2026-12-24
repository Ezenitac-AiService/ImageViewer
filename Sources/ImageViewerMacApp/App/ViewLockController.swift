import CoreGraphics
import Foundation
import ImageViewerCore
import SwiftUI

/// `018` US2: rotation/zoom locks and temporary hold-to-zoom (FR-006–FR-008, contracts C1/C4).
extension MacViewerModel {
    public var viewLocks: ViewLockState { ViewLockState(settings: settings) }

    /// Localized indicator text while any lock is on (VoiceOver reads the same text).
    public var viewLockIndicatorText: String? {
        let locks = viewLocks
        switch (locks.rotation, locks.zoom) {
        case (true, true): return localized("lock.indicator.both")
        case (true, false): return localized("lock.indicator.rotation")
        case (false, true): return localized("lock.indicator.zoom")
        case (false, false): return nil
        }
    }

    /// Turning a lock on captures the current rotation or zoom (contract C4).
    public func toggleRotationLock() {
        var locks = viewLocks
        locks.rotation.toggle()
        if locks.rotation { locks.quarterTurns = session.transform.quarterTurns }
        persistLocks(locks, immediately: true)
    }

    public func toggleZoomLock() {
        var locks = viewLocks
        locks.zoom.toggle()
        if locks.zoom {
            locks.captureZoom(of: holdRestoreTransform ?? session.transform)
        }
        persistLocks(locks, immediately: true)
    }

    /// Called for every image change before decoding (next/previous, wheel, edge click, container
    /// jump, history, boundary advance, thumbnail click all end in `scheduleDecode`).
    func applyViewLocksForNewImage() {
        holdRestoreTransform = nil
        let isVideo = session.currentEntry?.mediaKind == .video
        let result = ViewLockPolicy.initialTransform(
            defaultTransform: session.transform,
            locks: viewLocks,
            isVideo: isVideo
        )
        if result.transform != session.transform { session.transform = result.transform }
        // Settings are clamped while loading, so the policy alone cannot see an edited file (T076).
        // A transient notice, because a successful decode clears `diagnosticMessage`.
        if result.clamped || (hasPendingZoomClampNotice && viewLocks.zoom && viewLocks.fitMode == .manual && !isVideo) {
            hasPendingZoomClampNotice = false
            gallery.post(.zoomClamped, localized("lock.zoomClamped"))
        }
    }

    /// While a lock is on, the user's latest rotation/zoom becomes the locked value (Q4: A).
    /// Hold-to-zoom never reaches here.
    func recordUserTransformForLocks() {
        guard holdRestoreTransform == nil else { return }
        let locks = viewLocks
        guard locks.isAnyLockOn, session.currentEntry?.mediaKind != .video else { return }
        let updated = ViewLockPolicy.updating(locks, after: session.transform)
        guard updated != locks else { return }
        persistLocks(updated, immediately: false)
    }

    /// Temporary hold: left → 100% (actual pixels) anchored by `anchoredPan`, right → fit.
    /// The prior transform is restored bit-exactly on `endHold` (contract C1).
    public func beginHold(_ button: PointerButton, anchoredPan: CGPoint = .zero) {
        guard holdRestoreTransform == nil, session.currentEntry?.mediaKind != .video else { return }
        noteNonBoundaryInput()
        holdRestoreTransform = session.transform
        var held = session.transform
        switch button {
        case .left:
            held.actualSize()
            held.setPan(anchoredPan)
        case .right:
            held.fitToWindow()
        }
        session.transform = held
    }

    public func endHold() {
        guard let restore = holdRestoreTransform else { return }
        holdRestoreTransform = nil
        session.transform = restore
    }

    private func persistLocks(_ locks: ViewLockState, immediately: Bool) {
        var updated = settings
        locks.write(to: &updated)
        settings = updated
        lockPersistTask?.cancel()
        let hub = context.settings
        if immediately {
            try? hub.save()
            return
        }
        lockPersistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.lockPersistTask = nil
            try? hub.save()
        }
    }
}


/// Visible while any view lock is on; VoiceOver reads the same localized text (contract C4).
struct ViewLockIndicator: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "lock.fill")
            .font(.caption)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.regularMaterial, in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(text))
    }
}
