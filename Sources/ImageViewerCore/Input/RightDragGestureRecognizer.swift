import CoreGraphics
import Foundation

public enum DragDirection: Equatable, Sendable {
    case left
    case right
    case up
    case down

    /// Gesture mapping (data-model §3 `RightDragGestureRecognizer`, Q3: A).
    public var command: GalleryCommand {
        switch self {
        case .left: .containerJumpPrevious
        case .right: .containerJumpNext
        case .up: .goUp
        case .down: .historyBack
        }
    }
}

public enum RightDragGestureState: Equatable, Sendable {
    /// Live hint: the direction that would commit now, or `nil` below the threshold.
    case pending(DragDirection?)
    case committed(GalleryCommand)
    case cancelled
}

/// Optional right-drag navigation gestures (`018`, FR-009, Q3: A; data-model §3, contract C2).
/// Engaged only when enabled, in single view, after the press classifier reports a right drag.
public struct RightDragGestureRecognizer: Sendable {
    public static let commitThreshold: CGFloat = 40
    public static let dominantAxisRatio: CGFloat = 2

    public let isEnabled: Bool
    public let viewMode: GalleryViewMode
    private var origin: CGPoint?

    public init(isEnabled: Bool, viewMode: GalleryViewMode) {
        self.isEnabled = isEnabled
        self.viewMode = viewMode
    }

    public var isEngaged: Bool { origin != nil }

    /// Engages at the press origin. Returns `false` (never engaged) when disabled or in the
    /// browser, where a right click always opens the card context menu (follow-up Q5: B).
    @discardableResult
    public mutating func begin(at point: CGPoint) -> Bool {
        guard isEnabled, viewMode == .single else { return false }
        origin = point
        return true
    }

    /// View coordinates, y up.
    public mutating func update(to point: CGPoint) -> RightDragGestureState {
        guard let origin else { return .cancelled }
        return .pending(Self.direction(from: origin, to: point))
    }

    public mutating func end(at point: CGPoint) -> RightDragGestureState {
        guard let origin else { return .cancelled }
        self.origin = nil
        guard let direction = Self.direction(from: origin, to: point) else { return .cancelled }
        return .committed(direction.command)
    }

    public mutating func cancel() {
        origin = nil
    }

    static func direction(from origin: CGPoint, to point: CGPoint) -> DragDirection? {
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        let ax = abs(dx)
        let ay = abs(dy)
        if ax >= commitThreshold, ax >= dominantAxisRatio * ay {
            return dx < 0 ? .left : .right
        }
        if ay >= commitThreshold, ay >= dominantAxisRatio * ax {
            return dy > 0 ? .up : .down
        }
        return nil
    }
}
