import CoreGraphics
import Foundation
import IOSurface
import ImageIO
import Testing
@testable import ImageViewerCore
@testable import ImageViewerDecoderService
@testable import ImageViewerMacApp

/// Real files of 16 x 16 pixels, made with libwebp. They are part of the code, so no test can be skipped for want of a file.
enum WebPFixture: String, CaseIterable, Sendable {
    case lossy, alpha, moving

    /// Red, green, and blue, each for 50 ms (`VP8X`, `ANIM`, three `ANMF`).
    static let animated = moving.data
    static let frameColors: [[UInt8]] = [[200, 40, 40, 255], [40, 160, 60, 255], [40, 60, 200, 255]]

    var data: Data {
        switch self {
        case .lossy: Data(base64Encoded: "UklGRjwAAABXRUJQVlA4IDAAAADQAQCdASoQABAAAMASJaACdLoB+AADsAD++1Xj/62D+tg/rYP/rYP/5glfkG8LAAA=")!
        case .alpha: Data(base64Encoded: "UklGRiYAAABXRUJQVlA4TBoAAAAvD8ADEA8woIMyPPMfhxALJvOX7s4gov+hCw==")!
        case .moving: Data(base64Encoded: "UklGRroAAABXRUJQVlA4WAoAAAACAAAADwAADwAAQU5JTQYAAAAAAAAAAABBTk1GKgAAAAAAAAAAAA8AAA8AADIAAAJWUDhMEQAAAC8PwAMAB1CUIhel/4GI6H8AAEFO"
            + "TUYqAAAAAAAAAAAADwAADwAAMgAAAFZQOEwRAAAALw/AAwAHUNCilKf/gYjofwAAQU5NRioAAAAAAAAAAAAPAAAPAAAyAAAAVlA4TBEAAAAvD8ADAAdQnqIUuf+BiOh/AAA=")!
        }
    }
    /// The first chunk.
    var chunk: String { self == .lossy ? "VP8 " : self == .alpha ? "VP8L" : "VP8X" }
    var frameCount: Int { self == .moving ? 3 : 1 }
    /// Of the first frame, on the right half: the left half of `alpha` is transparent.
    var color: [UInt8] { Self.frameColors[self == .lossy ? 2 : self == .alpha ? 1 : 0] }
}

extension IsolatedDecodedFrame {
    /// Red, green, blue, alpha.
    func pixel(x: Int, y: Int) -> [UInt8] {
        IOSurfaceLock(surface, .readOnly, nil)
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let place = IOSurfaceGetBaseAddress(surface).advanced(by: y * IOSurfaceGetBytesPerRow(surface) + x * 4).assumingMemoryBound(to: UInt8.self)
        return [place[2], place[1], place[0], place[3]]
    }
}

/// Lossy compression and the color space may change a value a little.
func isClose(_ pixel: [UInt8]?, _ color: [UInt8]) -> Bool {
    guard let pixel, pixel.count == color.count else { return false }
    return zip(pixel, color).allSatisfy { abs(Int($0) - Int($1)) <= 12 }
}

@Suite("021 WebP End-to-End Verification & Spread Solo Rules")
struct WebPSupportFlowTests {
    @Test("WebP format metadata, directory extension allowlist, and spread solo rules match spec")
    func webpAllowlistAndSpreadSolo() {
        #expect(ImageFormat.webp.rawValue == "org.webmproject.webp")
        #expect(DirectoryEnumerator.candidateExtensions.contains("webp"))

        let items = [
            SpreadItemDescriptor(index: 0, mediaKind: .image, frameCount: 1, pixelWidth: 800, pixelHeight: 1200),
            SpreadItemDescriptor(index: 1, mediaKind: .image, frameCount: 6, pixelWidth: 800, pixelHeight: 1200),
            SpreadItemDescriptor(index: 2, mediaKind: .image, frameCount: 1, pixelWidth: 800, pixelHeight: 1200),
            SpreadItemDescriptor(index: 3, mediaKind: .image, frameCount: 1, pixelWidth: 800, pixelHeight: 1200),
        ]
        let config = SpreadConfiguration(layoutMode: .twoPage, readingDirection: .leftToRight, pairingOffset: .oddEven)
        #expect(SpreadPlanner.buildSpreads(items: items, configuration: config, viewportSize: CGSize(width: 1600, height: 1000)) == [
            .solo(index: 0),
            .solo(index: 1),
            .pair(leftIndex: 2, rightIndex: 3, anchorIndex: 2),
        ])
    }

    @Test("AnimationTiming handles WebP delay normalization cleanly")
    func webpDelayNormalization() {
        #expect(AnimationTiming.normalizedDuration(nil, fallback: 0.1) == 0.1)
        #expect(AnimationTiming.normalizedDuration(.nan, fallback: 0.1) == 0.1)
        #expect(AnimationTiming.normalizedDuration(0.0, fallback: 0.1) == 0.1)
        #expect(AnimationTiming.normalizedDuration(0.08, fallback: 0.1) == 0.08)
    }

    @Test("Decodes embedded minimal 1x1 lossless VP8L WebP without skipping")
    func decodesMinimalLosslessWebP() throws {
        // Canonical 1x1 transparent lossless WebP (RIFF size = 26, VP8L chunk = 14 bytes).
        let bytes: [UInt8] = [
            0x52, 0x49, 0x46, 0x46, 0x1A, 0x00, 0x00, 0x00, // RIFF + size 26
            0x57, 0x45, 0x42, 0x50,                         // WEBP
            0x56, 0x50, 0x38, 0x4C, 0x0D, 0x00, 0x00, 0x00, // VP8L + size 13
            0x2F, 0x00, 0x00, 0x00, 0x10, 0x07, 0x10, 0x11,
            0x11, 0x88, 0x88, 0xFE, 0x07, 0x00,             // padded payload
        ]
        let data = Data(bytes)
        #expect(try MagicByteSniffer.detect(leadingBytes: data) == .webp)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary))
        #expect(image.width == 1)
        #expect(image.height == 1)
    }

    // MARK: Lossy, transparent, and animated files in folders and archives (T015)

    enum Place: CaseIterable, Sendable { case folder, archive }

    private static func name(of entry: ImageEntry) -> String { entry.archiveDescriptor?.displayName ?? entry.url.lastPathComponent }

    /// Opens a folder or an archive with all three files and shows the one that is asked for.
    @MainActor
    private func open(_ shown: WebPFixture, in place: Place, _ f: SessionFixture) async throws -> MacViewerModel {
        for image in WebPFixture.allCases { try image.data.write(to: f.a.appendingPathComponent("\(image.rawValue).webp")) }
        let model = MacViewerModel(context: f.context, isolatedDecoderClient: RecognitionFlowTransport.Desk().client(), trashOperator: f.trash)
        let names = WebPFixture.allCases.map { "\($0.rawValue).webp" }
        switch place {
        case .folder: await model.openFolderAndWait(url: f.a, persistBookmark: false, acquireSecurityScope: false)
        case .archive: model.openArchive(url: try f.zip(names, password: nil))
        }
        #expect(await waitUntil { model.session.entries.filter { names.contains(Self.name(of: $0)) }.count == names.count })
        let index = try #require(model.session.entries.firstIndex { Self.name(of: $0) == "\(shown.rawValue).webp" })
        model.selectEntry(at: index)
        #expect(await waitUntil { model.session.currentIndex == index && model.currentSurface?.metadata.pixelWidth == 16
                && isClose(model.currentSurface?.pixel(x: 12, y: 8), shown.color) })
        return model
    }

    @Test("A lossy, a transparent, and an animated WebP open in a folder and in an archive", arguments: WebPFixture.allCases, Place.allCases)
    @MainActor
    func opens(image: WebPFixture, place: Place) async throws {
        #expect(String(bytes: image.data[12..<16], encoding: .ascii) == image.chunk)
        #expect(try MagicByteSniffer.detect(leadingBytes: image.data.prefix(64)) == .webp)
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = try await open(image, in: place, f)
        defer { model.endSession() }
        #expect(model.diagnostic == nil && model.currentSurface?.metadata.frameCount == image.frameCount)
        #expect((model.session.currentEntry?.archiveDescriptor != nil) == (place == .archive))
        if image == .alpha { #expect(model.currentSurface?.pixel(x: 3, y: 8).last == 0) }
        if image == .moving {
            for index in [1, 2, 0] { #expect(await waitUntil { model.currentSurface?.frameIndex == index }) }
            #expect(model.diagnostic == nil)
        }
    }

    @Test("In the two-page view an animated WebP stands alone where a still one gets a partner", arguments: Place.allCases, [WebPFixture.moving, .lossy])
    @MainActor
    func spreads(place: Place, third: WebPFixture) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        // The third of four pages: with a still picture it makes a pair with the fourth one.
        let folder = f.b.appendingPathComponent("pages")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pages: [(name: String, data: Data)] = zip(1..., [.lossy, .alpha, third, .lossy]).map { ("\($0).webp", $1.data) }
        for page in pages { try page.data.write(to: folder.appendingPathComponent(page.name)) }
        let model = MacViewerModel(context: f.context, isolatedDecoderClient: RecognitionFlowTransport.Desk().client(), trashOperator: f.trash)
        defer { model.endSession() }
        switch place {
        case .folder: await model.openFolderAndWait(url: folder, persistBookmark: false, acquireSecurityScope: false)
        case .archive: model.openArchive(url: try GalleryFixtureBuilder.writeArchive("pages.zip", in: f.b, data: GalleryFixtureBuilder.zip(entries: pages)))
        }
        #expect(await waitUntil { model.session.entries.count == 4 })
        model.spreadViewportSize = CGSize(width: 1600, height: 1000)
        model.setPageLayoutMode(.twoPage)
        model.selectEntry(at: 2)
        #expect(await waitUntil { model.session.currentIndex == 2 && model.currentSurface?.metadata.frameCount == third.frameCount })
        #expect(model.activeSpread == (third == .moving ? .solo(index: 2) : .pair(leftIndex: 2, rightIndex: 3, anchorIndex: 2)))
    }

    @Test("A lossy, a transparent, and an animated WebP get a thumbnail from a folder and from an archive", arguments: WebPFixture.allCases, Place.allCases)
    @MainActor
    func thumbnails(image: WebPFixture, place: Place) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let file = f.a.appendingPathComponent("a.webp")
        try image.data.write(to: file)
        let limits = ResourceLimits.default
        let handle = try FileHandle(forReadingFrom: place == .folder ? file : try f.zip(["a.webp"], password: nil))
        defer { try? handle.close() }
        let decoder = IsolatedImageDecoder()
        let frame: IsolatedDecodedFrame = try await withCheckedThrowingContinuation { continuation in
            let reply: (IOSurface?, Data?, NSNumber?) -> Void = { surface, data, code in
                guard let surface, let data, let metadata = try? JSONDecoder().decode(DecodedFrameMetadata.self, from: data) else {
                    return continuation.resume(throwing: code.flatMap { ViewerError(rawValue: $0.intValue) } ?? .decodeFailed)
                }
                continuation.resume(returning: IsolatedDecodedFrame(surface: surface, metadata: metadata))
            }
            do {
                guard place == .archive else {
                    return decoder.decodeThumbnail(generationID: 7, fileHandle: handle, maxPixelSize: 180, maxCompressedBytes: limits.maxCompressedFileBytes,
                                                   maxOutputBytes: limits.maxAnimationStreamBytes, reply: reply)
                }
                let entry = try ZipArchiveReader.indexArchive(fileHandle: handle, maxEntries: 10, sortMode: .windowsCompatible).entries[0]
                decoder.decodeArchiveThumbnail(generationID: 7, fileHandle: handle, descriptorData: try JSONEncoder().encode(entry), passwordData: nil,
                                               maxPixelSize: 180, maxOutputBytes: limits.maxAnimationStreamBytes, reply: reply)
            } catch { continuation.resume(throwing: error) }
        }
        let (width, height) = (IOSurfaceGetWidth(frame.surface), IOSurfaceGetHeight(frame.surface))
        #expect(frame.metadata.generationID == 7 && width == height && width >= 16)
        #expect(isClose(frame.pixel(x: width * 3 / 4, y: height / 2), image.color))
    }
}
