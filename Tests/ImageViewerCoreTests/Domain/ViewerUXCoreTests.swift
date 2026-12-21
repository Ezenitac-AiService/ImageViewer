import CoreGraphics
import Foundation
import Testing
@testable import ImageViewerCore

@Suite("008 Core Viewer UX Domain Tests")
struct ViewerUXCoreTests {
    @Test("ExifOrientation maps 1...8 accurately and defaults invalid tags to .up")
    func exifOrientationMapping() {
        #expect(ExifOrientation.from(rawTag: 1) == .up)
        #expect(ExifOrientation.from(rawTag: 2) == .upMirrored)
        #expect(ExifOrientation.from(rawTag: 3) == .down)
        #expect(ExifOrientation.from(rawTag: 4) == .downMirrored)
        #expect(ExifOrientation.from(rawTag: 5) == .leftMirrored)
        #expect(ExifOrientation.from(rawTag: 6) == .right)
        #expect(ExifOrientation.from(rawTag: 7) == .rightMirrored)
        #expect(ExifOrientation.from(rawTag: 8) == .left)

        #expect(ExifOrientation.from(rawTag: nil) == .up)
        #expect(ExifOrientation.from(rawTag: 0) == .up)
        #expect(ExifOrientation.from(rawTag: 9) == .up)
        #expect(ExifOrientation.from(rawTag: 65_535) == .up)
    }

    @Test("ViewTransform clamps zoom/pan, normalizes quarterTurns, and resets cleanly")
    func viewTransformBehavior() {
        var transform = ViewTransform()
        #expect(transform.fitMode == .fitToWindow)
        #expect(transform.quarterTurns == 0)

        transform.setZoom(100.0)
        #expect(transform.zoomScale == 32.0)
        #expect(transform.fitMode == .manual)

        transform.setZoom(.nan)
        #expect(transform.zoomScale == 1.0)

        transform.setPan(CGPoint(x: 500_000, y: -500_000))
        #expect(transform.panOffset.x == 100_000)
        #expect(transform.panOffset.y == -100_000)

        transform.rotateClockwise()
        #expect(transform.quarterTurns == 1)
        transform.rotateCounterClockwise()
        #expect(transform.quarterTurns == 0)
        transform.rotateCounterClockwise()
        #expect(transform.quarterTurns == 3)

        transform.reset()
        #expect(transform.zoomScale == 1.0)
        #expect(transform.panOffset == .zero)
        #expect(transform.fitMode == .fitToWindow)
        #expect(transform.quarterTurns == 0)
    }

    @Test("ImageInfoSnapshot exposes sanitized basename only with zero host path leakage")
    func imageInfoSnapshotSanitization() {
        let snapshot = ImageInfoSnapshot(
            url: URL(fileURLWithPath: "/Users/alice/Private/photo\r\n.png"),
            metadata: ImageMetadata(format: .png, pixelWidth: 1920, pixelHeight: 1080, frameCount: 3, fileSizeBytes: 2048, exifOrientation: .right),
            zoomScale: 1.5
        )
        #expect(!snapshot.basename.contains("/Users/alice"))
        #expect(!snapshot.basename.contains("\r"))
        #expect(!snapshot.basename.contains("\n"))
        #expect(snapshot.zoomPercent == 150)
        #expect(snapshot.exifOrientation == .right)
    }

    @Test("SlideshowTransitionSettings clamps duration to 0.2...2.0s and random never repeats")
    func slideshowTransitionSelector() {
        let settings = SlideshowTransitionSettings(effect: .random, durationSeconds: 9.0)
        #expect(settings.durationSeconds == 2.0)
        let low = SlideshowTransitionSettings(effect: .crossfade, durationSeconds: 0.01)
        #expect(low.durationSeconds == 0.2)

        var previous: SlideshowTransitionEffect? = nil
        for seed in UInt64(1)...UInt64(40) {
            let next = SlideshowTransitionSelector.nextEffect(configured: .random, previous: previous, seed: seed)
            #expect(next != .random)
            #expect(next != .none)
            if let prev = previous {
                #expect(next != prev)
            }
            previous = next
        }

        let fixed = SlideshowTransitionSelector.nextEffect(configured: .wipe, previous: .wipe, seed: 1)
        #expect(fixed == .wipe)
    }

    @Test("ViewportGeometry fits landscape and portrait images accurately on both landscape (16:9) and portrait (9:16) displays")
    func viewportGeometryDualMonitor() {
        let landscapeMonitor = CGSize(width: 2560, height: 1440)
        let portraitMonitor = CGSize(width: 1440, height: 2560)
        let narrowPortraitMonitor = CGSize(width: 720, height: 1280)

        let landscapePhoto = CGSize(width: 4000, height: 2000)
        let portraitPhoto = CGSize(width: 2000, height: 4000)

        // Landscape monitor + landscape photo (unrotated).
        let ll = ViewportGeometry.fittedSize(
            imageSize: landscapePhoto,
            viewportSize: landscapeMonitor,
            quarterTurns: 0,
            fitMode: .fitToWindow,
            zoomScale: 1.0
        )
        #expect(abs(ll.width - 2560) < 0.01)
        #expect(abs(ll.height - 1280) < 0.01)

        // Landscape monitor + portrait photo rotated 90° clockwise becomes landscape (4000x2000).
        let lpRotated = ViewportGeometry.fittedSize(
            imageSize: portraitPhoto,
            viewportSize: landscapeMonitor,
            quarterTurns: 1,
            fitMode: .fitToWindow,
            zoomScale: 1.0
        )
        #expect(abs(lpRotated.width - 2560) < 0.01)
        #expect(abs(lpRotated.height - 1280) < 0.01)

        // Portrait monitor + portrait photo (unrotated).
        let pp = ViewportGeometry.fittedSize(
            imageSize: portraitPhoto,
            viewportSize: portraitMonitor,
            quarterTurns: 0,
            fitMode: .fitToWindow,
            zoomScale: 1.0
        )
        #expect(abs(pp.width - 1280) < 0.01)
        #expect(abs(pp.height - 2560) < 0.01)

        // Portrait monitor + landscape photo rotated 90° becomes portrait (2000x4000).
        let plRotated = ViewportGeometry.fittedSize(
            imageSize: landscapePhoto,
            viewportSize: portraitMonitor,
            quarterTurns: 1,
            fitMode: .fitToWindow,
            zoomScale: 1.0
        )
        #expect(abs(plRotated.width - 1280) < 0.01)
        #expect(abs(plRotated.height - 2560) < 0.01)

        // Narrow portrait viewport (<= 900 pt) stays finite and bounded.
        let narrow = ViewportGeometry.fittedSize(
            imageSize: landscapePhoto,
            viewportSize: narrowPortraitMonitor,
            quarterTurns: 0,
            fitMode: .fitToWindow,
            zoomScale: 1.0
        )
        #expect(abs(narrow.width - 720) < 0.01)
        #expect(abs(narrow.height - 360) < 0.01)

        // Pan clamping keeps content inside viewport when fit, and bounds overflow when zoomed.
        let clampedFit = ViewportGeometry.clampedPanOffset(
            CGPoint(x: 9999, y: -9999),
            contentSize: narrow,
            viewportSize: narrowPortraitMonitor
        )
        #expect(clampedFit == .zero)

        let zoomedSize = ViewportGeometry.fittedSize(
            imageSize: landscapePhoto,
            viewportSize: narrowPortraitMonitor,
            quarterTurns: 0,
            fitMode: .manual,
            zoomScale: 2.0
        )
        let clampedZoom = ViewportGeometry.clampedPanOffset(
            CGPoint(x: 9999, y: -9999),
            contentSize: zoomedSize,
            viewportSize: narrowPortraitMonitor
        )
        #expect(abs(clampedZoom.x - 360) < 0.01)
        #expect(clampedZoom.y == 0)

        // Actual size divides by backing scale factor.
        let actualRetina = ViewportGeometry.fittedSize(
            imageSize: CGSize(width: 1000, height: 800),
            viewportSize: landscapeMonitor,
            quarterTurns: 1,
            fitMode: .actualSize,
            zoomScale: 1.0,
            backingScaleFactor: 2.0
        )
        #expect(abs(actualRetina.width - 400) < 0.01)
        #expect(abs(actualRetina.height - 500) < 0.01)
    }
}
