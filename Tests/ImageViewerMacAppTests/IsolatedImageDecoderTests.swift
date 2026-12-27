import CoreGraphics
import Foundation
import IOSurface
import ImageIO
import ImageViewerCore
import Testing

@testable import ImageViewerDecoderService

/// What the helper answers for a picture file. Only the helper parses pictures (Constitution VII, `019` T193).
@Suite("Decoding in the isolated helper")
struct IsolatedImageDecoderTests {
    private let limits = ResourceLimits.default

    private func withFile(_ data: Data, _ body: (FileHandle) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("iv-helper-\(UUID().uuidString).png")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try body(handle)
    }

    private func png(width: Int, height: Int) throws -> Data {
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// The answers come before the calls return.
    private func inspect(_ handle: FileHandle, maxPixelCount: Int64? = nil) -> (metadata: DecodedFrameMetadata?, error: ViewerError?) {
        var answer: (DecodedFrameMetadata?, ViewerError?) = (nil, nil)
        IsolatedImageDecoder().inspectMetadata(
            generationID: 7, fileHandle: handle, maxPixelCount: maxPixelCount ?? limits.maxPixelCount, maxCompressedBytes: limits.maxCompressedFileBytes
        ) { data, code in
            answer = (data.flatMap { try? JSONDecoder().decode(DecodedFrameMetadata.self, from: $0) }, code.flatMap { ViewerError(rawValue: $0.intValue) })
        }
        return answer
    }

    private func decode(_ handle: FileHandle) -> (surface: IOSurface?, metadata: DecodedFrameMetadata?, error: ViewerError?) {
        var answer: (IOSurface?, DecodedFrameMetadata?, ViewerError?) = (nil, nil, nil)
        IsolatedImageDecoder().decodeFrame(
            generationID: 7, fileHandle: handle, frameIndex: 0, maxPixelCount: limits.maxPixelCount,
            maxCompressedBytes: limits.maxCompressedFileBytes, maxOutputBytes: limits.maxAnimationStreamBytes
        ) { surface, data, code in
            answer = (
                surface, data.flatMap { try? JSONDecoder().decode(DecodedFrameMetadata.self, from: $0) },
                code.flatMap { ViewerError(rawValue: $0.intValue) }
            )
        }
        return answer
    }

    @Test("A real PNG gets its format, its size, and one frame with the fallback duration")
    func realPNG() throws {
        try withFile(try png(width: 64, height: 48)) { handle in
            let metadata = try #require(inspect(handle).metadata)
            #expect(metadata.format == .png && metadata.pixelWidth == 64 && metadata.pixelHeight == 48 && metadata.frameCount == 1)

            let frame = decode(handle)
            let surface = try #require(frame.surface)
            #expect(IOSurfaceGetWidth(surface) == 64 && IOSurfaceGetHeight(surface) == 48)
            #expect(frame.metadata?.frameDurationSeconds == 0.1)
        }
    }

    @Test("An SVG that is called .png is refused before ImageIO reads it")
    func disguisedSVG() throws {
        try withFile(Data("<svg xmlns='http://www.w3.org/2000/svg'><rect width='10' height='10'/></svg>".utf8)) { handle in
            let inspected = inspect(handle)
            #expect(inspected.metadata == nil && inspected.error == .spoofedOrScriptablePayload)
            let decoded = decode(handle)
            #expect(decoded.surface == nil && decoded.metadata == nil && decoded.error == .spoofedOrScriptablePayload)
        }
    }

    @Test("A picture with more pixels than allowed is refused")
    func tooManyPixels() throws {
        // The smallest limit that can be set.
        let limit = ResourceLimits.minPixelCount
        try withFile(try png(width: 4_000, height: 2_500)) { #expect(inspect($0, maxPixelCount: limit).metadata?.pixelHeight == 2_500) }
        try withFile(try png(width: 4_000, height: 2_501)) { handle in
            let refused = inspect(handle, maxPixelCount: limit)
            #expect(refused.metadata == nil && refused.error == .pixelLimitExceeded)
        }
    }
}
