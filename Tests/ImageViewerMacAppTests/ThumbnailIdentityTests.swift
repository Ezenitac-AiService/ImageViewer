import AppKit
import Foundation
import ImageIO
import Testing
@testable import ImageViewerCore
@testable import ImageViewerDecoderService
@testable import ImageViewerMacApp

/// Runs the real helper code in-process for thumbnails. Production always uses `LiveNSXPCTransport`.
private final class RealThumbnailTransport: DecoderXPCTransport, @unchecked Sendable {
    private let base = InProcessArchiveTransport()
    private let decoder = IsolatedImageDecoder()

    private static func resume(_ continuation: CheckedContinuation<IsolatedDecodedFrame, Error>, _ surface: IOSurface?, _ data: Data?) {
        guard let surface, let data, let metadata = try? JSONDecoder().decode(DecodedFrameMetadata.self, from: data) else {
            continuation.resume(throwing: ViewerError.decodeFailed)
            return
        }
        continuation.resume(returning: IsolatedDecodedFrame(surface: surface, metadata: metadata))
    }

    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        try await withCheckedThrowingContinuation { continuation in
            decoder.decodeThumbnail(
                generationID: generationID, fileHandle: fileHandle, maxPixelSize: maxPixelSize,
                maxCompressedBytes: limits.maxCompressedFileBytes, maxOutputBytes: limits.maxAnimationStreamBytes
            ) { surface, data, _ in Self.resume(continuation, surface, data) }
        }
    }

    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        let encoded = try JSONEncoder().encode(descriptor)
        return try await withCheckedThrowingContinuation { continuation in
            decoder.decodeArchiveThumbnail(
                generationID: generationID, fileHandle: fileHandle, descriptorData: encoded, passwordData: passwordData,
                maxPixelSize: maxPixelSize, maxOutputBytes: limits.maxAnimationStreamBytes
            ) { surface, data, _ in Self.resume(continuation, surface, data) }
        }
    }

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
        throw ViewerError.helperUnavailable
    }
    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }
    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
        try await base.indexArchive(generationID: generationID, fileHandle: fileHandle, maxEntries: maxEntries, sortMode: sortMode)
    }
    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }
    func invalidate() async {}
}

@Suite("Thumbnails of files with equal names", .serialized)
@MainActor
struct ThumbnailIdentityTests {
    private let client = IsolatedDecoderClient(transportFactory: { RealThumbnailTransport() })
    private let red = (255, 0, 0), blue = (0, 0, 255)

    private func png(_ color: (Int, Int, Int)) throws -> Data {
        let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(srgbRed: CGFloat(color.0) / 255, green: CGFloat(color.1) / 255, blue: CGFloat(color.2) / 255, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// Requests the thumbnail as a card does, and returns "red", "blue", or what else is shown.
    private func shownColor(_ entry: ImageEntry, in coordinator: ThumbnailCoordinator, _ profile: ThumbnailCacheProfile) async throws -> String {
        coordinator.requestThumbnail(for: entry, pixelSize: 160, profile: profile)
        #expect(await waitUntil { [.ready, .failedPlaceholder].contains(coordinator.states[entry.id]) })
        guard let image = coordinator.images[entry.id],
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let color = NSBitmapImageRep(cgImage: cg).colorAt(x: 0, y: 0) else { return "none" }
        if color.redComponent > 0.8, color.blueComponent < 0.2 { return "red" }
        if color.blueComponent > 0.8, color.redComponent < 0.2 { return "blue" }
        return "\(color)"
    }

    private func subfolderEntries(_ root: URL) throws -> [String: ImageEntry] {
        for (folder, color) in [("A", red), ("B", blue)] {
            try png(color).write(to: GalleryFixtureBuilder.makeFolder(folder, in: root).appendingPathComponent("pic.png"))
        }
        let entries = try DirectoryEnumerator().enumerateImages(in: root, sortMode: .windowsCompatible, recursive: true)
        return Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    }

    @Test("Listed subfolders: every file shows its own picture", arguments: [ThumbnailCacheProfile.browser, .strip])
    func subfolders(profile: ThumbnailCacheProfile) async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot("iv-thumb-identity")
        defer { try? FileManager.default.removeItem(at: root) }
        let entries = try subfolderEntries(root)
        let coordinator = ThumbnailCoordinator(client: client)
        #expect(try await shownColor(#require(entries["A/pic.png"]), in: coordinator, profile) == "red")
        #expect(try await shownColor(#require(entries["B/pic.png"]), in: coordinator, profile) == "blue")
        #expect(try await shownColor(#require(entries["A/pic.png"]), in: coordinator, profile) == "red")
    }

    @Test("A file in a subfolder that gets the name of a removed one shows its own picture", arguments: [ThumbnailCacheProfile.browser, .strip])
    func nameTakenInSubfolder(profile: ThumbnailCacheProfile) async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot("iv-thumb-identity")
        defer { try? FileManager.default.removeItem(at: root) }
        let entry = try #require(try subfolderEntries(root)["A/pic.png"])
        let coordinator = ThumbnailCoordinator(client: client)
        #expect(try await shownColor(entry, in: coordinator, profile) == "red")
        coordinator.purgeThumbnails(for: [entry.id])
        try png(blue).write(to: entry.url)
        #expect(try await shownColor(entry, in: coordinator, profile) == "blue")
    }

    @Test("Archive: pages with equal names in different folders show their own pictures")
    func archivePages() async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot("iv-thumb-identity")
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = GalleryFixtureBuilder.zip(entries: [("A/pic.png", try png(red)), ("B/pic.png", try png(blue))])
        let url = try GalleryFixtureBuilder.writeArchive("book.cbz", in: root, data: archive)
        let index = try await client.indexArchive(url: url, generationID: 1)
        #expect(index.entries.count == 2)
        let coordinator = ThumbnailCoordinator(client: client)
        for (page, color) in zip(index.entries, ["red", "blue"]) {
            let entry = ImageEntry(id: page.id, url: url, detectedFormat: nil, fileSizeBytes: 1, archiveDescriptor: page)
            #expect(try await shownColor(entry, in: coordinator, .browser) == color)
        }
    }
}
