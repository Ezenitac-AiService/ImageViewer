import CoreGraphics
import Foundation
import Testing
@testable import ImageViewerCore

@Suite("Frame timing, color, and orientation of a decoded picture")
struct ImageIODecoderTests {
    @Test("AnimationTiming applies 0.1s safe fallback for missing or zero durations")
    func animationDurationFallback() {
        #expect(AnimationTiming.normalizedDuration(nil, fallback: 0.1) == 0.1)
        #expect(AnimationTiming.normalizedDuration(0.0, fallback: 0.1) == 0.1)
        #expect(AnimationTiming.normalizedDuration(-2.0, fallback: 0.1) == 0.1)
        #expect(AnimationTiming.normalizedDuration(0.001, fallback: 0.1) == 0.01)
        #expect(AnimationTiming.normalizedDuration(0.25, fallback: 0.1) == 0.25)
    }

    @Test("Color space helper assigns sRGB to untagged images and preserves embedded Display P3")
    func colorSpacePreservation() throws {
        guard let deviceRGB = CGColorSpace(name: CGColorSpace.genericRGBLinear) ?? Optional(CGColorSpaceCreateDeviceRGB()),
              let p3 = CGColorSpace(name: CGColorSpace.displayP3),
              let srgb = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw ViewerError.decodeFailed
        }
        let makeImage: (CGColorSpace) throws -> CGImage = { space in
            guard let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let img = ctx.makeImage() else {
                throw ViewerError.decodeFailed
            }
            return img
        }
        let raw = try makeImage(CGColorSpaceCreateDeviceRGB())
        let normalized = ImageIODecoder.ensureColorManaged(raw)
        #expect(normalized.colorSpace?.name == srgb.name)

        let p3Img = try makeImage(p3)
        let keptP3 = ImageIODecoder.ensureColorManaged(p3Img)
        #expect(keptP3.colorSpace?.name == p3.name)
        _ = deviceRGB
    }

    @Test("Shared EXIF orientation transform swaps dimensions for orientations 5...8 and handles mirrored 2,4,5,7")
    func exifOrientationTransform() throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: 10, height: 6, bitsPerComponent: 8, bytesPerRow: 40, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ViewerError.decodeFailed
        }
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 6))
        guard let base = ctx.makeImage() else { throw ViewerError.decodeFailed }

        for o in ExifOrientation.allCases {
            guard let out = ImageIODecoder.applyOrientation(base, orientation: o) else {
                Issue.record("Failed orientation \(o)")
                continue
            }
            if [.leftMirrored, .right, .rightMirrored, .left].contains(o) {
                #expect(out.width == 6 && out.height == 10)
            } else {
                #expect(out.width == 10 && out.height == 6)
            }
        }
    }
}
