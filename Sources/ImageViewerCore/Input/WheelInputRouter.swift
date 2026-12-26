import Foundation

public enum WheelRoute: Equatable, Sendable {
    /// Trackpad (precise, phased) scroll: handled exactly as before `018`.
    case passthrough
    case navigate(WheelNavigationAction)
    /// Multiplicative zoom factor, anchored at the pointer by the caller.
    case zoom(Double)
}

/// Mouse-wheel mode and sensitivity (`018`, FR-011, R8; data-model §3 `WheelInputRouter`,
/// `AppSettings.wheelMode`, `AppSettings.wheelSensitivity`, contract C5).
public struct WheelInputRouter: Sendable {
    static let thresholdMultipliers: [Double] = [2.0, 1.4, 1.0, 0.7, 0.5]
    static let zoomRateMultipliers: [Double] = [0.5, 0.7, 1.0, 1.4, 2.0]
    static let baseThreshold = 10.0
    static let baseZoomRate = 0.01
    static let maxZoomStep = 0.5

    public let mode: WheelMode
    public let sensitivity: Int
    private var debouncer: WheelNavigationDebouncer

    public init(mode: WheelMode, sensitivity: Int) {
        self.mode = mode
        self.sensitivity = AppSettings.normalizeWheelSensitivity(sensitivity)
        self.debouncer = WheelNavigationDebouncer(threshold: Self.threshold(for: self.sensitivity))
    }

    public static func threshold(for sensitivity: Int) -> Double {
        baseThreshold * thresholdMultipliers[AppSettings.normalizeWheelSensitivity(sensitivity) - 1]
    }

    public static func zoomFactor(deltaY: Double, sensitivity: Int) -> Double {
        let rate = baseZoomRate * zoomRateMultipliers[AppSettings.normalizeWheelSensitivity(sensitivity) - 1]
        let step = min(max(deltaY * rate, -maxZoomStep), maxZoomStep)
        return 1 + step
    }

    public func effectiveMode(optionDown: Bool) -> WheelMode {
        guard optionDown else { return mode }
        return mode == .navigate ? .zoom : .navigate
    }

    public mutating func route(
        deltaY: Double,
        hasPreciseDeltas: Bool,
        isPhased: Bool,
        isMomentum: Bool,
        optionDown: Bool,
        now: Double
    ) -> WheelRoute {
        if hasPreciseDeltas && (isPhased || isMomentum) { return .passthrough }
        guard deltaY.isFinite else { return .navigate(.none) }
        switch effectiveMode(optionDown: optionDown) {
        case .navigate:
            return .navigate(debouncer.consume(deltaY: deltaY, hasPreciseDeltas: hasPreciseDeltas, isMomentum: isMomentum, now: now))
        case .zoom:
            guard deltaY != 0 else { return .zoom(1) }
            return .zoom(Self.zoomFactor(deltaY: deltaY, sensitivity: sensitivity))
        }
    }

    /// Routes horizontal scroll deltas (`deltaX`) according to the active reading direction
    /// (`020-two-page-spread-view`, FR-008; contract C2).
    /// Trackpad phased gestures pass through unchanged.
    public mutating func routeHorizontal(
        deltaX: Double,
        readingDirection: ReadingDirection,
        hasPreciseDeltas: Bool,
        isPhased: Bool,
        isMomentum: Bool,
        now: Double
    ) -> WheelNavigationAction {
        if hasPreciseDeltas && (isPhased || isMomentum) { return .none }
        guard deltaX.isFinite, deltaX != 0 else { return .none }
        let threshold = Self.threshold(for: sensitivity)
        guard abs(deltaX) >= threshold else { return .none }
        _ = now
        let scrollingRight = deltaX > 0
        switch readingDirection {
        case .leftToRight:
            return scrollingRight ? .next : .previous
        case .rightToLeft:
            return scrollingRight ? .previous : .next
        }
    }
}
