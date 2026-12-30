import CoreGraphics
import Foundation
import IOSurface
import Metal
import MetalKit
import Testing
@testable import ImageViewerCore
@testable import ImageViewerDecoderService
@testable import ImageViewerMacApp

@Suite("029 Color Pipeline Integration Tests (US1 & US2)")
struct ColorPipelineIntegrationTests {
    private func decode(_ data: Data, frameIndex: Int = 0, decodeToHDR: Bool = true) throws -> (IOSurface, DecodedFrameMetadata) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-color-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("fixture.bin")
        try data.write(to: file)
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }

        let limits = ResourceLimits.default
        var outSurface: IOSurface?
        var outData: Data?
        var outError: NSNumber?
        IsolatedImageDecoder().decodeFrame(
            generationID: 1,
            fileHandle: handle,
            frameIndex: frameIndex,
            maxPixelCount: limits.maxPixelCount,
            maxCompressedBytes: limits.maxCompressedFileBytes,
            maxOutputBytes: limits.maxAnimationStreamBytes,
            decodeToHDR: decodeToHDR
        ) { surface, metadata, errorCode in
            outSurface = surface
            outData = metadata
            outError = errorCode
        }
        if let code = outError?.intValue, let err = ViewerError(rawValue: code) {
            throw err
        }
        let surface = try #require(outSurface)
        let metaData = try #require(outData)
        let metadata = try JSONDecoder().decode(DecodedFrameMetadata.self, from: metaData)
        return (surface, metadata)
    }

    private func inspect(_ data: Data) throws -> DecodedFrameMetadata {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-inspect-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("fixture.bin")
        try data.write(to: file)
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }

        let limits = ResourceLimits.default
        var outData: Data?
        var outError: NSNumber?
        IsolatedImageDecoder().inspectMetadata(
            generationID: 1,
            fileHandle: handle,
            maxPixelCount: limits.maxPixelCount,
            maxCompressedBytes: limits.maxCompressedFileBytes
        ) { metadata, errorCode in
            outData = metadata
            outError = errorCode
        }
        if let code = outError?.intValue, let err = ViewerError(rawValue: code) {
            throw err
        }
        let metaData = try #require(outData)
        return try JSONDecoder().decode(DecodedFrameMetadata.self, from: metaData)
    }

    private func sampleRGBA8(from surface: IOSurfaceRef, metadata: DecodedFrameMetadata, in targetSpace: CGColorSpace) throws -> [UInt8] {
        let frame = IsolatedDecodedFrame(surface: surface, metadata: metadata)
        let cg = try #require(CanvasHostNSView.copyCGImage(from: frame))
        var px = [UInt8](repeating: 0, count: 4)
        let ctx = try #require(CGContext(
            data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: targetSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return px
    }

    // MARK: - US1: Wide-Gamut SDR Color Fidelity & Fail-Closed Security

    @Test("Wide-gamut SDR profiles preserve pixel accuracy within 1% and use canonical extendedLinearDisplayP3 with iccProfileData == nil")
    func wideGamutSDRRoundTrip() throws {
        let cases: [(String, CGColorSpace)] = [
            ("Display P3", ColorFixtureBuilder.displayP3),
            ("Adobe RGB", ColorFixtureBuilder.adobeRGB),
            ("ProPhoto RGB", ColorFixtureBuilder.proPhotoRGB),
            ("Rec. 2020", ColorFixtureBuilder.rec2020),
        ]
        for (label, space) in cases {
            let png = try #require(ColorFixtureBuilder.makeSolidPNG(components: [0.2, 0.8, 0.4, 1.0], colorSpace: space))
            let (surface, meta) = try decode(png)
            #expect(meta.declaredPixelFormat == .rgba16Half, "\(label) should use rgba16Half")
            #expect(meta.colorSpace.canonicalName == CGColorSpace.extendedLinearDisplayP3 as String, "\(label) should use canonical extendedLinearDisplayP3")
            #expect(meta.colorSpace.iccProfileData == nil, "\(label) canonical surface must clear iccProfileData")
            let profile = try #require(meta.colorProfile)
            #expect(profile.dynamicRange == .sdrWideGamut, "\(label) must be classified as sdrWideGamut (never HDR)")
            #expect(!profile.dynamicRange.isHDR)

            let out = try sampleRGBA8(from: surface as IOSurfaceRef, metadata: meta, in: space)
            let expected: [Int] = [51, 204, 102, 255]
            let maxDiff = zip(out, expected).map { abs(Int($0) - $1) }.max() ?? 255
            #expect(maxDiff <= 3, "\(label) round-trip exceeded 1% tolerance: got \(out), expected \(expected)")
        }
    }

    @Test("Custom unnamed ICC profile is preserved and not stripped to sRGB")
    func customUnnamedICCPreserved() throws {
        let customSpace = try #require(ColorFixtureBuilder.makeCustomUnnamedRGBColorSpace())
        let png = try #require(ColorFixtureBuilder.makeSolidPNG(components: [0.2, 0.8, 0.4, 1.0], colorSpace: customSpace))
        let (_, meta) = try decode(png)
        let profile = try #require(meta.colorProfile)
        #expect(profile.isWideGamut)
        #expect(profile.origin == .embedded)
        #expect(profile.dynamicRange == .sdrWideGamut)
    }

    @Test("Untagged RGB PNG falls back to sRGB without wide-gamut oversaturation")
    func untaggedFallsBackToSRGB() throws {
        let png = try #require(ColorFixtureBuilder.makeSolidPNG(components: [0.8, 0.2, 0.2, 1.0], colorSpace: nil))
        let (_, meta) = try decode(png)
        #expect(meta.colorSpace.canonicalName == CGColorSpace.sRGB as String)
        let profile = try #require(meta.colorProfile)
        #expect(profile.origin == .untaggedFallbackSRGB)
        #expect(profile.dynamicRange == .sdrStandard)
    }

    @Test("CMYK TIFF and calibrated Grayscale PNG convert cleanly into wide-gamut canonical surface")
    func nonRGBConversion() throws {
        let cmyk = try #require(ColorFixtureBuilder.makeCMYKTIFF())
        let (cmykSurface, cmykMeta) = try decode(cmyk)
        #expect(cmykMeta.colorProfile?.origin == .convertedFromNonRGB)
        #expect(cmykMeta.declaredPixelFormat == .rgba16Half)
        #expect(CanvasHostNSView.copyCGImage(from: IsolatedDecodedFrame(surface: cmykSurface as IOSurfaceRef, metadata: cmykMeta)) != nil)

        let gray = try #require(ColorFixtureBuilder.makeCalibratedGrayPNG())
        let (graySurface, grayMeta) = try decode(gray)
        #expect(grayMeta.colorProfile?.origin == .convertedFromNonRGB)
        #expect(CanvasHostNSView.copyCGImage(from: IsolatedDecodedFrame(surface: graySurface as IOSurfaceRef, metadata: grayMeta)) != nil)
    }

    @Test("EXIF-rotated wide-gamut PNG preserves wide gamut and swaps dimensions")
    func exifRotatedWideGamut() throws {
        let png = try #require(ColorFixtureBuilder.makeSolidPNG(width: 16, height: 8, components: [0.2, 0.7, 0.3, 1.0], colorSpace: ColorFixtureBuilder.displayP3, orientation: 6))
        let (_, meta) = try decode(png)
        #expect(meta.pixelWidth == 8)
        #expect(meta.pixelHeight == 16)
        #expect(meta.declaredPixelFormat == .rgba16Half)
        #expect(meta.colorProfile?.dynamicRange == .sdrWideGamut)
    }

    @Test("inspectMetadata populates validated ColorProfileMetadata for standalone Show Info")
    func inspectMetadataPopulatesColorProfile() throws {
        let p3 = try #require(ColorFixtureBuilder.makeSolidPNG(components: [0.9, 0.1, 0.1, 1.0], colorSpace: ColorFixtureBuilder.displayP3))
        let p3Meta = try inspect(p3)
        let p3Profile = try #require(p3Meta.colorProfile)
        #expect(p3Profile.isWideGamut)
        #expect(p3Profile.dynamicRange == .sdrWideGamut)

        let gainMap = try #require(ColorFixtureBuilder.makeGainMapHDRJPEG())
        let hdrMeta = try inspect(gainMap)
        let hdrProfile = try #require(hdrMeta.colorProfile)
        #expect(hdrProfile.dynamicRange == .hdrGainMap)
    }

    @Test("Corrupt or oversized ICC chunks fail closed safely without crashing")
    func corruptAndOversizedICCFailClosed() throws {
        let corrupt = try #require(ColorFixtureBuilder.makePNGWithRawICCPChunk(payload: Data([0xDE, 0xAD, 0xBE, 0xEF])))
        if let (_, meta) = try? decode(corrupt) {
            #expect(meta.colorSpace.iccProfileData == nil)
            #expect(meta.colorProfile != nil)
        }

        let oversized = try #require(ColorFixtureBuilder.makePNGWithRawICCPChunk(payload: Data(count: ColorSpacePayload.maxICCBytes + 1024)))
        if let (_, meta) = try? decode(oversized) {
            #expect(meta.colorSpace.iccProfileData == nil)
            #expect(meta.colorSpace.isWithinBounds)
        }
    }

    // MARK: - US2: Gain-Map HDR & Linear HDR Classification and Tone-Mapping

    @Test("Gain-map HDR JPEG decodes to HDR headroom when decodeToHDR is true and SDR base when false")
    func gainMapHDRAndSDRBaseDecode() throws {
        let jpg = try #require(ColorFixtureBuilder.makeGainMapHDRJPEG())
        let (_, hdrMeta) = try decode(jpg, decodeToHDR: true)
        #expect(hdrMeta.colorProfile?.dynamicRange == .hdrGainMap)
        #expect((hdrMeta.colorProfile?.contentHeadroom ?? 1.0) > 1.0)
        #expect(hdrMeta.declaredPixelFormat == .rgba16Half)
        #expect(hdrMeta.colorSpace.canonicalName == CGColorSpace.extendedLinearDisplayP3 as String)

        let (_, sdrMeta) = try decode(jpg, decodeToHDR: false)
        // Retains `.hdrGainMap` classification so HDR toggle knows to re-decode when turned back ON.
        #expect(sdrMeta.colorProfile?.dynamicRange == .hdrGainMap)
        #expect(sdrMeta.colorSpace.iccProfileData == nil)
    }

    @Test("OpenEXR linear HDR classifies as hdrLinearOrTransfer")
    func openEXRLinearHDR() throws {
        let exr = try #require(ColorFixtureBuilder.makeOpenEXRHDR())
        let (_, meta) = try decode(exr, decodeToHDR: true)
        #expect(meta.colorProfile?.dynamicRange == .hdrLinearOrTransfer)
        #expect(meta.declaredPixelFormat == .rgba16Half)
        #expect(meta.colorSpace.canonicalName == CGColorSpace.extendedLinearDisplayP3 as String)
    }

    @Test("Animated GIF frames support decodeToHDR parameter cleanly")
    func animatedFrameDecodeToHDR() throws {
        let gif = try #require(ColorFixtureBuilder.makeTwoFrameGIF())
        let (_, meta0) = try decode(gif, frameIndex: 0, decodeToHDR: false)
        let (_, meta1) = try decode(gif, frameIndex: 1, decodeToHDR: true)
        #expect(meta0.frameCount == 2)
        #expect(meta1.frameCount == 2)
        #expect(meta0.colorProfile != nil)
    }

    @MainActor
    @Test("MetalImageRenderer keeps EDR off for wide-gamut SDR and never leaks HDR boost")
    func metalRendererDisablesEDRForWideGamutSDR() throws {
        guard let renderer = MetalImageRenderer.makeSystemDefault() else { return }
        let mtkView = MTKView(frame: NSRect(x: 0, y: 0, width: 64, height: 64), device: renderer.device)
        MetalImageRenderer.configure(mtkView: mtkView, device: renderer.device)
        renderer.hdrDisplayEnabled = true

        let p3 = try #require(ColorFixtureBuilder.makeSolidPNG(components: [0.3, 0.7, 0.4, 1.0], colorSpace: ColorFixtureBuilder.displayP3))
        let (surface, meta) = try decode(p3)
        let ok = renderer.update(
            surface: surface as IOSurfaceRef,
            colorSpace: meta.colorSpace,
            pixelFormat: meta.declaredPixelFormat,
            transform: ViewTransform(),
            in: mtkView,
            dynamicRange: meta.colorProfile?.dynamicRange ?? .sdrWideGamut
        )
        #expect(ok)
        #expect(renderer.currentDynamicRange == .sdrWideGamut)
        if let layer = mtkView.layer as? CAMetalLayer {
            #expect(!layer.wantsExtendedDynamicRangeContent)
            #expect(layer.colorspace?.name == CGColorSpace.extendedLinearDisplayP3)
        }
    }
}
