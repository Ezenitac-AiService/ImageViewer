import AVFoundation
import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerDecoderService
@testable import ImageViewerMacApp

/// Decodes whole images with the real helper code in-process and counts every request.
final class CountingDecodeTransport: DecoderXPCTransport, @unchecked Sendable {
    private let base = InProcessArchiveTransport()
    private let lock = NSLock()
    private var _count = 0
    private struct WeakSurface { weak var value: IOSurface? }
    private var surfaces: [WeakSurface] = []
    /// The bytes of all decoded pictures that something still holds.
    var livePictureBytes: Int { lock.withLock { surfaces.reduce(0) { $0 + ($1.value?.allocationSize ?? 0) } } }
    private func watch(_ surface: IOSurface?) { lock.withLock { surfaces.append(WeakSurface(value: surface)) } }
    var count: Int { lock.withLock { _count } }

    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        lock.withLock { _count += 1 }
        return try await withCheckedThrowingContinuation { continuation in
            IsolatedImageDecoder().decodeFrame(
                generationID: generationID, fileHandle: fileHandle, frameIndex: frameIndex, maxPixelCount: limits.maxPixelCount,
                maxCompressedBytes: limits.maxCompressedFileBytes, maxOutputBytes: limits.maxAnimationStreamBytes
            ) { surface, data, _ in
                self.watch(surface)
                Self.resume(continuation, surface, data)
            }
        }
    }
    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        lock.withLock { _count += 1 }
        return try await withCheckedThrowingContinuation { continuation in
            IsolatedImageDecoder().decodeThumbnail(
                generationID: generationID, fileHandle: fileHandle, maxPixelSize: maxPixelSize,
                maxCompressedBytes: limits.maxCompressedFileBytes, maxOutputBytes: limits.maxAnimationStreamBytes
            ) { surface, data, _ in
                self.watch(surface)
                Self.resume(continuation, surface, data)
            }
        }
    }
    private static func resume(_ continuation: CheckedContinuation<IsolatedDecodedFrame, Error>, _ surface: IOSurface?, _ data: Data?) {
        guard let surface, let data, let metadata = try? JSONDecoder().decode(DecodedFrameMetadata.self, from: data) else {
            return continuation.resume(throwing: ViewerError.decodeFailed)
        }
        continuation.resume(returning: IsolatedDecodedFrame(surface: surface, metadata: metadata))
    }
    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
        try await base.inspectMetadata(generationID: generationID, fileHandle: fileHandle, limits: limits)
    }
    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
        try await base.indexArchive(generationID: generationID, fileHandle: fileHandle, maxEntries: maxEntries, sortMode: sortMode)
    }
    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }
    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }
    func invalidate() async {}
}

/// `019` T042 (FR-004, FR-011, contracts C4 and C5, data-model §2 `ViewerTab`).
@Suite("019 Hidden tabs (T042)", .serialized)
@MainActor
struct HiddenTabTests {
    private func onDisk(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".png") }.sorted()
    }

    private func session(_ f: SessionFixture, _ transport: CountingDecodeTransport, showing folder: URL) async -> MacViewerModel {
        let model = MacViewerModel(context: f.context, isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { transport }),
                                   trashOperator: f.trash, clipboardPresenter: RevealRecorder())
        await model.openFolderAndWait(url: folder, persistBookmark: false, acquireSecurityScope: false)
        await model.scanCoordinator.waitUntilIdle()
        return model
    }

    @Test("A hidden tab holds no full picture, thumbnail, or task, and comes back with its small picture at once")
    func releasesPictures() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let large = try #require(CGContext(data: nil, width: 3_000, height: 1_000, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                           bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage())
        let data = try #require(NSBitmapImageRep(cgImage: large).representation(using: .png, properties: [:]))
        try data.write(to: f.a.appendingPathComponent("img001.png"))
        let transport = CountingDecodeTransport()
        let model = await session(f, transport, showing: f.a)
        #expect(await waitUntil { model.currentSurface != nil })
        model.zoomBy(factor: 2)
        let transform = model.session.transform
        #expect(await waitUntil { !model.scanCoordinator.folderPreviews.isEmpty })

        model.hideTab()
        #expect(model.currentSurface == nil && model.currentImage == nil)
        #expect(model.thumbnailCoordinator.isSuspended)
        #expect(model.scanCoordinator.folderPreviews.isEmpty && !model.scanCoordinator.isScanning)
        #expect(await waitUntil { model.whileHidden.preview != nil })
        let preview = try #require(model.whileHidden.preview)
        #expect(preview.width == 1_280 && preview.height == 426)
        // Cards that stay in the view tree, and changes of the list, load nothing.
        try await Task.sleep(for: .milliseconds(100))
        let count = transport.count
        model.scanCoordinator.refreshPreviews(of: ["nested"])
        model.showCurrentEntry()
        try await Task.sleep(for: .milliseconds(150))
        #expect(transport.count == count && model.whileHidden.preview == nil)

        model.hideTab()  // again changes nothing
        model.showTab()
        #expect(model.session.transform == transform)
        #expect(await waitUntil { model.currentSurface != nil })
        #expect(await waitUntil { !model.scanCoordinator.folderPreviews.isEmpty })
        model.hideTab()
        #expect(await waitUntil { model.whileHidden.preview != nil })
        model.showTab()
        #expect(model.currentImage != nil, "the small picture is there without waiting")
        #expect(await waitUntil { model.currentSurface != nil && model.currentImage == nil })
        #expect(model.session.transform == transform)
    }

    @Test("Another current item while hidden is shown on return, without the picture of the first one")
    func otherItem() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await session(f, CountingDecodeTransport(), showing: f.a)
        #expect(await waitUntil { model.currentSurface != nil })
        model.hideTab()
        model.selectEntry(at: 2)
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.whileHidden.preview == nil && model.currentSurface == nil)
        model.showTab()
        #expect(model.currentImage == nil)
        #expect(await waitUntil { model.currentInfo?.basename == "img003.png" && model.currentSurface != nil })
    }

    @Test("Thumbnails: a suspended coordinator is empty and refuses requests, and its cards ask again afterwards", arguments: [ThumbnailCacheProfile.strip, .browser])
    func thumbnails(profile: ThumbnailCacheProfile) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let transport = CountingDecodeTransport()
        let coordinator = ThumbnailCoordinator(client: IsolatedDecoderClient(transportFactory: { transport }))
        let entries = try DirectoryEnumerator().enumerateImages(in: f.a)
        coordinator.activeArchivePasswordData = Data([1])
        coordinator.requestThumbnail(for: entries[0], pixelSize: 160, profile: profile)
        #expect(await waitUntil { coordinator.images[entries[0].id] != nil })
        coordinator.suspend()
        #expect(coordinator.images.isEmpty && coordinator.cachedCount == 0 && coordinator.browserCachedCount == 0)
        let (count, epoch) = (transport.count, coordinator.sessionEpoch)
        coordinator.requestThumbnail(for: entries[1], pixelSize: 160, profile: profile)
        coordinator.scheduleIdlePrefetch(entries: entries, currentIndex: 0)
        try await Task.sleep(for: .milliseconds(100))
        #expect(transport.count == count && coordinator.activeVisibleCount == 0 && coordinator.pendingVisibleCount == 0)
        coordinator.resume()
        #expect(coordinator.sessionEpoch == epoch + 1 && coordinator.activeArchivePasswordData == Data([1]))
        coordinator.requestThumbnail(for: entries[1], pixelSize: 160, profile: profile)
        #expect(await waitUntil { coordinator.images[entries[1].id] != nil })
    }

    @Test("A video has no player while hidden, and goes on where it was only if it was playing", arguments: [true, false])
    func video(isPlaying: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let clip = try await GalleryFixtureBuilder.writeClip("a.mp4", in: f.a, frames: 240)
        let model = f.session()
        model.openSingleVideo(url: clip)
        let first = try #require(await model.waitForVideoPlayer() ? model.videoController.player : nil)
        #expect(await waitUntil { first.currentItem?.status == .readyToPlay })
        await first.seek(to: CMTime(seconds: 3, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        if !isPlaying { model.videoController.togglePlayPause() }
        model.hideTab()
        #expect(model.videoController.player == nil && first.rate == 0)
        model.showTab()
        let second = try #require(await model.waitForVideoPlayer() ? model.videoController.player : nil)
        #expect(second !== first && model.videoController.isPlaying == isPlaying)
        #expect(await waitUntil { (second.currentItem?.currentTime().seconds ?? 0) >= 2.9 })
        if isPlaying { #expect(await waitUntil { second.rate > 0 }) } else { #expect(second.rate == 0) }
        #expect((second.currentItem?.currentTime().seconds ?? 0) < 6)
    }

    @Test("The slideshow stops while hidden and goes on only if it was running", arguments: [true, false])
    func slideshow(isRunning: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        if isRunning { model.toggleSlideshow() }
        model.hideTab()
        #expect(!model.session.isSlideshowActive)
        model.showTab()
        #expect(model.session.isSlideshowActive == isRunning)
        model.stopSlideshow()
    }

    @Test("A folder that changed while hidden is current before file commands work again")
    func listOnReturn() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        two.selectEntry(at: 3)
        two.hideTab()
        await one.copyCurrentToFolderAsync(destinationFolderURL: f.b.deletingLastPathComponent())
        try FileManager.default.copyItem(at: f.a.appendingPathComponent("img001.png"), to: f.a.appendingPathComponent("img000.png"))
        one.publishChange(added: [f.a.appendingPathComponent("img000.png")])
        await one.runBatchTrash(one.items("img002.png"))
        #expect(two.relistTask == nil && !two.entryNames.contains("img000.png"))
        #expect(!two.entryNames.contains("img002.png"), "a removal is applied at once, without reading the disk")
        two.showTab()
        #expect(two.isCatchingUp && !two.canPerform(.trash) && two.fileCommandBlockedReason == two.localized("tab.updating"))
        #expect(!two.beginFileOperation())
        #expect(await waitUntil { !two.isCatchingUp })
        #expect(try two.entryNames == onDisk(f.a))
        #expect(two.canPerform(.trash) && two.session.currentEntry?.id == "img004.png")

        // Nothing changed: file commands work at once.
        two.hideTab()
        two.showTab()
        #expect(!two.isCatchingUp && two.canPerform(.trash))
    }

    @Test("The app-wide subfolder option lists a hidden tab again when it returns")
    func optionWhileHidden() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        model.hideTab()
        f.context.settings.update { $0.recursiveSubfoldersEnabled = true }
        #expect(model.relistTask == nil && !model.entryNames.contains("inner.png"))
        model.showTab()
        #expect(await waitUntil { !model.isCatchingUp && model.entryNames.contains("inner.png") })
    }

    @Test("A file renamed, and one that went away, while hidden are followed on return")
    func currentItem() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        two.browserSelection.toggle("img002.png")
        two.browserSelection.toggle("img003.png")
        two.hideTab()
        one.selectEntry(at: 0)
        one.requestRename()
        one.renameBaseNameInput = "renamed"
        await one.confirmRenameAsync()
        await one.runBatchTrash(one.items("img002.png"))
        one.requestRename(one.items("img004.png").first?.entry)
        one.renameBaseNameInput = "img002"
        await one.confirmRenameAsync()
        two.showTab()
        #expect(await waitUntil { !two.isCatchingUp })
        #expect(two.session.currentEntry?.id == "renamed.png")
        #expect(two.browserSelection.ids == ["img003.png"], "another file with the name is not selected")
    }

    @Test("Prompts and the Undo step survive, and never act on another file that got the name")
    func promptsStay() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        await two.requestBatchTrash(two.items("img001.png", "img005.png"))
        two.hideTab()
        two.showTab()
        #expect(two.batchTrashConfirmation?.count == 2)
        two.hideTab()
        await one.runBatchTrash(one.items("img001.png"))
        one.requestRename(one.items("img003.png").first?.entry)
        one.renameBaseNameInput = "img001"
        await one.confirmRenameAsync()
        two.showTab()
        #expect(await waitUntil { !two.isCatchingUp })
        await two.confirmBatchTrash()
        #expect(two.batchTrashConfirmation?.itemIDs == ["img005.png"])
        #expect(try onDisk(f.a).contains("img001.png"))
    }

    enum OpenPrompt: CaseIterable, Sendable { case trash, batchTrash, rename, newFolder }

    @Test("A prompt answered while the list of the returned tab is being updated says so, and blames no other window (T140)", arguments: OpenPrompt.allCases)
    func reasonWhileUpdating(prompt: OpenPrompt) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        f.context.settings.update { $0.confirmBeforeTrash = true }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        let items = two.items("img001.png", "img002.png")
        switch prompt {
        case .trash: two.requestMoveToTrash()
        case .batchTrash: await two.requestBatchTrash(items)
        case .rename:
            two.requestRename()
            two.renameBaseNameInput = "other"
        case .newFolder: two.requestNewFolderFromSelection(items)
        }
        #expect(two.hasOpenPrompt)
        two.hideTab()
        try FileManager.default.copyItem(at: f.a.appendingPathComponent("img001.png"), to: f.a.appendingPathComponent("img000.png"))
        one.publishChange(added: [f.a.appendingPathComponent("img000.png")])
        let before = try onDisk(f.a)
        two.showTab()
        try #require(two.isCatchingUp && two.hasOpenPrompt && f.context.fileLock.owner == nil)
        if prompt == .newFolder {
            // This one looks at the files first; the list must not be ready by then.
            two.newFolderPrompt = nil
            two.requestNewFolderFromSelection(items)
            #expect(two.newFolderPrompt == nil)
        } else {
            switch prompt {
            case .trash: await two.confirmMoveToTrashAsync()
            case .rename: await two.confirmRenameAsync()
            default: await two.confirmBatchTrash()
            }
        }
        #expect(two.diagnosticMessage == two.localized("tab.updating"))
        #expect(try onDisk(f.a) == before)
        #expect(await waitUntil { !two.isCatchingUp })
    }

    @Test("A folder that went away while hidden is reported on return, and one that came back is shown again")
    func missingFolder() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let above = await f.session(showing: f.root)
        let two = await f.session(showing: f.a)
        two.selectEntry(at: 2)
        two.hideTab()
        await above.runBatchTrash(above.items("A"))
        #expect(two.missingLocation != nil)
        two.showTab()
        #expect(two.missingLocation?.name == "A" && two.session.entries.isEmpty)
        two.hideTab()
        await above.undoAndWait()
        #expect(two.session.entries.isEmpty, "nothing is read while hidden")
        two.showTab()
        #expect(await waitUntil { two.missingLocation == nil && two.session.currentEntry?.id == "img003.png" })
    }

    @Test("A file operation of a hidden tab runs to its end")
    func operationGoesOn() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let organizer = BlockingOrganizer()
        let model = await f.session(showing: f.a, organizer: organizer)
        let copy = Task { await model.copyItems(model.items("img001.png", "img002.png"), to: dest) }
        #expect(await waitUntil { organizer.hasStarted })
        model.hideTab()
        #expect(model.batchRunner.isRunning)
        organizer.release.signal()  // once for each file
        organizer.release.signal()
        await copy.value
        #expect(try onDisk(dest) == ["img001.png", "img002.png"])
        #expect(model.currentSurface == nil && f.context.fileLock.owner == nil)
        model.showTab()
        #expect(model.canPerform(.trash))
    }

    @Test("Switching and merging tabs hides and shows them; a separated tab is visible")
    func windows() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        c.open([f.files.a, f.files.b])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 2 })
        #expect(await f.shown())
        let (a, b) = (c.controllers[0], c.controllers[1])
        #expect(!a.model.isTabHidden && !b.model.isTabHidden)
        a.window.addTabbedWindow(b.window, ordered: .above)
        c.updateVisibility()
        #expect(!a.model.isTabHidden && b.model.isTabHidden)
        b.window.tabGroup?.selectedWindow = b.window
        f.makeKey(b.window)
        #expect(a.model.isTabHidden && !b.model.isTabHidden)
        b.window.close()
        #expect(!a.model.isTabHidden)
    }
}
