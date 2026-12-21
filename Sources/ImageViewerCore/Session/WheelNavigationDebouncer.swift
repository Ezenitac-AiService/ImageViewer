import Foundation

/// Navigation decision returned by `WheelNavigationDebouncer`.
public enum WheelNavigationAction: Equatable, Sendable {
    case none
    case next
    case previous
}

/// Coalesces synthetic Mos-style `hasPreciseScrollingDeltas` bursts and ignores momentum
/// so one wheel tick advances exactly one image (`FR-016` / `U5`).
public struct WheelNavigationDebouncer: Equatable, Sendable {
    public let threshold: Double
    public let cooldownSeconds: Double
    private var accumulatedDelta: Double = 0
    private var lastTriggerTime: Double = -.infinity

    public init(threshold: Double = 10.0, cooldownSeconds: Double = 0.15) {
        self.threshold = max(1.0, threshold.isFinite ? threshold : 10.0)
        self.cooldownSeconds = max(0.05, cooldownSeconds.isFinite ? cooldownSeconds : 0.15)
    }

    public mutating func consume(
        deltaY: Double,
        hasPreciseDeltas: Bool,
        isMomentum: Bool,
        now: Double
    ) -> WheelNavigationAction {
        guard deltaY.isFinite, now.isFinite, !isMomentum else {
            return .none
        }
        guard (now - lastTriggerTime) >= cooldownSeconds else {
            return .none
        }
        if !hasPreciseDeltas {
            guard abs(deltaY) > 0 else { return .none }
            lastTriggerTime = now
            accumulatedDelta = 0
            return deltaY < 0 ? .next : .previous
        }
        accumulatedDelta += deltaY
        if abs(accumulatedDelta) >= threshold {
            let action: WheelNavigationAction = accumulatedDelta < 0 ? .next : .previous
            accumulatedDelta = 0
            lastTriggerTime = now
            return action
        }
        return .none
    }

    public mutating func reset() {
        accumulatedDelta = 0
        lastTriggerTime = -.infinity
    }
}
