import CoreGraphics
import Foundation
import IOSurface
import ImageIO
import ImageViewerCore
import Testing

@testable import ImageViewerDecoderService
@testable import ImageViewerMacApp

/// What the helper answers for a picture file. Only the helper parses pictures (Constitution VII, `019` T193).
@Suite("Decoding in the isolated helper")
struct IsolatedImageDecoderTests {
    private let limits = ResourceLimits.default

    /// The app and the helper allow only their picture formats before they start. The tests do it too, once in the process of this target.
    init() {
        #expect(MacStartupAllowlist.enforce() == noErr)
    }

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

    /// Every request that reads a picture, from a file or from an entry of an archive.
    enum Request: CaseIterable {
        case metadata, frame, thumbnail, text, codes
        case archiveEntry, archiveThumbnail, archiveText, archiveCodes
    }

    @Test("An SVG that is called .png is refused as a disguised file", arguments: Request.allCases)
    func disguisedSVG(request: Request) throws {
        let svg = Data("<svg xmlns='http://www.w3.org/2000/svg'><rect width='10' height='10'/></svg>".utf8)
        let isInArchive = [.archiveEntry, .archiveThumbnail, .archiveText, .archiveCodes].contains(request)
        try withFile(isInArchive ? GalleryFixtureBuilder.zip(entries: [("evil.png", svg)]) : svg) { handle in
            let entry = isInArchive
                ? try JSONEncoder().encode(ZipArchiveReader.indexArchive(fileHandle: handle, maxEntries: 10, sortMode: .windowsCompatible).entries[0]) : nil
            // The refusal comes before the call returns.
            var answers: [(hasContent: Bool, code: Int?)] = []
            let picture: (IOSurface?, Data?, NSNumber?) -> Void = { answers.append(($0 != nil || $1 != nil, $2?.intValue)) }
            let data: (Data?, NSNumber?) -> Void = { answers.append(($0 != nil, $1?.intValue)) }
            let (decoder, pixels, bytes, output) = (IsolatedImageDecoder(), limits.maxPixelCount, limits.maxCompressedFileBytes, limits.maxAnimationStreamBytes)
            switch request {
            case .metadata:
                decoder.inspectMetadata(generationID: 7, fileHandle: handle, maxPixelCount: pixels, maxCompressedBytes: bytes, reply: data)
            case .frame:
                decoder.decodeFrame(
                    generationID: 7, fileHandle: handle, frameIndex: 0, maxPixelCount: pixels, maxCompressedBytes: bytes, maxOutputBytes: output, reply: picture)
            case .thumbnail:
                decoder.decodeThumbnail(
                    generationID: 7, fileHandle: handle, maxPixelSize: 180, maxCompressedBytes: bytes, maxOutputBytes: output, reply: picture)
            case .archiveEntry:
                decoder.decodeArchiveEntry(
                    generationID: 7, fileHandle: handle, descriptorData: try #require(entry), passwordData: nil, frameIndex: 0,
                    maxPixelCount: pixels, maxOutputBytes: output, reply: picture)
            case .archiveThumbnail:
                decoder.decodeArchiveThumbnail(
                    generationID: 7, fileHandle: handle, descriptorData: try #require(entry), passwordData: nil, maxPixelSize: 180,
                    maxOutputBytes: output, reply: picture)
            case .text, .archiveText:
                decoder.recognizeText(
                    generationID: 7, fileHandle: handle, frameIndex: 0, descriptorData: entry, passwordData: nil,
                    maxPixelCount: pixels, maxCompressedBytes: bytes, reply: data)
            case .codes, .archiveCodes:
                decoder.readQRCodes(
                    generationID: 7, fileHandle: handle, frameIndex: 0, descriptorData: entry, passwordData: nil,
                    maxPixelCount: pixels, maxCompressedBytes: bytes, reply: data)
            }
            #expect(answers.count == 1 && answers.first?.hasContent == false)
            #expect(answers.first?.code == ViewerError.spoofedOrScriptablePayload.rawValue)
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

    @Test("A FileHandle read error returns fileReadFailed while damaged bytes stay decodeFailed (T057)", arguments: RequestWithIndex.allCases)
    func fileHandleReadErrorReturnsFileReadFailed(request: RequestWithIndex) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("iv-read-err-\(UUID().uuidString).png")
        try Data("not-a-valid-image".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let handle = try FileHandle(forReadingFrom: url)
        try handle.close()

        let entry = try JSONEncoder().encode(
            ArchiveEntryDescriptor(
                id: "a.png",
                displayName: "a.png",
                localHeaderOffset: 0,
                compressedSize: 10,
                uncompressedSize: 10,
                compressionMethod: 0,
                generalPurposeFlags: 0,
                crc32: 0
            )
        )
        var answers: [(hasContent: Bool, code: Int?)] = []
        let picture: (IOSurface?, Data?, NSNumber?) -> Void = { answers.append(($0 != nil || $1 != nil, $2?.intValue)) }
        let data: (Data?, NSNumber?) -> Void = { answers.append(($0 != nil, $1?.intValue)) }
        let (decoder, pixels, bytes, output) = (IsolatedImageDecoder(), limits.maxPixelCount, limits.maxCompressedFileBytes, limits.maxAnimationStreamBytes)

        switch request {
        case .metadata:
            decoder.inspectMetadata(generationID: 7, fileHandle: handle, maxPixelCount: pixels, maxCompressedBytes: bytes, reply: data)
        case .frame:
            decoder.decodeFrame(generationID: 7, fileHandle: handle, frameIndex: 0, maxPixelCount: pixels, maxCompressedBytes: bytes, maxOutputBytes: output, reply: picture)
        case .thumbnail:
            decoder.decodeThumbnail(generationID: 7, fileHandle: handle, maxPixelSize: 180, maxCompressedBytes: bytes, maxOutputBytes: output, reply: picture)
        case .archiveIndex:
            decoder.indexArchive(generationID: 7, fileHandle: handle, maxEntries: 10, sortModeRaw: NaturalSortMode.windowsCompatible.rawValue, reply: data)
        case .archiveEntry:
            decoder.decodeArchiveEntry(generationID: 7, fileHandle: handle, descriptorData: entry, passwordData: nil, frameIndex: 0, maxPixelCount: pixels, maxOutputBytes: output, reply: picture)
        case .archiveThumbnail:
            decoder.decodeArchiveThumbnail(generationID: 7, fileHandle: handle, descriptorData: entry, passwordData: nil, maxPixelSize: 180, maxOutputBytes: output, reply: picture)
        case .text:
            decoder.recognizeText(generationID: 7, fileHandle: handle, frameIndex: 0, descriptorData: nil, passwordData: nil, maxPixelCount: pixels, maxCompressedBytes: bytes, reply: data)
        case .archiveText:
            decoder.recognizeText(generationID: 7, fileHandle: handle, frameIndex: 0, descriptorData: entry, passwordData: nil, maxPixelCount: pixels, maxCompressedBytes: bytes, reply: data)
        case .codes:
            decoder.readQRCodes(generationID: 7, fileHandle: handle, frameIndex: 0, descriptorData: nil, passwordData: nil, maxPixelCount: pixels, maxCompressedBytes: bytes, reply: data)
        case .archiveCodes:
            decoder.readQRCodes(generationID: 7, fileHandle: handle, frameIndex: 0, descriptorData: entry, passwordData: nil, maxPixelCount: pixels, maxCompressedBytes: bytes, reply: data)
        }
        #expect(answers.count == 1 && answers.first?.hasContent == false)
        #expect(answers.first?.code == ViewerError.fileReadFailed.rawValue)
    }

    enum RequestWithIndex: CaseIterable {
        case metadata, frame, thumbnail, archiveIndex, text, codes
        case archiveEntry, archiveThumbnail, archiveText, archiveCodes
    }

    @Test("Damaged PNG bytes stay decodeFailed (T057)")
    func damagedPNGStaysDecodeFailed() throws {
        // Valid PNG signature followed by garbage.
        let damaged = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01, 0x02, 0x03])
        try withFile(damaged) { handle in
            #expect(decode(handle).error == .decodeFailed)
        }
        // Valid PNG with truncated IHDR/payload is rejected during decode as decodeFailed.
        let truncated = try png(width: 8, height: 8).prefix(20)
        try withFile(Data(truncated)) { handle in
            #expect(decode(handle).error == .decodeFailed)
        }
    }

    @Test("endRecognitions replies after running recognitions return and replies immediately when idle (T025)")
    func endRecognitionsRepliesAfterReturning() async throws {
        let decoder = IsolatedImageDecoder()
        // When idle, endRecognitions replies immediately.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            decoder.endRecognitions {
                continuation.resume()
            }
        }

        // Start a recognition on a real PNG, then call endRecognitions and verify both complete cleanly.
        let data = try png(width: 64, height: 48)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("iv-endrec-\(UUID().uuidString).png")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let events = NSLock()
        var recognitionReturned = false
        var endReturnedAfterRecognition = false

        decoder.recognizeText(
            generationID: 11,
            fileHandle: handle,
            frameIndex: 0,
            descriptorData: nil,
            passwordData: nil,
            maxPixelCount: limits.maxPixelCount,
            maxCompressedBytes: limits.maxCompressedFileBytes
        ) { _, _ in
            events.withLock { recognitionReturned = true }
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            decoder.endRecognitions {
                events.withLock {
                    endReturnedAfterRecognition = recognitionReturned
                }
                continuation.resume()
            }
        }
        #expect(events.withLock { endReturnedAfterRecognition })
    }
}
