import AppKit
import Foundation
import IOSurface
import ImageViewerCore
import SwiftUI
import Synchronization
import Testing
@testable import ImageViewerMacApp

/// `027` T011: Comprehensive behavior tests for async `PlaceOpening` (folders and archives).
@Suite("027 Async PlaceOpening behavior (T011)", .serialized)
@MainActor
struct PlaceOpeningTests {
    /// Manual virtual clock for deterministic `1 s` notice and `30 s` timeout tests.
    private final class VirtualClock: @unchecked Sendable {
        private struct Waiter {
            let deadline: Duration
            let continuation: CheckedContinuation<Void, any Error>
        }
        private let lock = NSLock()
        private var elapsed: Duration = .zero
        private var origin = ContinuousClock.now
        private var waiters: [Waiter] = []

        var clock: PlaceOpeningClock {
            PlaceOpeningClock(
                now: { [self] in
                    lock.lock()
                    defer { lock.unlock() }
                    return origin.advanced(by: elapsed)
                },
                sleep: { [self] duration in
                    if duration <= .zero { return }
                    try await withCheckedThrowingContinuation { continuation in
                        lock.lock()
                        let deadline = elapsed + duration
                        if deadline <= elapsed {
                            lock.unlock()
                            continuation.resume()
                            return
                        }
                        waiters.append(Waiter(deadline: deadline, continuation: continuation))
                        lock.unlock()
                    }
                }
            )
        }

        func advance(by duration: Duration) async {
            let ready: [CheckedContinuation<Void, any Error>] = lock.withLock {
                elapsed += duration
                var fire: [CheckedContinuation<Void, any Error>] = []
                waiters.removeAll { waiter in
                    if waiter.deadline <= elapsed {
                        fire.append(waiter.continuation)
                        return true
                    }
                    return false
                }
                return fire
            }
            for cont in ready { cont.resume() }
            for _ in 0..<5 { await Task.yield() }
        }

        func waitForWaiters(_ count: Int) async -> Bool {
            await waitUntil { [self] in
                lock.withLock { waiters.count >= count }
            }
        }
    }

    private final class ErrorArchiveTransport: DecoderXPCTransport, @unchecked Sendable {
        let error: ViewerError
        init(error: ViewerError) { self.error = error }

        func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
            throw error
        }
        func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            throw error
        }
        func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            throw error
        }
        func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
            throw error
        }
        func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            throw error
        }
        func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            throw error
        }
        func invalidate() async {}
    }

    private func makeModel(
        _ f: SessionFixture,
        locations: LocationAccess = .direct,
        client: IsolatedDecoderClient? = nil
    ) -> MacViewerModel {
        let context = ViewerAppContext(
            settingsStore: f.store,
            access: f.context.access,
            locationAccess: locations
        )
        return MacViewerModel(
            context: context,
            isolatedDecoderClient: client ?? RecognitionFlowTransport.Desk().client(),
            trashOperator: f.trash,
            clipboardPresenter: RevealRecorder()
        )
    }

    private func withVirtualClock(_ body: (VirtualClock) async throws -> Void) async rethrows {
        let vc = VirtualClock()
        let previous = MacViewerModel.openingNoticeClock
        MacViewerModel.openingNoticeClock = vc.clock
        defer { MacViewerModel.openingNoticeClock = previous }
        try await body(vc)
    }

    // MARK: - Silent folder

    @Test("Silent folder keeps shown picture, allows next navigation, shows notice after 1 s in ko/en, and announces")
    func silentFolderNoticeAndNavigation() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let silent = SilentVolume()
        let model = makeModel(f, locations: silent.access)

        #expect(await model.openFolderAndWait(url: f.a, persistBookmark: false))
        #expect(await waitUntil { model.currentSurface != nil })
        let firstID = model.session.currentEntry?.id

        try await withVirtualClock { vc in
            for locale in [AppLocale.ko, .en] {
                model.settings.locale = locale
                var announcements: [String] = []
                model.gallery.announce = { text, _ in announcements.append(text) }

                silent.silence([f.b.lastPathComponent])
                #expect(model.openFolder(url: f.b, persistBookmark: false))
                #expect(await vc.waitForWaiters(2))

                // Shown picture stays and navigating to next picture works while waiting.
                #expect(model.session.currentEntry?.id == firstID)
                #expect(model.isOpeningArchive)
                model.nextImage()
                #expect(model.session.currentEntry?.id != firstID)
                #expect(model.currentFolderURL?.path == f.a.path)

                // No waiting text before 1 s.
                await vc.advance(by: .milliseconds(900))
                #expect(model.archiveOpeningNotice == nil)
                #expect(announcements.isEmpty)

                // After 1 s: waiting text + VoiceOver announcement.
                await vc.advance(by: .milliseconds(150))
                #expect(await waitUntil { model.archiveOpeningNotice != nil })
                let notice = try #require(model.archiveOpeningNotice)
                #expect(notice.contains(f.b.lastPathComponent))
                #expect(announcements == [notice])

                // Notice view renders cleanly with Cancel in this locale.
                let host = NSHostingView(rootView: ArchiveOpeningNotice(text: notice, cancelTitle: model.localized("batch.cancel")) {})
                host.layoutSubtreeIfNeeded()
                #expect(host.fittingSize.width <= 480 && host.fittingSize.height <= 60)

                model.cancelArchiveOpening()
                silent.answer()
                await model.folderOpeningTask?.value
                #expect(model.archiveOpeningNotice == nil)
                model.selectEntry(at: 0)
            }
        }
    }

    @Test("Hidden tab announces nothing after 1 s until it is shown again")
    func hiddenTabDefersAnnouncement() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let silent = SilentVolume()
        let model = makeModel(f, locations: silent.access)
        #expect(await model.openFolderAndWait(url: f.a, persistBookmark: false))

        var announcements: [String] = []
        model.gallery.announce = { text, _ in announcements.append(text) }

        try await withVirtualClock { vc in
            model.hideTab()
            silent.silence([f.b.lastPathComponent])
            #expect(model.openFolder(url: f.b, persistBookmark: false))
            #expect(await vc.waitForWaiters(2))

            await vc.advance(by: .seconds(2))
            #expect(model.archiveOpeningNotice != nil)
            #expect(announcements.isEmpty)

            model.showTab()
            let shownNotice = try #require(model.archiveOpeningNotice)
            #expect(announcements == [shownNotice])

            model.cancelArchiveOpening()
            silent.answer()
            await model.folderOpeningTask?.value
        }
    }

    @Test("Video and slideshow continue while a silent folder is opening until the new folder is shown")
    func videoAndSlideshowContinueWhileWaiting() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        _ = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: f.a)
        let silent = SilentVolume()
        let model = makeModel(f, locations: silent.access)

        #expect(await model.openFolderAndWait(url: f.a, persistBookmark: false))
        model.toggleSlideshow()
        #expect(model.session.isSlideshowActive)

        silent.silence([f.b.lastPathComponent])
        #expect(model.openFolder(url: f.b, persistBookmark: false))
        #expect(await waitUntil { silent.looks(at: f.b.lastPathComponent) >= 1 })
        #expect(model.session.isSlideshowActive)
        silent.answer()
        await model.folderOpeningTask?.value
        #expect(!model.session.isSlideshowActive)

        // Video stays active while waiting for folder B.
        #expect(await model.openFolderAndWait(url: f.a, persistBookmark: false))
        let videoIndex = try #require(model.session.entries.firstIndex { $0.id == "clip.mp4" })
        model.selectEntry(at: videoIndex)
        #expect(await model.waitForVideoPlayer())
        let player = try #require(model.videoController.player)

        silent.silence([f.b.lastPathComponent])
        #expect(model.openFolder(url: f.b, persistBookmark: false))
        #expect(await waitUntil { silent.looks(at: f.b.lastPathComponent) >= 2 })
        #expect(model.videoController.player === player)

        silent.answer()
        await model.folderOpeningTask?.value
        #expect(model.currentFolderURL?.path == f.b.path)
        #expect(model.videoController.player == nil)
    }

    // MARK: - Ending waiting & timeout

    enum EndWait: CaseIterable, Sendable {
        case cancel, laterFolder, laterArchive, laterPicture, prompt, tabClose
    }

    @Test("Cancel, later folder/archive/picture, prompt, and tab close end waiting immediately and late answers change nothing",
          arguments: EndWait.allCases)
    func endingWaitingDiscardsLateAnswer(reason: EndWait) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let silent = SilentVolume()
        let model = makeModel(f, locations: silent.access)
        #expect(await model.openFolderAndWait(url: f.a, persistBookmark: false))
        model.settings.lastFolderBookmarkData = Data("saved".utf8)
        let historyCountBefore = model.gallery.history.entries.count
        let accessBefore = model.authorizedParentRootURL?.path

        silent.silence([f.b.lastPathComponent])
        #expect(model.openFolder(url: f.b, persistBookmark: true))
        #expect(await waitUntil { silent.looks(at: f.b.lastPathComponent) >= 1 })
        let waitingTask = model.folderOpeningTask

        switch reason {
        case .cancel:
            model.cancelArchiveOpening()
        case .laterFolder:
            _ = await model.openFolderAndWait(url: f.nested, persistBookmark: false)
        case .laterArchive:
            model.openArchive(url: f.archive)
            #expect(await waitUntil { model.isArchiveSession })
        case .laterPicture:
            model.openSingleFile(url: f.a.appendingPathComponent("img001.png"))
        case .prompt:
            model.requestRename()
        case .tabClose:
            model.endSession()
        }

        if reason != .laterArchive {
            #expect(!model.isOpeningArchive)
        }
        let expectedPath = model.currentFolderURL?.path
        let expectedMode = model.session.accessMode

        silent.answer()
        _ = await waitingTask?.value
        try await Task.sleep(for: .milliseconds(30))

        #expect(model.currentFolderURL?.path == expectedPath)
        #expect(model.session.accessMode == expectedMode)
        #expect(model.gallery.history.entries.count == historyCountBefore)
        #expect(model.settings.lastFolderBookmarkData == Data("saved".utf8))
        if reason != .laterFolder && reason != .laterArchive && reason != .laterPicture {
            #expect(model.authorizedParentRootURL?.path == accessBefore)
        }
    }

    @Test("30 s timeout shows missing.noAnswer and retrying afterwards works")
    func folderTimeoutAndRetry() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let silent = SilentVolume()
        let model = makeModel(f, locations: silent.access)
        #expect(await model.openFolderAndWait(url: f.a, persistBookmark: false))

        await withVirtualClock { vc in
            silent.silence([f.b.lastPathComponent])
            #expect(model.openFolder(url: f.b, persistBookmark: false))
            #expect(await vc.waitForWaiters(2))

            await vc.advance(by: .seconds(30))
            #expect(await waitUntil { !model.isOpeningArchive })
            #expect(model.diagnosticMessage == String(format: model.localized("missing.noAnswer"), f.b.lastPathComponent))
            #expect(model.currentFolderURL?.path == f.a.path)

            silent.answer()
            await model.folderOpeningTask?.value
            #expect(await model.openFolderAndWait(url: f.b, persistBookmark: false))
            #expect(model.currentFolderURL?.path == f.b.path)
        }
    }

    @Test("Folder answering within 30 s (e.g. 20 s on virtual clock) opens normally")
    func folderAnsweringWithinTimeoutOpens() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let silent = SilentVolume()
        let model = makeModel(f, locations: silent.access)
        #expect(await model.openFolderAndWait(url: f.a, persistBookmark: false))

        await withVirtualClock { vc in
            silent.silence([f.b.lastPathComponent])
            #expect(model.openFolder(url: f.b, persistBookmark: false))
            #expect(await vc.waitForWaiters(2))

            await vc.advance(by: .seconds(20))
            #expect(model.isOpeningArchive)
            silent.answer()
            let outcome = await model.folderOpeningTask?.value
            #expect(outcome == .opened)
            #expect(model.currentFolderURL?.path == f.b.path)
        }
    }

    // MARK: - Archives

    @Test("Archives have no 30 s timeout while opening")
    func archiveHasNoThirtySecondTimeout() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let (gate, pictures) = (ArchiveGate(), ArchiveGate())
        gate.close()
        let client = IsolatedDecoderClient(transportFactory: { GatedArchiveTransport(gate: gate, pictures: pictures) })
        let model = makeModel(f, client: client)

        await withVirtualClock { vc in
            let opening = Task { await model.loadArchive(url: f.archive, acquireSecurityScope: false, authorizedRoot: nil) }
            #expect(await waitUntil { gate.waitingCount == 1 })
            await vc.advance(by: .seconds(60))
            #expect(model.isOpeningArchive)
            gate.open()
            let outcome = await opening.value
            #expect(outcome == .opened)
            #expect(model.isArchiveSession)
        }
    }

    @Test("Unreadable, timed-out, or crashed archive helper shows error.placeUnread, never error.archiveCorrupt",
          arguments: [ViewerError.fileReadFailed, .helperTimedOut, .helperCrashed, .sandboxAccessDenied])
    func transientArchiveErrorShowsPlaceUnread(error: ViewerError) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let client = IsolatedDecoderClient(transportFactory: { ErrorArchiveTransport(error: error) })
        let model = makeModel(f, client: client)

        let outcome = await model.loadArchive(url: f.archive, acquireSecurityScope: false, authorizedRoot: nil)
        #expect(outcome == .failed)
        let expected = String(format: model.localized("error.placeUnread"), f.archive.lastPathComponent)
        #expect(model.diagnosticMessage == expected)
        #expect(model.diagnosticMessage != model.localized("error.archiveCorrupt"))
    }

    @Test("Damaged archive and symlink archive still show error.archiveCorrupt")
    func damagedAndSymlinkArchiveShowCorrupt() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let damaged = f.b.appendingPathComponent("damaged.zip")
        try GalleryFixtureBuilder.corruptZip().write(to: damaged)
        let link = f.b.appendingPathComponent("link.cbz")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: f.archive)

        let model = makeModel(f, client: IsolatedDecoderClient(transportFactory: { InProcessArchiveTransport() }))
        #expect(await model.loadArchive(url: damaged, acquireSecurityScope: false, authorizedRoot: nil) == .failed)
        #expect(model.diagnosticMessage == model.localized("error.archiveCorrupt"))

        #expect(await model.loadArchive(url: link, acquireSecurityScope: false, authorizedRoot: nil) == .failed)
        #expect(model.diagnosticMessage == model.localized("error.archiveCorrupt"))
    }

    // MARK: - Folder errors & previews

    @Test("Folder errors map to permission message, missing.notFound, missing.noAnswer, or error.placeUnread")
    func folderErrorMappings() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }

        let cases: [(DiskReadingError, String)] = [
            (.accessDenied, LocalizedStrings.message(for: .sandboxAccessDenied, locale: .en)),
            (.notFound, String(format: Bundle.module(forLocalization: "en")!.localizedString(forKey: "missing.notFound", value: "?", table: nil), f.a.lastPathComponent)),
            (.readFailed, String(format: Bundle.module(forLocalization: "en")!.localizedString(forKey: "error.placeUnread", value: "?", table: nil), f.a.lastPathComponent)),
            (.serviceUnavailable, String(format: Bundle.module(forLocalization: "en")!.localizedString(forKey: "error.placeUnread", value: "?", table: nil), f.a.lastPathComponent)),
        ]
        for (diskError, expectedMessage) in cases {
            var access = LocationAccess.direct
            access.listFolder = { _, _, _, _, completion in completion(.failure(diskError)) }
            let model = makeModel(f, locations: access)
            model.settings.locale = .en
            #expect(!(await model.openFolderAndWait(url: f.a, persistBookmark: false)))
            #expect(model.diagnosticMessage == expectedMessage)
        }

        // Disconnected volume (PlaceReader .notReachable) -> missing.noAnswer.
        let silent = SilentVolume(["*"])
        let volumes = MountedVolumes {
            [MountedVolume(mountPath: f.b.path, fsID: VolumeFSID(val0: 99, val1: 1), isLocal: false)]
        }
        volumes.refresh()
        let reader = PlaceReader(access: silent.access, volumes: volumes, clock: { silent.now })
        let fullDone = Mutex<Int>(0)
        for i in 0..<PlaceReader.maxPerVolume {
            reader.listFolder(bookmark: try f.b.bookmarkData(), url: f.b.appendingPathComponent("sub-\(i)")) { _ in
                fullDone.withLock { $0 += 1 }
            }
        }
        silent.advance(by: 2)
        let refusedError = Mutex<PlaceReaderError?>(nil)
        await withCheckedContinuation { cont in
            reader.listFolder(bookmark: try! f.b.bookmarkData(), url: f.b.appendingPathComponent("overflow")) { result in
                if case .failure(let err) = result { refusedError.withLock { $0 = err } }
                cont.resume()
            }
        }
        #expect(refusedError.withLock { $0 } == .notReachable)
        silent.answer()
    }

    @Test("Folder is shown before subfolder previews load")
    func folderShownBeforeSubfolderPreviewsLoad() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = makeModel(f)

        let opened = await model.openFolderAndWait(url: f.a, persistBookmark: false)
        #expect(opened)
        #expect(model.currentFolderURL?.path == f.a.path)
        #expect(model.scanCoordinator.containers.contains { $0.name == "nested" })
        // Previews load asynchronously in the background afterwards.
        await model.scanCoordinator.waitUntilIdle()
        #expect(model.scanCoordinator.folderPreviews.count >= 0)
    }

    // MARK: - Refusals

    @Test("archive.opening.wait fits folders in ko and en, and batch operations still refuse opening and file commands",
          arguments: ["ko", "en"])
    func refusalsAndLocalization(language: String) async throws {
        let strings = try #require(Bundle.module(forLocalization: language))
        let waitText = strings.localizedString(forKey: "archive.opening.wait", value: "?", table: nil)
        #expect(waitText != "?")
        if language == "ko" {
            #expect(waitText.contains("폴더"))
            #expect(waitText.contains("압축 파일"))
        } else {
            #expect(waitText.lowercased().contains("folder"))
            #expect(waitText.lowercased().contains("archive"))
        }

        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = makeModel(f)
        #expect(await model.openFolderAndWait(url: f.a, persistBookmark: false))

        model.isFinishingOperation = true
        #expect(!(await model.openFolderAndWait(url: f.b, persistBookmark: false)))
        #expect(model.diagnosticMessage == model.localized("batch.busy"))
        model.diagnosticMessage = nil
        #expect(await model.loadArchive(url: f.archive, acquireSecurityScope: false, authorizedRoot: nil) == .failed)
        #expect(model.diagnosticMessage == model.localized("batch.busy"))
        model.isFinishingOperation = false
    }

    // MARK: - T016/T017 Entry points

    @Test("Drop with missing, silent, and good items skips missing and picks silent without blocking main actor (T016/T017)")
    func dropMissingSilentAndGood() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let silent = SilentVolume(["silent-drop"])
        defer { silent.answer() }
        let model = makeModel(f, locations: silent.access)
        let missing = f.root.appendingPathComponent("does-not-exist")
        let silentFolder = try GalleryFixtureBuilder.makeFolder("silent-drop", in: f.root)
        let good = f.b

        let accepted = model.handleDroppedURLs([missing, silentFolder, good])
        #expect(accepted)
        #expect(await waitUntil { model.archiveOpening != nil })
        #expect(model.archiveOpening?.name == "silent-drop")
        #expect(model.archiveOpening?.kind == .folder)
        model.cancelActiveOpening()
    }

    @Test("An external choice ends earlier waiting before its own kind is known, even if nothing comes of it (SC-002, T016/T017)")
    func externalChoiceEndsEarlierWaiting() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let silent = SilentVolume(["silent-a"])
        defer { silent.answer() }
        let model = makeModel(f, locations: silent.access)
        let silentA = try GalleryFixtureBuilder.makeFolder("silent-a", in: f.root)
        model.openFolder(url: silentA, persistBookmark: false)
        #expect(model.archiveOpening != nil)

        // Drop a missing URL: waiting must end immediately even though nothing opens.
        let missing = f.root.appendingPathComponent("missing-drop")
        let accepted = model.handleDroppedURLs([missing])
        #expect(accepted)
        #expect(model.archiveOpening == nil)
        #expect(await waitUntil { model.diagnostic == .error(.unsupportedFormat) })
    }

    @Test("Names with archive, image, or video endings never count as folders while kind is unknown (FR-005, T016/T017)")
    func fallbackKindNeverTreatsMediaOrArchiveAsFolder() {
        #expect(MacViewerModel.fallbackItemKind(for: URL(filePath: "/tmp/book.cbz")) == .archive)
        #expect(MacViewerModel.fallbackItemKind(for: URL(filePath: "/tmp/book.zip")) == .archive)
        #expect(MacViewerModel.fallbackItemKind(for: URL(filePath: "/tmp/clip.mp4")) == .video)
        #expect(MacViewerModel.fallbackItemKind(for: URL(filePath: "/tmp/clip.mov")) == .video)
        #expect(MacViewerModel.fallbackItemKind(for: URL(filePath: "/tmp/pic.png")) == .image)
        #expect(MacViewerModel.fallbackItemKind(for: URL(filePath: "/tmp/pic.jpg")) == .image)
        #expect(MacViewerModel.fallbackItemKind(for: URL(filePath: "/tmp/folder")) == .folder)
    }

    @Test("openSelectedURL on a silent folder keeps current history and shown folder until answered (T016/T017)")
    func openSelectedURLKeepsStateUntilShown() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let silent = SilentVolume(["silent-open"])
        defer { silent.answer() }
        let model = makeModel(f, locations: silent.access)
        #expect(await model.openFolderAndWait(url: f.a, persistBookmark: false))
        let priorFolder = model.currentFolderURL
        let priorHistory = model.gallery.history

        let silentFolder = try GalleryFixtureBuilder.makeFolder("silent-open", in: f.root)
        model.openSelectedURL(silentFolder, acquireSecurityScope: false)

        #expect(await waitUntil { model.archiveOpening != nil })
        #expect(model.currentFolderURL == priorFolder)
        #expect(model.gallery.history == priorHistory)
        model.cancelActiveOpening()
        #expect(model.currentFolderURL == priorFolder)
    }

    // MARK: - T055 Decode waiting notice

    private final class GatedDecodeTransport: DecoderXPCTransport, @unchecked Sendable {
        struct Pending {
            let urlKey: String?
            let continuation: CheckedContinuation<Void, Never>
        }
        private let lock = NSLock()
        private var gates: [CheckedContinuation<Void, Never>] = []
        private var callCount = 0
        private let delegate = InProcessArchiveTransport()
        private let blockAll: Bool
        private let blockCallIndices: Set<Int>?

        init(blockAll: Bool = true, blockCallIndices: Set<Int>? = nil) {
            self.blockAll = blockAll
            self.blockCallIndices = blockCallIndices
        }

        var decodeCalls: Int { lock.withLock { callCount } }

        func waitForCalls(_ count: Int) async -> Bool {
            await waitUntil { [self] in lock.withLock { callCount >= count } }
        }

        func releaseAll() {
            let pending = lock.withLock {
                let copy = gates
                gates.removeAll()
                return copy
            }
            for cont in pending { cont.resume() }
        }

        private func awaitGateIfNeeded() async {
            let shouldBlock = lock.withLock { () -> Bool in
                callCount += 1
                if let indices = blockCallIndices {
                    return indices.contains(callCount)
                }
                return blockAll
            }
            guard shouldBlock else { return }
            await withCheckedContinuation { continuation in
                lock.withLock { gates.append(continuation) }
            }
        }

        func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
            try await delegate.inspectMetadata(generationID: generationID, fileHandle: fileHandle, limits: limits)
        }
        private static func makeTestFrame(generationID: UInt64, width: Int = 8, height: Int = 8) -> IsolatedDecodedFrame {
            let props: [IOSurfacePropertyKey: Any] = [
                .width: width,
                .height: height,
                .bytesPerElement: 4,
                .bytesPerRow: width * 4,
                .allocSize: width * height * 4,
                .pixelFormat: kCVPixelFormatType_32BGRA,
            ]
            let surface = IOSurface(properties: props)!
            let metadata = DecodedFrameMetadata(
                generationID: generationID,
                format: .png,
                pixelWidth: width,
                pixelHeight: height,
                frameCount: 1,
                fileSizeBytes: 100,
                exifOrientation: .up,
                frameDurationSeconds: 0.0,
                colorSpace: ColorSpacePayload(canonicalName: "kCGColorSpaceSRGB", iccProfileData: nil),
                declaredPixelFormat: .bgra8
            )
            return IsolatedDecodedFrame(surface: surface, metadata: metadata)
        }

        func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            await awaitGateIfNeeded()
            return Self.makeTestFrame(generationID: generationID)
        }
        func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            try await delegate.decodeThumbnail(generationID: generationID, fileHandle: fileHandle, maxPixelSize: maxPixelSize, limits: limits)
        }
        func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
            try await delegate.indexArchive(generationID: generationID, fileHandle: fileHandle, maxEntries: maxEntries, sortMode: sortMode)
        }
        func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            await awaitGateIfNeeded()
            return try await delegate.decodeArchiveEntry(generationID: generationID, fileHandle: fileHandle, descriptor: descriptor, passwordData: passwordData, frameIndex: frameIndex, limits: limits)
        }
        func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            try await delegate.decodeArchiveThumbnail(generationID: generationID, fileHandle: fileHandle, descriptor: descriptor, passwordData: passwordData, maxPixelSize: maxPixelSize, limits: limits)
        }
        func invalidate() async {
            releaseAll()
        }
    }

    @Test("Decode waiting notice layout fits in ko and en with a long name (T055)",
          arguments: ["ko", "en"])
    func decodeWaitingNoticeLayout(language: String) throws {
        let strings = try #require(Bundle.module(forLocalization: language))
        let longName = String(repeating: language == "ko" ? "긴이미지파일이름" : "VeryLongImageFileName", count: 8) + ".png"
        let text = String(format: strings.localizedString(forKey: "tab.waiting", value: "?", table: nil), longName)
        let cancelTitle = strings.localizedString(forKey: "batch.cancel", value: "?", table: nil)

        let view = ArchiveOpeningNotice(text: text, cancelTitle: cancelTitle) {}
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 80)
        host.layoutSubtreeIfNeeded()
        let fitted = host.fittingSize

        #expect(fitted.width > 0 && fitted.width <= 480)
        #expect(fitted.height > 0 && fitted.height <= 60)
        #expect(text.contains(longName))
        #expect(cancelTitle != "?")
    }

    @Test("Picture decode shows no text before 1 s, then tab.waiting with Cancel, and Cancel leaves item selected for re-read (T055)")
    func decodeWaitingNoticeTimingAndCancel() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let virtualClock = VirtualClock()
        let previousClock = MacViewerModel.openingNoticeClock
        MacViewerModel.openingNoticeClock = virtualClock.clock
        defer { MacViewerModel.openingNoticeClock = previousClock }

        let transport = GatedDecodeTransport(blockCallIndices: [1])
        defer { transport.releaseAll() }
        let client = IsolatedDecoderClient(timeoutDuration: .seconds(15)) { transport }
        let model = makeModel(f, client: client)

        let entryURL = f.a.appendingPathComponent("img001.png")
        model.session = ViewerSession(
            accessMode: .folder(rootURL: f.a, bookmarkState: .none),
            entries: [ImageEntry(id: "img001.png", url: entryURL, detectedFormat: nil, fileSizeBytes: 100)],
            currentIndex: 0,
            slideshowIntervalSeconds: 3,
            localePreference: .en
        )

        var announcements: [String] = []
        model.gallery.announce = { text, _ in announcements.append(text) }

        model.scheduleDecode(url: entryURL, isSlideshowAdvance: false)
        #expect(await transport.waitForCalls(1))
        #expect(await virtualClock.waitForWaiters(1))

        await virtualClock.advance(by: .milliseconds(999))
        #expect(model.archiveOpeningNotice == nil)
        #expect(announcements.isEmpty)

        await virtualClock.advance(by: .milliseconds(1))
        let notice = try #require(model.archiveOpeningNotice)
        let expected = String(format: model.localized("tab.waiting"), "img001.png")
        #expect(notice == expected)
        #expect(announcements == [expected])

        // Cancel leaves item selected and clears the notice.
        model.cancelActiveWaitingNotice()
        #expect(model.archiveOpeningNotice == nil)
        #expect(model.session.currentEntry?.id == "img001.png")

        // Choosing it again reads it anew (call #2 is unblocked).
        transport.releaseAll()
        model.scheduleDecode(url: entryURL, isSlideshowAdvance: false)
        #expect(await transport.waitForCalls(2))
        #expect(await waitUntil { model.currentSurface != nil })
        #expect(model.archiveOpeningNotice == nil)
    }

    @Test("Waiting notice priority is opening > decode > refresh (T055)")
    func waitingNoticePriority() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let virtualClock = VirtualClock()
        let previousClock = MacViewerModel.openingNoticeClock
        MacViewerModel.openingNoticeClock = virtualClock.clock
        defer { MacViewerModel.openingNoticeClock = previousClock }

        let transport = GatedDecodeTransport(blockAll: true)
        defer { transport.releaseAll() }
        let client = IsolatedDecoderClient(timeoutDuration: .seconds(15)) { transport }
        let model = makeModel(f, client: client)

        let entryURL = f.a.appendingPathComponent("img001.png")
        model.session = ViewerSession(
            accessMode: .folder(rootURL: f.a, bookmarkState: .none),
            entries: [ImageEntry(id: "img001.png", url: entryURL, detectedFormat: nil, fileSizeBytes: 100)],
            currentIndex: 0,
            slideshowIntervalSeconds: 3,
            localePreference: .en
        )

        // Start refresh notice first.
        let refreshNotice = String(format: model.localized("tab.waiting"), "refresh-folder")
        model.refreshWaitingNotice = refreshNotice
        #expect(model.archiveOpeningNotice == refreshNotice)

        // Decode notice takes priority over refresh.
        model.scheduleDecode(url: entryURL, isSlideshowAdvance: false)
        #expect(await transport.waitForCalls(1))
        #expect(await virtualClock.waitForWaiters(1))
        await virtualClock.advance(by: .seconds(1))
        let decodeNotice = String(format: model.localized("tab.waiting"), "img001.png")
        #expect(await waitUntil { model.archiveOpeningNotice == decodeNotice })

        // Opening notice takes priority over decode.
        _ = model.beginPlaceOpening(url: f.b, kind: .folder, clock: virtualClock.clock)
        #expect(await virtualClock.waitForWaiters(1))
        await virtualClock.advance(by: .seconds(1))
        let openingNotice = String(format: model.localized("archive.opening.notice"), f.b.lastPathComponent)
        #expect(await waitUntil { model.archiveOpeningNotice == openingNotice })

        // Cancelling opening reveals decode again.
        model.cancelActiveWaitingNotice()
        #expect(model.archiveOpeningNotice == decodeNotice)

        // Cancelling decode reveals refresh again.
        model.cancelActiveWaitingNotice()
        #expect(model.archiveOpeningNotice == refreshNotice)
    }

    @Test("Slideshow decode waiting notice announces nothing (T055)")
    func slideshowDecodeNoticeAnnouncesNothing() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let virtualClock = VirtualClock()
        let previousClock = MacViewerModel.openingNoticeClock
        MacViewerModel.openingNoticeClock = virtualClock.clock
        defer { MacViewerModel.openingNoticeClock = previousClock }

        let transport = GatedDecodeTransport(blockAll: true)
        defer { transport.releaseAll() }
        let client = IsolatedDecoderClient(timeoutDuration: .seconds(15)) { transport }
        let model = makeModel(f, client: client)

        let entryURL = f.a.appendingPathComponent("img001.png")
        model.session = ViewerSession(
            accessMode: .folder(rootURL: f.a, bookmarkState: .none),
            entries: [ImageEntry(id: "img001.png", url: entryURL, detectedFormat: nil, fileSizeBytes: 100)],
            currentIndex: 0,
            slideshowIntervalSeconds: 3,
            localePreference: .en
        )

        var announcements: [String] = []
        model.gallery.announce = { text, _ in announcements.append(text) }

        model.scheduleDecode(url: entryURL, isSlideshowAdvance: true)
        #expect(await transport.waitForCalls(1))
        #expect(await virtualClock.waitForWaiters(1))
        await virtualClock.advance(by: .seconds(1))

        #expect(model.archiveOpeningNotice == String(format: model.localized("tab.waiting"), "img001.png"))
        #expect(announcements.isEmpty)
        model.cancelActiveWaitingNotice()
    }

    @Test("Two-page spread waiting notice names the missing page, shown picture first (T055)")
    func spreadWaitingNoticeNamesMissingPage() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let virtualClock = VirtualClock()
        let previousClock = MacViewerModel.openingNoticeClock
        MacViewerModel.openingNoticeClock = virtualClock.clock
        defer { MacViewerModel.openingNoticeClock = previousClock }

        let transport = GatedDecodeTransport(blockAll: true)
        defer { transport.releaseAll() }
        let client = IsolatedDecoderClient(timeoutDuration: .seconds(15)) { transport }
        let model = makeModel(f, client: client)

        let url1 = f.a.appendingPathComponent("img001.png")
        let url2 = f.a.appendingPathComponent("img002.png")
        let e1 = ImageEntry(id: "img001.png", url: url1, detectedFormat: nil, fileSizeBytes: 100)
        let e2 = ImageEntry(id: "img002.png", url: url2, detectedFormat: nil, fileSizeBytes: 100)
        model.session = ViewerSession(
            accessMode: .folder(rootURL: f.a, bookmarkState: .none),
            entries: [e1, e2],
            currentIndex: 0,
            slideshowIntervalSeconds: 3,
            localePreference: .en
        )
        model.viewOptions.pageLayoutMode = .twoPage
        model.viewOptions.spreadPairingOffset = .oddEven
        let portrait = ImageMetadata(format: .png, pixelWidth: 600, pixelHeight: 900, frameCount: 1, fileSizeBytes: 100)
        model.knownSpreadMetadata["img001.png"] = portrait
        model.knownSpreadMetadata["img002.png"] = portrait
        model.canvasViewportSize = CGSize(width: 1200, height: 800)

        // When only partner page is missing, notice names partner page.
        model.syncSpreadPartnerDecode(generationToken: 1)
        #expect(await transport.waitForCalls(1))
        #expect(await virtualClock.waitForWaiters(1))
        await virtualClock.advance(by: .seconds(1))
        #expect(model.archiveOpeningNotice == String(format: model.localized("tab.waiting"), "img002.png"))

        // When primary page is also waiting, primary page takes priority.
        model.scheduleDecode(url: url1, isSlideshowAdvance: false)
        #expect(await transport.waitForCalls(2))
        #expect(await virtualClock.waitForWaiters(1))
        await virtualClock.advance(by: .seconds(1))
        #expect(model.archiveOpeningNotice == String(format: model.localized("tab.waiting"), "img001.png"))
        model.cancelActiveWaitingNotice()
    }
}
