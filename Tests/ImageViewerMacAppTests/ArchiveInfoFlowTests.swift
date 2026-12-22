import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import ImageViewerCore
@testable import ImageViewerDecoderService
@testable import ImageViewerMacApp

/// Runs the real helper code in-process for one archive entry (`018` T088). Production always goes
/// through `LiveNSXPCTransport`; everything else keeps `InProcessArchiveTransport` behavior.
private final class RealDecoderTransport: DecoderXPCTransport, @unchecked Sendable {
    private let base = InProcessArchiveTransport()
    private let decoder = IsolatedImageDecoder()

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
        throw ViewerError.helperUnavailable
    }
    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }
    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }
    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
        try await base.indexArchive(generationID: generationID, fileHandle: fileHandle, maxEntries: maxEntries, sortMode: sortMode)
    }
    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }
    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        let encoded = try JSONEncoder().encode(descriptor)
        return try await withCheckedThrowingContinuation { continuation in
            decoder.decodeArchiveEntry(
                generationID: generationID, fileHandle: fileHandle, descriptorData: encoded, passwordData: passwordData,
                maxPixelCount: limits.maxPixelCount, maxOutputBytes: limits.maxAnimationStreamBytes
            ) { surface, data, _ in
                guard let surface, let data, let metadata = try? JSONDecoder().decode(DecodedFrameMetadata.self, from: data) else {
                    continuation.resume(throwing: ViewerError.decodeFailed)
                    return
                }
                continuation.resume(returning: IsolatedDecodedFrame(surface: surface, metadata: metadata))
            }
        }
    }
    func invalidate() async {}
}

@Suite("018 Show Info for an image inside an archive (T088, contract C9)", .serialized)
@MainActor
struct ArchiveInfoFlowTests {
    private func jpeg(tiff: [CFString: Any], exif: [CFString: Any]) throws -> Data {
        let context = try #require(CGContext(data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), [
            kCGImagePropertyTIFFDictionary: tiff, kCGImagePropertyExifDictionary: exif,
        ] as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func openArchive(with image: Data) async throws -> (URL, MacViewerModel) {
        let root = try GalleryFixtureBuilder.makeTempRoot("iv-018-archive-info")
        let file = root.appendingPathComponent("photo.jpg")
        try image.write(to: file)
        let zip = root.appendingPathComponent("book.cbz")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-q", "-j", zip.path, file.path]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        let model = MacViewerModel(
            settingsStore: SettingsStore(fileURL: root.appendingPathComponent("settings.json")),
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { RealDecoderTransport() })
        )
        await model.loadArchive(url: zip, acquireSecurityScope: false, authorizedRoot: nil)
        model.viewMode = .browser
        return (root, model)
    }

    @Test("One archive image shows dimensions, capture date, and camera fields; missing fields are omitted")
    func fields() async throws {
        let (root, model) = try await openArchive(with: jpeg(
            tiff: [kCGImagePropertyTIFFMake: "Acme", kCGImagePropertyTIFFModel: "Model 1"],
            exif: [kCGImagePropertyExifFNumber: 2.8, kCGImagePropertyExifDateTimeOriginal: "2026:05:01 10:07:00"]
        ))
        defer { try? FileManager.default.removeItem(at: root) }
        let items = model.browserItems
        try #require(items.count == 1)
        model.showInfo(for: items)
        #expect(await waitUntil(timeout: .seconds(3)) { model.selectionInfo?.single != nil })
        let info = try #require(model.selectionInfo)
        #expect(info.single?.pixelWidth == 8)
        #expect(info.single?.pixelHeight == 6)
        #expect(info.singleCaptureDate == ExifCaptureDate.parse("2026:05:01 10:07:00"))
        #expect(info.singleCamera?.make == "Acme")
        #expect(info.singleCamera?.aperture == 2.8)
        #expect(info.singleCamera?.lens == nil)
        #expect(info.archiveCompressedBytes != nil)
    }

    @Test("Hostile EXIF in an archive entry is bounded or omitted")
    func hostile() async throws {
        let (root, model) = try await openArchive(with: jpeg(
            tiff: [kCGImagePropertyTIFFMake: "Ac\u{1B}[31m\nme", kCGImagePropertyTIFFModel: String(repeating: "m", count: 5_000)],
            exif: [kCGImagePropertyExifISOSpeedRatings: [0], kCGImagePropertyExifExposureTime: 9_000_000.0,
                   kCGImagePropertyExifDateTimeOriginal: "9999:99:99 99:99:99"]
        ))
        defer { try? FileManager.default.removeItem(at: root) }
        model.showInfo(for: model.browserItems)
        #expect(await waitUntil(timeout: .seconds(3)) { model.selectionInfo?.single != nil })
        let camera = try #require(model.selectionInfo?.singleCamera)
        #expect(camera.make == "Ac[31mme")
        #expect(camera.model?.count == CameraMetadata.maxTextLength)
        #expect(camera.iso == nil)
        #expect(camera.exposureSeconds == nil)
        #expect(model.selectionInfo?.singleCaptureDate == nil)
    }
}
