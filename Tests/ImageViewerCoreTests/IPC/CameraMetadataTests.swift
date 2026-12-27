import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import ImageViewerCore

@Suite("018 EXIF camera fields (T072, contract C9)")
struct CameraMetadataTests {
    init() {
        #expect(ImageIOTestBootstrap.status == noErr)
    }

    @Test("Untrusted values are bounded, sanitized, or dropped")
    func parsing() throws {
        let camera = try #require(CameraMetadata.parse(
            tiff: [kCGImagePropertyTIFFMake: "  Ac\u{1B}\u{202E}me\n ", kCGImagePropertyTIFFModel: String(repeating: "m", count: 500)],
            exif: [kCGImagePropertyExifExposureTime: -1.0, kCGImagePropertyExifFNumber: Double.infinity,
                   kCGImagePropertyExifISOSpeedRatings: [NSNumber(value: 800)], kCGImagePropertyExifLensModel: 5]
        ))
        #expect(camera.make == "Acme")
        #expect(camera.model?.count == CameraMetadata.maxTextLength)
        #expect(camera.lens == nil)
        #expect(camera.exposureSeconds == nil)
        #expect(camera.aperture == nil)
        #expect(camera.iso == 800)
        #expect(CameraMetadata.parse(tiff: nil, exif: nil) == nil)
        #expect(CameraMetadata.parse(tiff: [kCGImagePropertyTIFFMake: "   "], exif: [:]) == nil)
    }

    @Test("Payloads round-trip, old payloads decode as nil, and decoded values are bounded again")
    func payloadCompatibility() throws {
        let meta = DecodedFrameMetadata(
            generationID: 1, format: .jpeg, pixelWidth: 2, pixelHeight: 2, frameCount: 1, fileSizeBytes: 10,
            exifOrientation: .up, frameDurationSeconds: 0.1,
            colorSpace: ColorSpacePayload(canonicalName: nil, iccProfileData: nil),
            declaredPixelFormat: .bgra8,
            camera: CameraMetadata(make: "Acme", model: nil, lens: nil, exposureSeconds: 0.01, aperture: 2, iso: 100)
        )
        let encoded = try JSONEncoder().encode(meta)
        #expect(try JSONDecoder().decode(DecodedFrameMetadata.self, from: encoded).camera == meta.camera)
        var object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object["camera"] = ["make": String(repeating: "x", count: 900), "iso": -5]
        let hostile = try JSONDecoder().decode(DecodedFrameMetadata.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(hostile.camera?.make?.count == CameraMetadata.maxTextLength)
        #expect(hostile.camera?.iso == nil)
        object.removeValue(forKey: "camera")
        #expect(try JSONDecoder().decode(DecodedFrameMetadata.self, from: JSONSerialization.data(withJSONObject: object)).camera == nil)
    }

    @Test("Fields written to a real JPEG are read back through ImageIO properties")
    func realFile() throws {
        let context = try #require(CGContext(data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        let written: [CFString: Any] = [
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Acme", kCGImagePropertyTIFFModel: "Model 1"],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifLensModel: "35mm F2", kCGImagePropertyExifExposureTime: 0.004,
                kCGImagePropertyExifFNumber: 2.8, kCGImagePropertyExifISOSpeedRatings: [400],
            ] as [CFString: Any],
        ]
        CGImageDestinationAddImage(destination, image, written as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        let source = try #require(CGImageSourceCreateWithData(data, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let camera = try #require(CameraMetadata.parse(tiff: props[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
                                                       exif: props[kCGImagePropertyExifDictionary] as? [CFString: Any]))
        #expect(camera.make == "Acme")
        #expect(camera.model == "Model 1")
        #expect(camera.lens == "35mm F2")
        #expect(abs((camera.exposureSeconds ?? 0) - 0.004) < 0.0001)
        #expect(abs((camera.aperture ?? 0) - 2.8) < 0.01)
        #expect(camera.iso == 400)
    }
}
