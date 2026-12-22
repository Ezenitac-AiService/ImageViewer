import CoreGraphics
import Foundation

/// Persisted rotation/zoom locks (`018`, data-model §2 `ViewLockState`).
public struct ViewLockState: Equatable, Sendable {
    public var rotation: Bool
    public var zoom: Bool
    /// `0…3` (data-model §2 `ViewLockState.quarterTurns`).
    public var quarterTurns: Int
    /// Manual zoom relative to fit (data-model §2 `ViewLockState.zoomScale`).
    public var zoomScale: Double

    public init(rotation: Bool, zoom: Bool, quarterTurns: Int, zoomScale: Double) {
        self.rotation = rotation
        self.zoom = zoom
        self.quarterTurns = AppSettings.normalizeQuarterTurns(quarterTurns)
        self.zoomScale = zoomScale
    }

    public init(settings: AppSettings) {
        self.init(
            rotation: settings.rotationLockEnabled,
            zoom: settings.zoomLockEnabled,
            quarterTurns: settings.lockedQuarterTurns,
            zoomScale: settings.lockedZoomScale
        )
    }

    public var isAnyLockOn: Bool { rotation || zoom }

    public func write(to settings: inout AppSettings) {
        settings.rotationLockEnabled = rotation
        settings.zoomLockEnabled = zoom
        settings.lockedQuarterTurns = quarterTurns
        settings.lockedZoomScale = AppSettings.normalizeLockedZoom(zoomScale)
    }
}

/// Applies the view locks to each newly shown image (`018`, FR-007, Q4: A, R7;
/// data-model §2 `ViewLockPolicy`).
public enum ViewLockPolicy {
    public static func initialTransform(
        defaultTransform: ViewTransform,
        locks: ViewLockState,
        isVideo: Bool = false
    ) -> (transform: ViewTransform, clamped: Bool) {
        guard !isVideo, locks.isAnyLockOn else { return (defaultTransform, false) }
        var transform = defaultTransform
        var clamped = false
        if locks.rotation {
            transform.quarterTurns = AppSettings.normalizeQuarterTurns(locks.quarterTurns)
        }
        if locks.zoom {
            let raw = locks.zoomScale.isFinite ? locks.zoomScale : 1.0
            let limited = min(max(raw, ViewTransform.minZoom), ViewTransform.maxZoom)
            clamped = limited != raw
            transform.setZoom(limited)
            transform.setPan(.zero)
        }
        return (transform, clamped)
    }

    /// Records the user's latest rotation and zoom while a lock is on. Never pass a temporary
    /// hold-to-zoom transform here.
    public static func updating(_ locks: ViewLockState, after userTransform: ViewTransform) -> ViewLockState {
        var updated = locks
        if locks.rotation {
            updated.quarterTurns = userTransform.quarterTurns
        }
        if locks.zoom {
            updated.zoomScale = userTransform.fitMode == .manual ? userTransform.zoomScale : 1.0
        }
        return updated
    }
}
