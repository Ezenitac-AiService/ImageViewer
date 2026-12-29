import AppKit
import Foundation
import ImageIO
import Testing
import os
@testable import ImageViewerCore
@testable import ImageViewerDecoderService
@testable import ImageViewerMacApp

/// Decodes thumbnails with the real helper code in-process, and holds the replies for chosen files back.
private final class HoldingThumbnailTransport: DecoderXPCTransport, Sendable {
    private struct State {
        var held: Set<String> = []
        var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]
        var running = 0
        var mostRunning = 0
        var decoded = 0
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let base = InProcessArchiveTransport()

    var decodedCount: Int { state.withLock { $0.decoded } }
    var mostRunning: Int { state.withLock { $0.mostRunning } }
    func isWaiting(_ name: String) -> Bool { state.withLock { $0.waiting[name] != nil } }
    func hold(_ names: String...) { state.withLock { $0.held.formUnion(names) } }
    func release(_ name: String) {
        let waiting = state.withLock { state in
            state.held.remove(name)
            return state.waiting.removeValue(forKey: name) ?? []
        }
        for waiter in waiting { waiter.resume() }
    }

    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        _ = fcntl(fileHandle.fileDescriptor, F_GETPATH, &buffer)
        let name = buffer.withUnsafeBufferPointer { URL(fileURLWithPath: String(cString: $0.baseAddress!)).lastPathComponent }
        state.withLock { $0.running += 1; $0.mostRunning = max($0.mostRunning, $0.running) }
        defer { state.withLock { $0.running -= 1; $0.decoded += 1 } }
        await withCheckedContinuation { continuation in
            let isHeld = state.withLock { state in
                guard state.held.contains(name) else { return false }
                state.waiting[name, default: []].append(continuation)
                return true
            }
            if !isHeld { continuation.resume() }
        }
        return try await withCheckedThrowingContinuation { continuation in
            IsolatedImageDecoder().decodeThumbnail(
                generationID: generationID, fileHandle: fileHandle, maxPixelSize: maxPixelSize,
                maxCompressedBytes: limits.maxCompressedFileBytes, maxOutputBytes: limits.maxAnimationStreamBytes
            ) { surface, data, _ in
                guard let surface, let data, let metadata = try? JSONDecoder().decode(DecodedFrameMetadata.self, from: data) else {
                    return continuation.resume(throwing: ViewerError.decodeFailed)
                }
                continuation.resume(returning: IsolatedDecodedFrame(surface: surface, metadata: metadata))
            }
        }
    }

    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
        try await base.indexArchive(generationID: generationID, fileHandle: fileHandle, maxEntries: maxEntries, sortMode: sortMode)
    }
    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
        throw ViewerError.helperUnavailable
    }
    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }
    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }
    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }
    func invalidate() async {}
}

/// The pictures on a folder card (`019` T111). Every image has its own width, so a picture tells its file.
@Suite("019 Folder card previews (T111)", .serialized)
@MainActor
struct FolderPreviewTests {
    fileprivate static let limit = Duration.seconds(60)

    /// `root/top/sub` holds `1.png`…`6.png`, 11 to 16 pixels wide; `root/top/other` holds one image.
    private struct Fixture {
        let base: SessionFixture
        let top: URL
        let sub: URL
        let other: URL
        let transport = HoldingThumbnailTransport()

        @MainActor
        init() throws {
            base = try SessionFixture.build()
            top = try GalleryFixtureBuilder.makeFolder("top", in: base.root)
            sub = try GalleryFixtureBuilder.makeFolder("sub", in: top)
            other = try GalleryFixtureBuilder.makeFolder("other", in: top)
            for index in 1...6 { try Self.png(width: 10 + index).write(to: sub.appendingPathComponent("\(index).png")) }
            try Self.png(width: 30).write(to: other.appendingPathComponent("o.png"))
        }

        @MainActor
        func session(showing folder: URL, settle: Bool = true) async -> MacViewerModel {
            let transport = self.transport
            // A held reply must not run into the client's own time limit while a busy runner delays the test.
            let client = IsolatedDecoderClient(timeoutDuration: FolderPreviewTests.limit * 3, transportFactory: { transport })
            let model = MacViewerModel(
                context: base.context, isolatedDecoderClient: client,
                trashOperator: base.trash, fileOrganizer: SystemFileOrganizer(), clipboardPresenter: RevealRecorder()
            )
            await model.openFolderAndWait(url: folder, persistBookmark: false, acquireSecurityScope: false)
            if settle {
                await model.scanCoordinator.waitUntilIdle()
                _ = await waitUntil(timeout: FolderPreviewTests.limit) { !model.scanCoordinator.isScanning }
                await model.scanCoordinator.waitUntilIdle()
            }
            model.viewMode = .browser
            return model
        }

        static func png(width: Int) throws -> Data {
            let context = try #require(CGContext(data: nil, width: width, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            let data = NSMutableData()
            let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
            try #require(CGImageDestinationFinalize(destination))
            return data as Data
        }
    }

    /// The widths of the pictures on a card, less ten: the numbers of the files.
    private func shown(_ name: String, in model: MacViewerModel) -> [Int] {
        (model.scanCoordinator.folderPreviews[name] ?? []).map { Int($0.size.width) - 10 }
    }

    @Test("The pictures keep the order of the files, whichever is decoded first")
    func order() async throws {
        let f = try Fixture()
        defer { f.base.cleanUp() }
        f.transport.hold("1.png")
        let model = await f.session(showing: f.top, settle: false)
        #expect(await waitUntil(timeout: Self.limit) { shown("sub", in: model).count == 3 })
        #expect(shown("sub", in: model) == [2, 3, 4])
        f.transport.release("1.png")
        #expect(await waitUntil(timeout: Self.limit) { shown("sub", in: model).count == 4 })
        #expect(shown("sub", in: model) == [1, 2, 3, 4])
        await model.scanCoordinator.waitUntilIdle()
        #expect(!model.scanCoordinator.isScanning)
        #expect(f.transport.mostRunning <= ContainerScanCoordinator.maxConcurrentDecodes)
    }

    @Test("An image that cannot be decoded leaves the others in order")
    func brokenImage() async throws {
        let f = try Fixture()
        defer { f.base.cleanUp() }
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: f.sub.appendingPathComponent("2.png"))
        let model = await f.session(showing: f.top)
        #expect(shown("sub", in: model) == [1, 3, 4])
    }

    @Test("A change inside a folder reaches its card in another window, and no other card is decoded again")
    func followsOtherWindow() async throws {
        let f = try Fixture()
        defer { f.base.cleanUp() }
        let above = await f.session(showing: f.top)
        let inside = await f.session(showing: f.sub)
        let elsewhere = await f.session(showing: f.base.b)
        #expect(shown("sub", in: above) == [1, 2, 3, 4])
        let other = try #require(above.scanCoordinator.folderPreviews["other"]?.first)
        let decoded = f.transport.decodedCount

        await inside.requestBatchTrash(inside.items("1.png", "3.png"))
        await inside.confirmBatchTrash()
        #expect(await waitUntil(timeout: Self.limit) { shown("sub", in: above) == [2, 4, 5, 6] })
        // Another file gets the name of a trashed one: the names of the first four files alone do not tell.
        inside.selectEntry(at: try #require(inside.session.entries.firstIndex { $0.id == "6.png" }))
        inside.requestRename()
        inside.renameBaseNameInput = "1"
        await inside.confirmRenameAsync()
        #expect(await waitUntil(timeout: Self.limit) { shown("sub", in: above) == [6, 2, 4, 5] })
        await inside.undoAndWait()
        #expect(await waitUntil(timeout: Self.limit) { shown("sub", in: above) == [2, 4, 5, 6] })
        #expect(f.transport.decodedCount == decoded + 12)

        await inside.moveItems(inside.items("2.png"), to: f.other)
        #expect(await waitUntil(timeout: Self.limit) { shown("sub", in: above) == [4, 5, 6] && shown("other", in: above) == [2, 20] })
        await inside.undoAndWait()
        #expect(await waitUntil(timeout: Self.limit) { shown("sub", in: above) == [2, 4, 5, 6] && shown("other", in: above) == [20] })
        #expect(above.scanCoordinator.folderPreviews["other"]?.first !== other)
        #expect(elsewhere.scanCoordinator.folderPreviews.keys.allSatisfy { $0 != "sub" })
        #expect(f.transport.mostRunning <= ContainerScanCoordinator.maxConcurrentDecodes)
    }

    @Test("The last image that leaves takes the picture along, and the first one brings it back")
    func emptyFolder() async throws {
        let f = try Fixture()
        defer { f.base.cleanUp() }
        let above = await f.session(showing: f.top)
        let inside = await f.session(showing: f.other)
        inside.selectEntry(at: 0)
        inside.viewMode = .singleImage
        await inside.moveCurrentToFolderAsync(destinationFolderURL: f.base.b)
        #expect(await waitUntil(timeout: Self.limit) { shown("other", in: above).isEmpty })
        await inside.undoAndWait()
        #expect(await waitUntil(timeout: Self.limit) { shown("other", in: above) == [20] })
    }

    @Test("The window's own move into a folder reaches the card of that folder")
    func ownMove() async throws {
        let f = try Fixture()
        defer { f.base.cleanUp() }
        try Fixture.png(width: 10).write(to: f.top.appendingPathComponent("0.png"))
        let model = await f.session(showing: f.top)
        model.selectEntry(at: 0)
        model.viewMode = .singleImage
        await model.moveCurrentToFolderAsync(destinationFolderURL: f.sub)
        #expect(await waitUntil(timeout: Self.limit) { shown("sub", in: model) == [0, 1, 2, 3] })
        await model.undoAndWait()
        #expect(await waitUntil(timeout: Self.limit) { shown("sub", in: model) == [1, 2, 3, 4] })
    }

    @Test("Pictures decoded for an older state never replace newer ones")
    func overlappingReplies() async throws {
        let f = try Fixture()
        defer { f.base.cleanUp() }
        f.transport.hold("1.png")
        let above = await f.session(showing: f.top, settle: false)
        // Everything else is decoded, so one worker has ended and the slow reply keeps the other one busy.
        #expect(await waitUntil(timeout: Self.limit) { shown("sub", in: above) == [2, 3, 4] && shown("other", in: above) == [20] })
        #expect(f.transport.isWaiting("1.png"))
        let inside = MacViewerModel(
            context: f.base.context, isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { InProcessArchiveTransport() }),
            trashOperator: f.base.trash, fileOrganizer: SystemFileOrganizer(), clipboardPresenter: RevealRecorder()
        )
        await inside.openFolderAndWait(url: f.sub, persistBookmark: false, acquireSecurityScope: false)
        await inside.requestBatchTrash(inside.items("1.png"))
        await inside.confirmBatchTrash()
        #expect(await waitUntil(timeout: Self.limit) { shown("sub", in: above) == [2, 3, 4, 5] })
        f.transport.release("1.png")
        await above.scanCoordinator.waitUntilIdle()
        #expect(shown("sub", in: above) == [2, 3, 4, 5])
    }

    @Test("A change inside a folder while the cards are listed again is not lost")
    func changeDuringListing() async throws {
        let f = try Fixture()
        defer { f.base.cleanUp() }
        let above = await f.session(showing: f.top)
        let inside = await f.session(showing: f.sub)
        for _ in 0..<5 {
            // The listing and the change start together, so the listing may have either state.
            let listing = Task {
                await above.scanCoordinator.rescan(folder: f.top, sortMode: .windowsCompatible, previewStyle: .collage)
            }
            await Task.yield()
            await inside.requestBatchTrash(inside.items("1.png"))
            await inside.confirmBatchTrash()
            _ = await listing.value
            #expect(await waitUntil(timeout: Self.limit) { shown("sub", in: above) == [2, 3, 4, 5] })
            await above.scanCoordinator.waitUntilIdle()
            #expect(shown("sub", in: above) == [2, 3, 4, 5])
            await inside.undoAndWait()
            #expect(await waitUntil(timeout: Self.limit) { shown("sub", in: above) == [1, 2, 3, 4] })
        }
    }

    @Test("Single cover shows the first image only, and the icon style decodes nothing", arguments: [FolderPreviewStyle.singleCover, .icon])
    func otherStyles(style: FolderPreviewStyle) async throws {
        let f = try Fixture()
        defer { f.base.cleanUp() }
        let above = await f.session(showing: f.top)
        above.updateGallerySettings { $0.folderPreviewStyle = style }
        await above.scanCoordinator.waitUntilIdle()
        let inside = await f.session(showing: f.sub)
        let decoded = f.transport.decodedCount
        await inside.requestBatchTrash(inside.items("1.png"))
        await inside.confirmBatchTrash()
        if style == .singleCover {
            #expect(await waitUntil(timeout: Self.limit) { shown("sub", in: above) == [2] })
        } else {
            await above.scanCoordinator.waitUntilIdle()
            #expect(shown("sub", in: above).isEmpty && f.transport.decodedCount == decoded)
        }
    }
}
