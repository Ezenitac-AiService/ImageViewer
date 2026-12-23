import CoreGraphics
import Foundation

/// Mouse button a press came from (`018`, data-model §3).
public enum PointerButton: Equatable, Sendable {
    case left
    case right
}

/// Classifier output: one press yields exactly one of hold, click, or drag (contract C1).
public enum PointerPressEvent: Equatable, Sendable {
    case beginHold(PointerButton)
    case endHold(PointerButton)
    case click(PointerButton)
    case dragStart(PointerButton)
    case dragEnd(PointerButton)
}

/// Hold / click / drag classification for one mouse press (`018`, FR-006, R6;
/// data-model §3 `PointerPressClassifier`). Time is injected, so callers drive `tick` from a
/// cancellable timer and tests from fixed instants.
public struct PointerPressClassifier: Sendable {
    public static let holdDelay: Duration = .milliseconds(300)
    /// Euclidean distance in points.
    public static let dragThreshold: CGFloat = 4

    private enum State: Sendable {
        case idle
        case pressed(PointerButton, origin: CGPoint, start: ContinuousClock.Instant)
        case holding(PointerButton)
        case dragging(PointerButton)
    }

    private var state: State = .idle

    public init() {}

    public var isIdle: Bool {
        if case .idle = state { return true }
        return false
    }

    public var activeButton: PointerButton? {
        switch state {
        case .idle: nil
        case .pressed(let button, _, _), .holding(let button), .dragging(let button): button
        }
    }

    public var isHolding: Bool {
        if case .holding = state { return true }
        return false
    }

    public var isDragging: Bool {
        if case .dragging = state { return true }
        return false
    }

    /// Starts a press. A press while another is active is ignored.
    public mutating func press(button: PointerButton, location: CGPoint, time: ContinuousClock.Instant) -> PointerPressEvent? {
        guard isIdle else { return nil }
        state = .pressed(button, origin: location, start: time)
        return nil
    }

    public mutating func move(location: CGPoint, time: ContinuousClock.Instant) -> PointerPressEvent? {
        guard case .pressed(let button, let origin, let start) = state else { return nil }
        if let fired = holdIfDue(button: button, start: start, time: time) { return fired }
        let dx = location.x - origin.x
        let dy = location.y - origin.y
        guard (dx * dx + dy * dy).squareRoot() >= Self.dragThreshold else { return nil }
        state = .dragging(button)
        return .dragStart(button)
    }

    public mutating func tick(time: ContinuousClock.Instant) -> PointerPressEvent? {
        guard case .pressed(let button, _, let start) = state else { return nil }
        return holdIfDue(button: button, start: start, time: time)
    }

    public mutating func release(time: ContinuousClock.Instant) -> PointerPressEvent? {
        defer { state = .idle }
        switch state {
        case .idle:
            return nil
        case .pressed(let button, _, _):
            // No hold was ever applied (its tick never ran), so a late release is still a
            // click: one press yields exactly one of hold, click, or drag.
            return .click(button)
        case .holding(let button):
            return .endHold(button)
        case .dragging(let button):
            return .dragEnd(button)
        }
    }

    /// Abandons the press without output (overlay opened, window lost focus).
    public mutating func cancel() {
        state = .idle
    }

    private mutating func holdIfDue(button: PointerButton, start: ContinuousClock.Instant, time: ContinuousClock.Instant) -> PointerPressEvent? {
        guard time - start >= Self.holdDelay else { return nil }
        state = .holding(button)
        return .beginHold(button)
    }
}
