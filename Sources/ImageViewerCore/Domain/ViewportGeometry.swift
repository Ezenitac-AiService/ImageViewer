import CoreGraphics
import Foundation

/// Pure, deterministic viewport geometry helper shared between `ImageViewerCore` tests
/// and `ImageViewerMacApp` rendering (`FR-001`, `FR-005`, `T039`, `T040`).
/// Handles landscape and portrait displays, 90°/270° dimension swaps, `fitToWindow`,
/// `actualSize`, and finite pan clamping without pre-rotation clipping.
public enum ViewportGeometry {
    /// Returns the effective image size after applying `quarterTurns` (`0`, `1`, `2`, `3`).
    public static func rotatedImageSize(imageSize: CGSize, quarterTurns: Int) -> CGSize {
        let width = imageSize.width.isFinite ? max(0, imageSize.width) : 0
        let height = imageSize.height.isFinite ? max(0, imageSize.height) : 0
        let normalizedTurns = ((quarterTurns % 4) + 4) % 4
        if normalizedTurns % 2 == 1 {
            return CGSize(width: height, height: width)
        }
        return CGSize(width: width, height: height)
    }

    /// Computes the aspect-fit display size (in pixels or points matching `viewportSize`)
    /// for an image rotated by `quarterTurns` inside `viewportSize`.
    public static func fittedSize(
        imageSize: CGSize,
        viewportSize: CGSize,
        quarterTurns: Int,
        fitMode: FitMode,
        zoomScale: Double,
        backingScaleFactor: Double = 1.0
    ) -> CGSize {
        let rotated = rotatedImageSize(imageSize: imageSize, quarterTurns: quarterTurns)
        let vw = viewportSize.width.isFinite ? max(0, viewportSize.width) : 0
        let vh = viewportSize.height.isFinite ? max(0, viewportSize.height) : 0
        guard rotated.width > 0, rotated.height > 0, vw > 0, vh > 0 else {
            return .zero
        }

        let safeScale = backingScaleFactor.isFinite && backingScaleFactor > 0 ? backingScaleFactor : 1.0
        let clampedZoom = zoomScale.isFinite
            ? min(max(zoomScale, ViewTransform.minZoom), ViewTransform.maxZoom)
            : 1.0

        switch fitMode {
        case .fitToWindow:
            let fitRatio = min(vw / rotated.width, vh / rotated.height)
            return CGSize(width: rotated.width * fitRatio, height: rotated.height * fitRatio)
        case .actualSize:
            return CGSize(width: rotated.width / safeScale, height: rotated.height / safeScale)
        case .manual:
            let fitRatio = min(vw / rotated.width, vh / rotated.height)
            let scale = fitRatio * clampedZoom
            return CGSize(width: rotated.width * scale, height: rotated.height * scale)
        }
    }

    /// Clamps pan offset to both the domain ceiling (`|x|, |y| <= 100,000`) and half the
    /// overflow relative to the viewport so zoomed images never drift permanently off-screen.
    public static func clampedPanOffset(
        _ requested: CGPoint,
        contentSize: CGSize,
        viewportSize: CGSize
    ) -> CGPoint {
        let overflowX = max(0, (contentSize.width - viewportSize.width) / 2.0)
        let overflowY = max(0, (contentSize.height - viewportSize.height) / 2.0)
        let limitX = min(Double(overflowX), ViewTransform.maxPanCoordinate)
        let limitY = min(Double(overflowY), ViewTransform.maxPanCoordinate)

        let rawX = requested.x.isFinite ? Double(requested.x) : 0
        let rawY = requested.y.isFinite ? Double(requested.y) : 0
        let clampedX = min(max(rawX, -limitX), limitX)
        let clampedY = min(max(rawY, -limitY), limitY)
        return CGPoint(x: clampedX, y: clampedY)
    }

    /// Returns the centered display rect inside `viewportSize` with pan offset applied.
    public static func centeredRect(
        contentSize: CGSize,
        viewportSize: CGSize,
        panOffset: CGPoint
    ) -> CGRect {
        let clampedPan = clampedPanOffset(panOffset, contentSize: contentSize, viewportSize: viewportSize)
        let originX = (viewportSize.width - contentSize.width) / 2.0 + clampedPan.x
        let originY = (viewportSize.height - contentSize.height) / 2.0 + clampedPan.y
        return CGRect(origin: CGPoint(x: originX, y: originY), size: contentSize)
    }
}
