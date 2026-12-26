import Foundation

/// Narrow clock boundary (Principle IV allows clocks/timers behind domain protocols).
public protocol MonotonicClock {
    func now() -> ContinuousClock.Instant
}

/// Production clock backed by `ContinuousClock`.
public struct SystemMonotonicClock: MonotonicClock {
    public init() {}
    public func now() -> ContinuousClock.Instant { ContinuousClock.now }
}

/// Where a boundary advance lands inside the target container.
public enum BoundaryLandingPosition: Equatable, Sendable {
    case first
    case last
}

public enum BoundaryOutcome: Equatable, Sendable {
    /// Not at the end of the navigation set: move normally.
    case notAtBoundary
    /// `.wrapWithinContainer`: wrap to the first/last item of the same container (pre-`017`).
    case wrap
    /// First press: show the hint naming `target`; nothing moves.
    case armed(ContainerLocation, FolderNavigationDirection)
    /// Open `target` (Next → first image, Previous → last image).
    case advance(ContainerLocation, FolderNavigationDirection)
    /// No qualifying container (or `.stop`): show the "no more images" notice.
    case noMoreItems(FolderNavigationDirection)
}

/// Two-press boundary advance state machine (`017`, Q17, R10; data-model §4 `BoundaryAdvanceArbiter`).
public struct BoundaryAdvanceArbiter {
    public static let confirmWindow: Duration = .seconds(2)

    private enum State {
        case idle
        case armed(direction: FolderNavigationDirection, target: ContainerLocation, deadline: ContinuousClock.Instant)
    }

    private var state: State = .idle
    private let clock: MonotonicClock

    public init(clock: MonotonicClock = SystemMonotonicClock()) {
        self.clock = clock
    }

    public var isArmed: Bool {
        if case .armed = state { return true }
        return false
    }

    /// Whether a press in this direction would confirm the hint now (`019` T170).
    public func isWaitingForConfirmation(_ direction: FolderNavigationDirection) -> Bool {
        guard case .armed(direction, _, let deadline) = state else { return false }
        return clock.now() <= deadline
    }

    /// Any other input, a modal, or text focus disarms the pending second press.
    public mutating func disarm() {
        state = .idle
    }

    public mutating func handlePress(
        _ direction: FolderNavigationDirection,
        isAtBoundary: Bool,
        target: ContainerLocation?,
        behavior: ContainerBoundaryBehavior
    ) -> BoundaryOutcome {
        guard isAtBoundary else {
            state = .idle
            return .notAtBoundary
        }
        if behavior == .wrapWithinContainer {
            state = .idle
            return .wrap
        }
        guard let target else {
            state = .idle
            return .noMoreItems(direction)
        }

        switch behavior {
        case .stop:
            state = .idle
            return .noMoreItems(direction)
        case .autoAdvance:
            state = .idle
            return .advance(target, direction)
        case .confirmThenAdvance:
            let now = clock.now()
            if case .armed(let armedDirection, let armedTarget, let deadline) = state,
               armedDirection == direction, armedTarget == target, now <= deadline {
                state = .idle
                return .advance(target, direction)
            }
            state = .armed(direction: direction, target: target, deadline: now.advanced(by: Self.confirmWindow))
            return .armed(target, direction)
        case .wrapWithinContainer:
            return .wrap
        }
    }

    public static func landingPosition(for direction: FolderNavigationDirection) -> BoundaryLandingPosition {
        direction == .next ? .first : .last
    }

    /// Boundary of the *navigation set* (the filtered set when `⌘F` is active, Q17 edge case).
    public static func isAtBoundary(currentID: String?, navigationSet: [String], direction: FolderNavigationDirection) -> Bool {
        guard let currentID, let index = navigationSet.firstIndex(of: currentID) else { return navigationSet.isEmpty || currentID == nil }
        return direction == .next ? index == navigationSet.count - 1 : index == 0
    }
}
