import AppKit
import CoreGraphics
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("018 Wheel zoom starts from the scale on screen (T089, FR-011)")
@MainActor
struct WheelZoomStartScaleTests {
    private let viewport = CGSize(width: 800, height: 600)

    private func image(_ width: Int, _ height: Int) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try #require(context.makeImage())
    }

    private func canvas(_ image: CGImage, _ transform: ViewTransform) -> CanvasHostNSView {
        let view = CanvasHostNSView(frame: CGRect(origin: .zero, size: viewport))
        view.display(image: image, transform: transform, transitionTrigger: 0, transitionEffect: .none, transitionDuration: 0.3)
        return view
    }

    private func shownWidth(_ image: CGImage, _ transform: ViewTransform) -> CGFloat {
        ViewportGeometry.fittedSize(
            imageSize: CGSize(width: image.width, height: image.height), viewportSize: viewport,
            quarterTurns: transform.quarterTurns, fitMode: transform.fitMode, zoomScale: transform.zoomScale
        ).width
    }

    @Test("The first step from Actual Size changes the shown size by exactly the wheel factor", arguments: [0, 1])
    func fromActualSize(turns: Int) throws {
        let picture = try image(1600, 1000)
        var start = ViewTransform(quarterTurns: turns)
        start.actualSize()
        let anchor = CGPoint(x: 500, y: 250)
        let target = canvas(picture, start).wheelZoomTarget(factor: 1.1, anchor: anchor)
        var end = start
        end.setZoom(target.scale)
        #expect(abs(shownWidth(picture, end) / shownWidth(picture, start) - 1.1) < 1e-6)

        // The image point under the pointer stays there.
        func fraction(_ transform: ViewTransform, _ pan: CGPoint) -> CGFloat {
            let size = ViewportGeometry.fittedSize(imageSize: CGSize(width: 1600, height: 1000), viewportSize: viewport,
                                                   quarterTurns: turns, fitMode: transform.fitMode, zoomScale: transform.zoomScale)
            let rect = ViewportGeometry.centeredRect(contentSize: size, viewportSize: viewport, panOffset: pan)
            return (anchor.x - rect.minX) / rect.width
        }
        #expect(abs(fraction(start, .zero) - fraction(end, target.pan)) < 1e-6)
    }

    @Test("Fit and manual zoom keep their start scale")
    func otherModes() throws {
        let picture = try image(1600, 1000)
        #expect(abs(canvas(picture, ViewTransform()).wheelZoomTarget(factor: 1.1, anchor: .zero).scale - 1.1) < 1e-9)
        var manual = ViewTransform()
        manual.setZoom(2)
        #expect(abs(canvas(picture, manual).wheelZoomTarget(factor: 1.1, anchor: .zero).scale - 2.2) < 1e-9)
    }

    @Test("An Actual Size outside 10%–3200% of fit goes to the nearest limit")
    func limits() throws {
        var actual = ViewTransform()
        actual.actualSize()
        // 4 px wide: 100% is far below 10% of the fitted size.
        #expect(canvas(try image(4, 3), actual).wheelZoomTarget(factor: 0.9, anchor: .zero).scale == ViewTransform.minZoom)
        let tiny = canvas(try image(4, 3), actual).wheelZoomTarget(factor: 1.1, anchor: .zero).scale
        #expect(abs(tiny - ViewTransform.minZoom * 1.1) < 1e-9)
        // 100% above 3200% of fit.
        let huge = ViewportGeometry.equivalentManualScale(imageSize: CGSize(width: 40_000, height: 10), viewportSize: viewport, transform: actual)
        #expect(huge == ViewTransform.maxZoom)
    }
}
