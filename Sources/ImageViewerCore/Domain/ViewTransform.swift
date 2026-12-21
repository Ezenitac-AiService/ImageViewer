import CoreGraphics
import Foundation

/// Immutable value type holding viewport zoom, pan, fit mode, and view-only 90° rotation.
public struct ViewTransform: Equatable, Sendable {
    public static let minZoom: Double = 0.1
    public static let maxZoom: Double = 32.0
    public static let maxPanCoordinate: Double = 100_000.0

    public var zoomScale: Double
    public var panOffset: CGPoint
    public var fitMode: FitMode
    public var quarterTurns: Int

    public init(
        zoomScale: Double = 1.0,
        panOffset: CGPoint = .zero,
        fitMode: FitMode = .fitToWindow,
        quarterTurns: Int = 0
    ) {
        self.zoomScale = Self.clampZoom(zoomScale)
        self.panOffset = Self.clampPan(panOffset)
        self.fitMode = fitMode
        self.quarterTurns = ((quarterTurns % 4) + 4) % 4
    }

    public mutating func setZoom(_ value: Double) {
        zoomScale = Self.clampZoom(value)
        fitMode = .manual
    }

    public mutating func setPan(_ offset: CGPoint) {
        panOffset = Self.clampPan(offset)
    }

    public mutating func fitToWindow() {
        zoomScale = 1.0
        panOffset = .zero
        fitMode = .fitToWindow
    }

    public mutating func actualSize() {
        zoomScale = 1.0
        panOffset = .zero
        fitMode = .actualSize
    }

    public mutating func rotateClockwise() {
        quarterTurns = (quarterTurns + 1) % 4
    }

    public mutating func rotateCounterClockwise() {
        quarterTurns = (quarterTurns + 3) % 4
    }

    public mutating func reset() {
        self = ViewTransform()
    }

    private static func clampZoom(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(max(value, minZoom), maxZoom)
    }

    private static func clampPan(_ point: CGPoint) -> CGPoint {
        let x = point.x.isFinite ? min(max(Double(point.x), -maxPanCoordinate), maxPanCoordinate) : 0
        let y = point.y.isFinite ? min(max(Double(point.y), -maxPanCoordinate), maxPanCoordinate) : 0
        return CGPoint(x: x, y: y)
    }
}
