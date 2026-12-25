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

    // MARK: Places on the image (`019` FR-014)

    /// Where the image lies in the view, from the top left corner. A pan is counted upwards.
    private static func shownRect(imageSize: CGSize, viewportSize: CGSize, transform: ViewTransform, backingScaleFactor: Double) -> CGRect {
        let size = fittedSize(imageSize: imageSize, viewportSize: viewportSize, quarterTurns: transform.quarterTurns, fitMode: transform.fitMode,
                              zoomScale: transform.zoomScale, backingScaleFactor: backingScaleFactor)
        return centeredRect(contentSize: size, viewportSize: viewportSize, panOffset: CGPoint(x: transform.panOffset.x, y: -transform.panOffset.y))
    }

    /// The point of the view, from its top left corner, that shows a place on the image (`0…1`, from the top left
    /// corner of the upright image).
    public static func viewPoint(_ place: CGPoint, imageSize: CGSize, viewportSize: CGSize, transform: ViewTransform, backingScaleFactor: Double) -> CGPoint {
        let turned = switch transform.quarterTurns {
        case 1: CGPoint(x: 1 - place.y, y: place.x)
        case 2: CGPoint(x: 1 - place.x, y: 1 - place.y)
        case 3: CGPoint(x: place.y, y: 1 - place.x)
        default: place
        }
        let rect = shownRect(imageSize: imageSize, viewportSize: viewportSize, transform: transform, backingScaleFactor: backingScaleFactor)
        return CGPoint(x: rect.minX + turned.x * rect.width, y: rect.minY + turned.y * rect.height)
    }

    /// The place on the image that a point of the view shows. It is outside `0…1` beside the image, and `nil` when
    /// there is no image.
    public static func imagePoint(_ point: CGPoint, imageSize: CGSize, viewportSize: CGSize, transform: ViewTransform, backingScaleFactor: Double) -> CGPoint? {
        let rect = shownRect(imageSize: imageSize, viewportSize: viewportSize, transform: transform, backingScaleFactor: backingScaleFactor)
        guard rect.width > 0, rect.height > 0 else { return nil }
        let turned = CGPoint(x: (point.x - rect.minX) / rect.width, y: (point.y - rect.minY) / rect.height)
        return switch transform.quarterTurns {
        case 1: CGPoint(x: turned.y, y: 1 - turned.x)
        case 2: CGPoint(x: 1 - turned.x, y: 1 - turned.y)
        case 3: CGPoint(x: 1 - turned.y, y: turned.x)
        default: turned
        }
    }

    /// The manual scale (relative to fit) that shows the image as large as `transform` does now,
    /// clamped to `ViewTransform.minZoom…maxZoom` (`018` T089). Zooming from Actual Size starts here,
    /// so the first step does not jump to a scale relative to fit.
    public static func equivalentManualScale(
        imageSize: CGSize, viewportSize: CGSize, transform: ViewTransform, backingScaleFactor: Double = 1.0
    ) -> Double {
        switch transform.fitMode {
        case .manual: return transform.zoomScale
        case .fitToWindow: return 1.0
        case .actualSize:
            func width(_ mode: FitMode) -> CGFloat {
                fittedSize(imageSize: imageSize, viewportSize: viewportSize, quarterTurns: transform.quarterTurns,
                           fitMode: mode, zoomScale: 1.0, backingScaleFactor: backingScaleFactor).width
            }
            let fit = width(.fitToWindow)
            guard fit > 0 else { return 1.0 }
            return min(max(Double(width(.actualSize) / fit), ViewTransform.minZoom), ViewTransform.maxZoom)
        }
    }

    /// Pan offset that keeps the image point under `anchor` fixed when switching from `current`
    /// to `target` (`018` hold-to-zoom, contract C1). `anchor` is in view coordinates (origin at the
    /// bottom-left, like `centeredRect`). The result is clamped like any other pan.
    public static func anchoredPan(
        imageSize: CGSize,
        viewportSize: CGSize,
        current: ViewTransform,
        target: ViewTransform,
        anchor: CGPoint,
        backingScaleFactor: Double = 1.0
    ) -> CGPoint {
        let currentSize = fittedSize(
            imageSize: imageSize, viewportSize: viewportSize, quarterTurns: current.quarterTurns,
            fitMode: current.fitMode, zoomScale: current.zoomScale, backingScaleFactor: backingScaleFactor
        )
        let targetSize = fittedSize(
            imageSize: imageSize, viewportSize: viewportSize, quarterTurns: target.quarterTurns,
            fitMode: target.fitMode, zoomScale: target.zoomScale, backingScaleFactor: backingScaleFactor
        )
        guard currentSize.width > 0, currentSize.height > 0, anchor.x.isFinite, anchor.y.isFinite else {
            return .zero
        }
        let rect = centeredRect(contentSize: currentSize, viewportSize: viewportSize, panOffset: current.panOffset)
        // Fraction of the image under the anchor, from the image center, clamped to the image.
        let fx = min(max((anchor.x - rect.midX) / currentSize.width, -0.5), 0.5)
        let fy = min(max((anchor.y - rect.midY) / currentSize.height, -0.5), 0.5)
        let newCenter = CGPoint(x: anchor.x - fx * targetSize.width, y: anchor.y - fy * targetSize.height)
        let requested = CGPoint(x: newCenter.x - viewportSize.width / 2.0, y: newCenter.y - viewportSize.height / 2.0)
        return clampedPanOffset(requested, contentSize: targetSize, viewportSize: viewportSize)
    }
}
