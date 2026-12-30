import CoreGraphics
import Foundation
import Testing
@testable import ImageViewerCore

@Suite("029 Color Pipeline Core Tests")
struct ColorPipelineCoreTests {
    @Test("DynamicRangeKind accurately distinguishes HDR and wide gamut")
    func dynamicRangeClassification() {
        #expect(!DynamicRangeKind.sdrStandard.isHDR)
        #expect(!DynamicRangeKind.sdrStandard.isWideGamut)

        #expect(!DynamicRangeKind.sdrWideGamut.isHDR)
        #expect(DynamicRangeKind.sdrWideGamut.isWideGamut)

        #expect(DynamicRangeKind.hdrGainMap.isHDR)
        #expect(DynamicRangeKind.hdrGainMap.isWideGamut)

        #expect(DynamicRangeKind.hdrLinearOrTransfer.isHDR)
        #expect(DynamicRangeKind.hdrLinearOrTransfer.isWideGamut)
    }

    @Test("ColorProfileMetadata init(from:) enforces bounds and sanitization on hostile XPC JSON")
    func hostileMetadataJSONSanitization() throws {
        let longHostileName = "/Users/alice/secret\r\n" + String(repeating: "A", count: 200)
        let json: [String: Any] = [
            "displayName": longHostileName,
            "origin": "embedded",
            "dynamicRange": "hdrGainMap",
            "bitsPerComponent": 999,
            "isWideGamut": true,
            "contentHeadroom": 0.5,
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let decoded = try JSONDecoder().decode(ColorProfileMetadata.self, from: data)
        #expect(decoded.displayName.unicodeScalars.count <= 128)
        #expect(!decoded.displayName.contains("\r"))
        #expect(!decoded.displayName.contains("\n"))
        #expect(!decoded.displayName.contains("/Users/alice"))
        #expect(decoded.bitsPerComponent == 32)
        #expect(decoded.contentHeadroom == nil)
        #expect(decoded.dynamicRange == .hdrGainMap)

        let zeroBPCJson = #"{"displayName":"","origin":"untaggedFallbackSRGB","dynamicRange":"sdrStandard","bitsPerComponent":0,"isWideGamut":false}"#.data(using: .utf8)!
        let decodedZero = try JSONDecoder().decode(ColorProfileMetadata.self, from: zeroBPCJson)
        #expect(decodedZero.displayName == "sRGB")
        #expect(decodedZero.bitsPerComponent == 1)
    }

    @Test("ColorProfileMetadata rejects non-finite contentHeadroom and accepts headroom > 1.0")
    func contentHeadroomBounds() {
        let nanMeta = ColorProfileMetadata(
            displayName: "Display P3",
            origin: .embedded,
            dynamicRange: .hdrGainMap,
            bitsPerComponent: 10,
            contentHeadroom: .nan
        )
        #expect(nanMeta.contentHeadroom == nil)

        let infMeta = ColorProfileMetadata(
            displayName: "Display P3",
            origin: .embedded,
            dynamicRange: .hdrLinearOrTransfer,
            bitsPerComponent: 16,
            contentHeadroom: .infinity
        )
        #expect(infMeta.contentHeadroom == nil)

        let validMeta = ColorProfileMetadata(
            displayName: "Display P3",
            origin: .embedded,
            dynamicRange: .hdrGainMap,
            bitsPerComponent: 10,
            contentHeadroom: 2.5
        )
        #expect(validMeta.contentHeadroom == 2.5)
    }

    @Test("HDRDisplayPolicy blocks EDR on wide-gamut SDR even with float surface and HDR screen")
    func hdrPolicyBlocksWideGamutSDR() {
        #expect(!HDRDisplayPolicy.shouldEnableEDR(userEnabled: true, screenMaxEDR: 2.0, isFloatSurface: true, dynamicRange: .sdrStandard))
        #expect(!HDRDisplayPolicy.shouldEnableEDR(userEnabled: true, screenMaxEDR: 2.0, isFloatSurface: true, dynamicRange: .sdrWideGamut))
        #expect(HDRDisplayPolicy.shouldEnableEDR(userEnabled: true, screenMaxEDR: 2.0, isFloatSurface: true, dynamicRange: .hdrGainMap))
        #expect(HDRDisplayPolicy.shouldEnableEDR(userEnabled: true, screenMaxEDR: 2.0, isFloatSurface: true, dynamicRange: .hdrLinearOrTransfer))
    }

    @Test("SurfacePixelFormat.recommended uses stride-aware 512 MB fallback to bgra8 or nil")
    func strideAwareFallback() {
        let limit = ResourceLimits.defaultMaxAnimationStreamBytes
        #expect(SurfacePixelFormat.recommended(isWideGamut: true, isHDR: false, bitsPerComponent: 8, width: 4000, height: 3000, maxBytes: limit) == .rgba16Half)
        #expect(SurfacePixelFormat.recommended(isWideGamut: true, isHDR: false, bitsPerComponent: 10, width: 10_000, height: 10_000, maxBytes: limit) == .bgra8)
        #expect(SurfacePixelFormat.recommended(isWideGamut: true, isHDR: true, bitsPerComponent: 16, width: 16_000, height: 16_000, maxBytes: limit) == nil)
    }

    @Test("ImageIODecoder.ensureColorManaged preserves unnamed custom ICC profiles and tags DeviceRGB as sRGB")
    func ensureColorManagedPreservesCustomICC() throws {
        // Construct a genuinely unnamed calibrated RGB color space with custom primaries & ICC payload (`name == nil`).
        let whitePoint: [CGFloat] = [0.9505, 1.0, 1.0890]
        let blackPoint: [CGFloat] = [0.0, 0.0, 0.0]
        let gamma: [CGFloat] = [2.2, 2.2, 2.2]
        let matrix: [CGFloat] = [
            0.5767, 0.2974, 0.0270,
            0.1856, 0.6273, 0.0707,
            0.1882, 0.0753, 0.9913,
        ]
        let unnamedCustom = try #require(CGColorSpace(
            calibratedRGBWhitePoint: whitePoint,
            blackPoint: blackPoint,
            gamma: gamma,
            matrix: matrix
        ))
        #expect(unnamedCustom.name == nil)
        #expect(unnamedCustom.copyICCData() != nil)

        let customCtx = try #require(CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: unnamedCustom, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let customImage = try #require(customCtx.makeImage())
        let managedCustom = ImageIODecoder.ensureColorManaged(customImage)
        #expect(managedCustom.colorSpace?.copyICCData() != nil)
        #expect(managedCustom.colorSpace?.name != CGColorSpace.sRGB)

        let devRGB = CGColorSpaceCreateDeviceRGB()
        let devCtx = try #require(CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: devRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let devImage = try #require(devCtx.makeImage())
        let managedDev = ImageIODecoder.ensureColorManaged(devImage)
        #expect(managedDev.colorSpace?.name == CGColorSpace.sRGB)
    }

    @Test("ImageIODecoder.applyOrientation preserves extended linear float precision and non-RGB images")
    func applyOrientationPreservesHDRAndNonRGB() throws {
        let extLinP3 = try #require(CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3))
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.floatComponents.rawValue
            | CGBitmapInfo.byteOrder16Little.rawValue
        let hdrCtx = try #require(CGContext(
            data: nil, width: 4, height: 2, bitsPerComponent: 16, bytesPerRow: 0,
            space: extLinP3, bitmapInfo: bitmapInfo
        ))
        let hdrImage = try #require(hdrCtx.makeImage())
        let rotatedHDR = try #require(ImageIODecoder.applyOrientation(hdrImage, orientation: .right))
        #expect(rotatedHDR.width == 2)
        #expect(rotatedHDR.height == 4)
        #expect(rotatedHDR.bitsPerComponent == 16)
        #expect(rotatedHDR.colorSpace?.name == CGColorSpace.extendedLinearDisplayP3)

        let cmyk = try #require(CGColorSpace(name: CGColorSpace.genericCMYK))
        let cmykCtx = try #require(CGContext(
            data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
            space: cmyk, bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        let cmykImage = try #require(cmykCtx.makeImage())
        let rotatedCMYK = try #require(ImageIODecoder.applyOrientation(cmykImage, orientation: .left))
        #expect(rotatedCMYK.width == 2)
        #expect(rotatedCMYK.height == 4)
    }
}
