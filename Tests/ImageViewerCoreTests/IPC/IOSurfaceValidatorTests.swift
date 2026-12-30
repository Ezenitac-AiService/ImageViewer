import CoreGraphics
import CoreVideo
import Foundation
import IOSurface
import Testing
@testable import ImageViewerCore

@Suite("009 IOSurfaceValidator & IPC Model Security Tests")
struct IOSurfaceValidatorTests {
    private func makeSurface(width: Int, height: Int, pixelFormat: OSType, bytesPerElement: Int) -> IOSurface? {
        let props: [IOSurfacePropertyKey: Any] = [
            .width: width,
            .height: height,
            .pixelFormat: pixelFormat,
            .bytesPerElement: bytesPerElement,
        ]
        return IOSurface(properties: props)
    }

    @Test("Accepts valid matching IOSurface for 32BGRA and respects 512 MB / ICC <= 1 MB caps")
    func acceptsValidSurface() throws {
        let surface = try #require(makeSurface(
            width: 64,
            height: 64,
            pixelFormat: kCVPixelFormatType_32BGRA,
            bytesPerElement: 4
        ))
        let colorSpace = ColorSpacePayload(canonicalName: "kCGColorSpaceSRGB", iccProfileData: Data(count: 1024))
        try IOSurfaceValidator.validate(
            surface: surface,
            expectedWidth: 64,
            expectedHeight: 64,
            declaredFormat: .bgra8,
            colorSpace: colorSpace,
            limits: .default
        )
    }

    @Test("Rejects dimension mismatch between metadata and IOSurface kernel properties")
    func rejectsDimensionMismatch() throws {
        let surface = try #require(makeSurface(
            width: 64,
            height: 64,
            pixelFormat: kCVPixelFormatType_32BGRA,
            bytesPerElement: 4
        ))
        #expect(throws: ViewerError.self) {
            try IOSurfaceValidator.validate(
                surface: surface,
                expectedWidth: 128,
                expectedHeight: 64,
                declaredFormat: .bgra8,
                colorSpace: ColorSpacePayload(canonicalName: "kCGColorSpaceSRGB", iccProfileData: nil),
                limits: .default
            )
        }
    }

    @Test("Rejects pixel format mismatch or unallowlisted OSType")
    func rejectsPixelFormatMismatch() throws {
        let surface = try #require(makeSurface(
            width: 32,
            height: 32,
            pixelFormat: kCVPixelFormatType_32BGRA,
            bytesPerElement: 4
        ))
        #expect(throws: ViewerError.self) {
            try IOSurfaceValidator.validate(
                surface: surface,
                expectedWidth: 32,
                expectedHeight: 32,
                declaredFormat: .rgba16Half,
                colorSpace: ColorSpacePayload(canonicalName: "kCGColorSpaceDisplayP3", iccProfileData: nil),
                limits: .default
            )
        }
    }

    @Test("Rejects oversized ICC profile payload (> 1 MB)")
    func rejectsOversizedICC() throws {
        let surface = try #require(makeSurface(
            width: 16,
            height: 16,
            pixelFormat: kCVPixelFormatType_32BGRA,
            bytesPerElement: 4
        ))
        let oversizedICC = Data(count: ColorSpacePayload.maxICCBytes + 1)
        let colorSpace = ColorSpacePayload(canonicalName: "kCGColorSpaceDisplayP3", iccProfileData: oversizedICC)
        #expect(throws: ViewerError.self) {
            try IOSurfaceValidator.validate(
                surface: surface,
                expectedWidth: 16,
                expectedHeight: 16,
                declaredFormat: .bgra8,
                colorSpace: colorSpace,
                limits: .default
            )
        }
    }

    @Test("Adaptive pixel format picks bgra8, rgba16Half, or nil strictly within 512 MB")
    func adaptivePixelFormatSelection() {
        #expect(SurfacePixelFormat.recommended(
            isWideGamut: false,
            bitsPerComponent: 8,
            width: 4000,
            height: 3000,
            maxBytes: ResourceLimits.defaultMaxAnimationStreamBytes
        ) == .bgra8)

        #expect(SurfacePixelFormat.recommended(
            isWideGamut: true,
            bitsPerComponent: 10,
            width: 4000,
            height: 3000,
            maxBytes: ResourceLimits.defaultMaxAnimationStreamBytes
        ) == .rgba16Half)

        // 100 MP wide-gamut (> ~64 MP for 8 B/px) MUST fall back to 4 B/px bgra8 (displayP3) to stay <= 512 MB (`029` FR-004, Q3 Option A).
        #expect(SurfacePixelFormat.recommended(
            isWideGamut: true,
            bitsPerComponent: 10,
            width: 10_000,
            height: 10_000,
            maxBytes: ResourceLimits.defaultMaxAnimationStreamBytes
        ) == .bgra8)

        // 256 MP (> 512 MB even at 4 B/px) MUST return nil so caller fails closed with pixelLimitExceeded.
        #expect(SurfacePixelFormat.recommended(
            isWideGamut: true,
            bitsPerComponent: 10,
            width: 16_000,
            height: 16_000,
            maxBytes: ResourceLimits.defaultMaxAnimationStreamBytes
        ) == nil)
    }

    @Test("HelperHealthState and DecoderBoundaryMetrics store safe non-PII state")
    func healthStateAndMetrics() {
        let state: HelperHealthState = .failed(error: .decodeFailed, failedFileKey: "sample.png")
        if case .failed(let err, let key) = state {
            #expect(err == .decodeFailed)
            #expect(key == "sample.png")
        } else {
            Issue.record("Expected failed state")
        }
        let metrics = DecoderBoundaryMetrics(
            roundTripMilliseconds: 4.2,
            surfaceAllocBytes: 16_384,
            crashRecoveryCount: 1,
            timeoutCount: 0,
            staleResponseDroppedCount: 2
        )
        #expect(metrics.crashRecoveryCount == 1)
        #expect(metrics.staleResponseDroppedCount == 2)
    }

    @Test("DecoderXPCInterface registers IOSurface as NSSecureCoding reply class (T026 / T027)")
    func xpcInterfaceAllowsSecureIOSurface() throws {
        #expect(IOSurface.supportsSecureCoding)
        let interface = DecoderXPCInterface.make()
        let sel = #selector(ImageViewerDecoderXPCProtocol.decodeFrame(generationID:fileHandle:frameIndex:maxPixelCount:maxCompressedBytes:maxOutputBytes:decodeToHDR:reply:))
        let allowed = interface.classes(for: sel, argumentIndex: 0, ofReply: true)
        #expect(allowed.contains { ($0.base as? AnyClass) === IOSurface.self })

        let thumbSel = #selector(ImageViewerDecoderXPCProtocol.decodeThumbnail(generationID:fileHandle:maxPixelSize:maxCompressedBytes:maxOutputBytes:reply:))
        let thumbAllowed = interface.classes(for: thumbSel, argumentIndex: 0, ofReply: true)
        #expect(thumbAllowed.contains { ($0.base as? AnyClass) === IOSurface.self })

        let archSel = #selector(ImageViewerDecoderXPCProtocol.decodeArchiveEntry(generationID:fileHandle:descriptorData:passwordData:frameIndex:maxPixelCount:maxOutputBytes:decodeToHDR:reply:))
        let archAllowed = interface.classes(for: archSel, argumentIndex: 0, ofReply: true)
        #expect(archAllowed.contains { ($0.base as? AnyClass) === IOSurface.self })

        let archThumbSel = #selector(ImageViewerDecoderXPCProtocol.decodeArchiveThumbnail(generationID:fileHandle:descriptorData:passwordData:maxPixelSize:maxOutputBytes:reply:))
        let archThumbAllowed = interface.classes(for: archThumbSel, argumentIndex: 0, ofReply: true)
        #expect(archThumbAllowed.contains { ($0.base as? AnyClass) === IOSurface.self })
    }

    @Test("Grayscale monochrome CGImage converts cleanly into 64-byte aligned RGB IOSurface (T029)")
    func grayscaleConvertsToRGBIOSurface() throws {
        let grayCS = try #require(CGColorSpace(name: CGColorSpace.genericGrayGamma2_2))
        let srgb = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let grayCtx = try #require(CGContext(
            data: nil,
            width: 617,
            height: 96,
            bitsPerComponent: 8,
            bytesPerRow: 617,
            space: grayCS,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        let grayImage = try #require(grayCtx.makeImage())
        #expect(grayImage.colorSpace?.model == .monochrome)

        let rawStride = 617 * 4
        let alignedStride = ((rawStride + 63) / 64) * 64
        #expect(alignedStride % 64 == 0)

        let surface = try #require(IOSurface(properties: [
            .width: 617,
            .height: 96,
            .pixelFormat: kCVPixelFormatType_32BGRA,
            .bytesPerElement: 4,
            .bytesPerRow: alignedStride,
        ]))
        IOSurfaceLock(surface, [], nil)
        defer { IOSurfaceUnlock(surface, [], nil) }
        let targetCS: CGColorSpace = (grayImage.colorSpace?.model == .rgb) ? grayImage.colorSpace! : srgb
        let rgbCtx = try #require(CGContext(
            data: IOSurfaceGetBaseAddress(surface),
            width: 617,
            height: 96,
            bitsPerComponent: 8,
            bytesPerRow: IOSurfaceGetBytesPerRow(surface),
            space: targetCS,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ))
        rgbCtx.draw(grayImage, in: CGRect(x: 0, y: 0, width: 617, height: 96))
        try IOSurfaceValidator.validate(
            surface: surface,
            expectedWidth: 617,
            expectedHeight: 96,
            declaredFormat: .bgra8,
            colorSpace: ColorSpacePayload(canonicalName: srgb.name.map { $0 as String }, iccProfileData: nil),
            limits: .default
        )
    }
}
