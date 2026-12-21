import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import ImageViewerCore

@Suite("ImageIODecoder Integration & Security Tests")
struct ImageIODecoderTests {
    private func writeSolidPNG(to url: URL, width: Int, height: Int) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw ViewerError.decodeFailed
        }
        ctx.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            throw ViewerError.decodeFailed
        }
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
    }

    @Test("Decodes real PNG fixture and verifies dimensions and byte estimate")
    func decodesRealPNG() throws {
        _ = ImageIOTestBootstrap.ensureConfigured()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-dec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("sample.png")
        try writeSolidPNG(to: url, width: 64, height: 48)

        let decoder = ImageIODecoder()
        let meta = try decoder.inspectMetadata(url: url, limits: .default)
        #expect(meta.format == .png)
        #expect(meta.pixelWidth == 64)
        #expect(meta.pixelHeight == 48)
        #expect(meta.frameCount == 1)

        let frame = try decoder.decodeFrame(url: url, index: 0, maxPixelSize: nil, limits: .default)
        #expect(frame.pixelWidth == 64)
        #expect(frame.pixelHeight == 48)
        #expect(frame.estimatedBytes == 64 * 48 * 4)
        #expect(frame.durationSeconds == 0.1)
    }

    @Test("Rejects disguised SVG payload with .png extension before ImageIO decode")
    func rejectsDisguisedSVG() throws {
        _ = ImageIOTestBootstrap.ensureConfigured()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-svg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("evil.png")
        try Data("<svg xmlns='http://www.w3.org/2000/svg'><rect width='10' height='10'/></svg>".utf8).write(to: url)

        let decoder = ImageIODecoder()
        #expect(throws: ViewerError.spoofedOrScriptablePayload) {
            _ = try decoder.inspectMetadata(url: url, limits: .default)
        }
    }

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
