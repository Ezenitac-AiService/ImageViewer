import CoreGraphics
import Foundation
import Testing
@testable import ImageViewerCore

/// `019` T065 (contract C8, FR-014): a place on the image and its point in the view, from the top left corner.
@Suite("019 Places of recognized text on the screen (T065)")
struct RecognitionGeometryTests {
    private let image = CGSize(width: 400, height: 200)
    private let view = CGSize(width: 800, height: 800)

    private func point(_ x: Double, _ y: Double, _ transform: ViewTransform, scale: Double = 2) -> CGPoint {
        ViewportGeometry.viewPoint(CGPoint(x: x, y: y), imageSize: image, viewportSize: view, transform: transform, backingScaleFactor: scale)
    }
    private func close(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) < 0.001 && abs(a.y - b.y) < 0.001 }

    @Test("Fitted, enlarged, moved, and in actual size")
    func scales() {
        // 400 × 200 fits as 800 × 400 at y 200…600.
        #expect(close(point(0, 0, ViewTransform()), CGPoint(x: 0, y: 200)))
        #expect(close(point(1, 1, ViewTransform()), CGPoint(x: 800, y: 600)))
        #expect(close(point(0.25, 0.5, ViewTransform()), CGPoint(x: 200, y: 400)))
        var zoomed = ViewTransform()
        zoomed.setZoom(4)  // 3,200 × 1,600 around the middle
        #expect(close(point(0.5, 0.5, zoomed), CGPoint(x: 400, y: 400)))
        #expect(close(point(0.25, 0.25, zoomed), CGPoint(x: -400, y: 0)))
        // A pan is counted upwards, as everywhere in the app; the view is counted downwards.
        zoomed.setPan(CGPoint(x: 100, y: 50))
        #expect(close(point(0.5, 0.5, zoomed), CGPoint(x: 500, y: 350)))
        // Actual size: one pixel of the image is one pixel of the screen, half a point on a Retina display.
        var actual = ViewTransform()
        actual.actualSize()
        #expect(close(point(0, 0, actual), CGPoint(x: 300, y: 350)) && close(point(0, 0, actual, scale: 1), CGPoint(x: 200, y: 300)))
    }

    @Test("Each quarter turn to the right takes the top left corner along", arguments: [
        (0, CGPoint(x: 0, y: 200), CGPoint(x: 800, y: 200)), (1, CGPoint(x: 600, y: 0), CGPoint(x: 600, y: 800)),
        (2, CGPoint(x: 800, y: 600), CGPoint(x: 0, y: 600)), (3, CGPoint(x: 200, y: 800), CGPoint(x: 200, y: 0)),
    ])
    func rotations(turns: Int, topLeft: CGPoint, topRight: CGPoint) {
        let transform = ViewTransform(quarterTurns: turns)
        #expect(close(point(0, 0, transform), topLeft) && close(point(1, 0, transform), topRight))
        #expect(close(point(0.5, 0.5, transform), CGPoint(x: 400, y: 400)))
    }

    @Test("The way back gives the same place for every zoom, pan, and turn")
    func roundTrip() {
        for turns in 0..<4 {
            for (zoom, pan) in [(1.0, CGPoint.zero), (0.3, .zero), (7, CGPoint(x: 900, y: -333)), (32, CGPoint(x: -5_000, y: 4_000))] {
                var transform = ViewTransform(quarterTurns: turns)
                transform.setZoom(zoom)
                transform.setPan(pan)
                for place in [CGPoint(x: 0.1, y: 0.9), CGPoint(x: 0.73, y: 0.2)] {
                    let there = ViewportGeometry.viewPoint(place, imageSize: image, viewportSize: view, transform: transform, backingScaleFactor: 2)
                    let back = ViewportGeometry.imagePoint(there, imageSize: image, viewportSize: view, transform: transform, backingScaleFactor: 2)
                    #expect(back.map { close($0, place) } == true)
                }
            }
        }
        #expect(ViewportGeometry.imagePoint(.zero, imageSize: .zero, viewportSize: view, transform: ViewTransform(), backingScaleFactor: 2) == nil)
    }
}
