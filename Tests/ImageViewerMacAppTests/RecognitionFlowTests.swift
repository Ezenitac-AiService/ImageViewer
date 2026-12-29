import AppKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import os
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T064 (contract C8, data-model §4 `RecognitionState`; FR-012, FR-014, FR-015, FR-020).
@Suite("019 Recognizing text in a window (T064)", .serialized)
@MainActor
struct RecognitionFlowTests {
    private let desk = RecognitionFlowTransport.Desk()
    private let clipboard = RevealRecorder()

    private func model(_ f: SessionFixture) -> MacViewerModel {
        MacViewerModel(context: f.context, isolatedDecoderClient: desk.client(), trashOperator: f.trash, clipboardPresenter: clipboard)
    }

    /// A window that shows the first image of folder A.
    private func showing(_ f: SessionFixture) async -> MacViewerModel {
        let model = model(f)
        _ = await model.openFolderAndWait(url: f.a, persistBookmark: false, acquireSecurityScope: false)
        #expect(await waitUntil { model.currentSurface != nil })
        return model
    }

    private func start(_ model: MacViewerModel) async {
        let before = desk.questions.count
        model.recognizeText()
        #expect(await waitUntil { desk.questions.count == before + 1 })
    }

    private func result(_ model: MacViewerModel, _ lines: String...) async {
        await start(model)
        let text = RecognizedText(lines: lines.enumerated().flatMap { RecognizedText.sample(contentsOf: [$0.element], from: $0.offset) })
        desk.questions.last?.answer(.success(text))
        #expect(await waitUntil { model.recognizedText != nil })
    }

    // MARK: Result and copying

    @Test("The text appears after the user asked for it, and only then; nothing is copied by itself")
    func result() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f)
        try await Task.sleep(for: .milliseconds(50))
        #expect(desk.questions.isEmpty && model.recognition == .idle && model.canRecognize)
        await result(model, "안녕 하세요", "Hello")
        #expect(desk.questions[0].source == .frame(0))
        #expect(model.recognizedText?.fullText == "안녕 하세요\nHello" && clipboard.copiedTexts.isEmpty)
        await model.copyRecognizedText()
        model.recognitionSelection = TextSelection(anchor: TextPosition(line: 0, character: 3), focus: TextPosition(line: 1, character: 2))
        await model.copyRecognizedText()
        model.selectAllRecognizedText()
        await model.copyRecognizedText()
        #expect(clipboard.copiedTexts == ["안녕 하세요\nHello", "하세요\nHe", "안녕 하세요\nHello"])
        // Asking again starts over.
        await start(model)
        #expect(model.recognizedText == nil && model.recognitionSelection == nil)
    }

    @Test("Without text a short notice says so, and errors have their own messages")
    func otherEndings() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f)
        for (answer, key) in [(.success(RecognizedText(lines: [])), "recognition.noText"), (.failure(ViewerError.helperCrashed), "recognition.failed"),
                              (.failure(ViewerError.helperTimedOut), "recognition.timedOut")] as [(Result<RecognizedText, any Error>, String)] {
            await start(model)
            desk.questions.last?.answer(answer)
            #expect(await waitUntil { model.recognition == .idle })
            #expect(model.gallery.notice?.kind == .recognition && model.gallery.notice?.text == model.localized(key))
        }
        // The file was written again after it was displayed.
        try Data(contentsOf: f.a.appendingPathComponent("img002.png")).write(to: f.a.appendingPathComponent("img001.png"))
        model.recognizeText()
        #expect(await waitUntil { model.recognition == .idle })
        #expect(model.gallery.notice?.text == model.localized("recognition.imageChanged") && desk.questions.count == 3)
        #expect(model.currentSurface != nil && model.diagnosticMessage == nil)
    }

    // MARK: Progress

    @Test("Progress is seen after 500 ms, and after 3 s it says that recognition is being prepared")
    func progress() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f)
        #expect(model.recognitionDelays == .init(progress: .milliseconds(500), preparing: .seconds(3)))
        // Far enough apart for a slow machine to see each of them.
        model.recognitionDelays = .init(progress: .seconds(1), preparing: .seconds(3))
        var low: [String] = []
        model.gallery.announce = { if $1 == .low { low.append($0) } }
        await start(model)
        #expect(model.recognition == .running(.quiet) && model.recognitionNotice == nil)
        #expect(await waitUntil { model.recognition == .running(.visible) })
        #expect(model.recognitionNotice == model.localized("recognition.running"))
        #expect(await waitUntil { model.recognition == .running(.preparing) })
        #expect(model.recognitionNotice == model.localized("recognition.preparing"))
        desk.questions.last?.answer(.success(.sample("done")))
        #expect(await waitUntil { model.recognizedText != nil })
        #expect(model.recognitionNotice == nil)
        try await Task.sleep(for: .milliseconds(250))
        #expect(model.recognizedText != nil, "an old timer changes nothing")
        #expect(low == [model.localized("recognition.running"), model.localized("recognition.preparing")])
    }

    @Test("The time of an earlier recognition does not count for the next one, also when its connection closes slowly")
    func earlierTimer() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f)
        desk.closingTime = .seconds(1)
        model.recognitionDelays = .init(progress: .milliseconds(100), preparing: .milliseconds(200))
        model.recognizeText()
        // Before the first timer can fire. The second one would need a minute.
        model.endRecognition()
        model.recognitionDelays = .init(progress: .seconds(60), preparing: .seconds(90))
        model.recognizeText()
        try await Task.sleep(for: .milliseconds(500))
        #expect(model.recognition == .running(.quiet))
        model.endRecognition()
    }

    @Test("The context menu of the image offers it only when there is something to read")
    func contextMenu() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f)
        let title = model.localized("menu.recognizeText")
        let item = try #require(model.canvasContextMenu()?.items.first { $0.title == title } as? ClosureMenuItem)
        _ = item.target?.perform(item.action)
        #expect(model.recognition == .running(.quiet))
        model.endRecognition()
        model.currentSurface = nil
        #expect(model.canvasContextMenu()?.items.contains { $0.title == title } == false)
    }

    @Test("Copying replaces the clipboard with exactly this text")
    func systemClipboard() async {
        let name = NSPasteboard.Name("iv-text-\(UUID().uuidString)")
        defer { NSPasteboard(name: name).releaseGlobally() }
        let presenter = SystemClipboardAndFinderPresenter(pasteboardName: name)
        #expect(await presenter.copyText("earlier"))
        #expect(await presenter.copyText("한글 one\ntwo\u{202E}"))
        #expect(NSPasteboard(name: name).string(forType: .string) == "한글 one\ntwo\u{202E}" && NSPasteboard(name: name).pasteboardItems?.count == 1)
    }

    // MARK: Ending

    enum Ending: CaseIterable, Sendable { case escape, nextImage, browser, hidden, closed, otherFolder, emptiedFolder, emptyFolder, encryptedArchive }

    private func end(_ model: MacViewerModel, _ ending: Ending, _ f: SessionFixture) async throws {
        switch ending {
        case .escape: #expect(model.endRecognition())
        case .nextImage: model.nextImage()
        case .browser: model.viewMode = .browser
        case .hidden: model.hideTab()
        case .closed: model.endSession()
        case .otherFolder: _ = await model.openFolderAndWait(url: f.b, persistBookmark: false, acquireSecurityScope: false)
        case .emptiedFolder:
            try FileManager.default.removeItem(at: f.a)
            f.session().publishChange(removed: [f.a], changesContainers: true)
        case .emptyFolder: try await f.openWithoutPicture(.emptyFolder, in: model)
        case .encryptedArchive: try await f.openWithoutPicture(.encryptedArchive, in: model)
        }
    }

    private final class RecognitionEndTracker: @unchecked Sendable {
        private let lock = NSLock()
        private var _endRecognitionsCount = 0
        private var _endCount = 0
        var endRecognitionsCount: Int { lock.withLock { _endRecognitionsCount } }
        var endCount: Int { lock.withLock { _endCount } }
        func recordEndRecognitions() { lock.withLock { _endRecognitionsCount += 1 } }
        func recordEnd() { lock.withLock { _endCount += 1 } }
    }

    private final class TrackingRecognitionTransport: DecoderXPCTransport, @unchecked Sendable {
        private let base: RecognitionFlowTransport
        private let tracker: RecognitionEndTracker

        init(base: RecognitionFlowTransport, tracker: RecognitionEndTracker) {
            self.base = base
            self.tracker = tracker
        }

        func recognizeText(generationID: UInt64, fileHandle: FileHandle, source: RecognitionSource, limits: ResourceLimits) async throws -> RecognitionReply {
            try await base.recognizeText(generationID: generationID, fileHandle: fileHandle, source: source, limits: limits)
        }
        func readCodes(generationID: UInt64, fileHandle: FileHandle, source: RecognitionSource, limits: ResourceLimits) async throws -> RecognizedCodesReply {
            try await base.readCodes(generationID: generationID, fileHandle: fileHandle, source: source, limits: limits)
        }
        func endRecognitions() async {
            tracker.recordEndRecognitions()
            await base.endRecognitions()
        }
        func invalidate() async { await base.invalidate() }
        func end() async {
            tracker.recordEnd()
            await base.end()
        }
        func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            try await base.decodeFrame(generationID: generationID, fileHandle: fileHandle, frameIndex: frameIndex, limits: limits)
        }
        func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            try await base.decodeArchiveEntry(generationID: generationID, fileHandle: fileHandle, descriptor: descriptor, passwordData: passwordData, frameIndex: frameIndex, limits: limits)
        }
        func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            try await base.decodeThumbnail(generationID: generationID, fileHandle: fileHandle, maxPixelSize: maxPixelSize, limits: limits)
        }
        func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            try await base.decodeArchiveThumbnail(generationID: generationID, fileHandle: fileHandle, descriptor: descriptor, passwordData: passwordData, maxPixelSize: maxPixelSize, limits: limits)
        }
        func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
            try await base.inspectMetadata(generationID: generationID, fileHandle: fileHandle, limits: limits)
        }
        func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
            try await base.indexArchive(generationID: generationID, fileHandle: fileHandle, maxEntries: maxEntries, sortMode: sortMode)
        }
    }

    @Test("A running recognition stops when the image is left, and its late answer never appears", arguments: Ending.allCases)
    func leavingWhileRunning(ending: Ending) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let tracker = RecognitionEndTracker()
        let desk = self.desk
        let model = MacViewerModel(
            context: f.context,
            isolatedDecoderClient: IsolatedDecoderClient {
                TrackingRecognitionTransport(base: RecognitionFlowTransport(desk: desk), tracker: tracker)
            },
            trashOperator: f.trash,
            clipboardPresenter: clipboard
        )
        _ = await model.openFolderAndWait(url: f.a, persistBookmark: false, acquireSecurityScope: false)
        #expect(await waitUntil { model.currentSurface != nil })
        await start(model)
        let late = desk.questions[0]
        try await end(model, ending, f)
        #expect(model.recognition == .idle && model.recognitionNotice == nil)
        #expect(await waitUntil { tracker.endRecognitionsCount == 1 }, "endRecognitions is sent when leaving")
        #expect(tracker.endCount == 0, "its connection stays open until the helper returns")
        late.answer(.success(.sample("too late")))
        #expect(await waitUntil { tracker.endCount == 1 }, "its connection is closed after returning")
        try await Task.sleep(for: .milliseconds(40))
        #expect(model.recognition == .idle && model.gallery.notice?.kind != .recognition)
        #expect(!model.endRecognition(), "Esc has nothing to end any more")
    }

    @Test("A visible result disappears when the image is left", arguments: Ending.allCases)
    func leavingWithResult(ending: Ending) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f)
        await result(model, "text")
        try await end(model, ending, f)
        #expect(model.recognition == .idle && model.recognizedText == nil && model.recognitionSelection == nil)
    }

    @Test("The old picture does not stay in a location that shows none, also when it was still being decoded", arguments: PlaceWithoutPicture.allCases)
    func oldPicture(place: PlaceWithoutPicture) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        for decoded in [true, false] {
            let model = model(f)
            _ = await model.openFolderAndWait(url: f.a, persistBookmark: false, acquireSecurityScope: false)
            if decoded { #expect(await waitUntil { model.currentSurface != nil }) }
            try await f.openWithoutPicture(place, in: model)
            #expect(model.currentSurface == nil && model.currentImage == nil && model.currentInfo == nil && !model.canRecognize)
            if place == .encryptedArchive {
                model.cancelArchivePasswordPrompt()
                #expect(!model.isArchivePasswordPresented)
            }
            try await Task.sleep(for: .milliseconds(100))
            #expect(model.currentSurface == nil && !model.canRecognize, "nor does it come back")
            model.recognizeText()
            #expect(model.recognition == .idle)
        }
    }

    @Test("An opening that fails or is cancelled keeps the picture and its result", arguments: [false, true])
    func openingThatFails(running: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f)
        // On a busy Mac the progress would appear meanwhile, which is another state.
        model.recognitionDelays = .init(progress: .seconds(60), preparing: .seconds(90))
        if running { await start(model) } else { await result(model, "text") }
        let (before, picture) = (model.recognition, model.currentSurface?.metadata.generationID)
        #expect(!(await model.openFolderAndWait(url: f.root.appendingPathComponent("none"), persistBookmark: false, acquireSecurityScope: false)))
        let damaged = f.b.appendingPathComponent("damaged.zip")
        try Data("not an archive".utf8).write(to: damaged)
        try Data("text".utf8).write(to: f.a.appendingPathComponent("note.txt"))
        for archive in [damaged, try f.zip(["note.txt"], named: "without images.zip")] {
            model.openArchive(url: archive)
            #expect(await waitUntil { !model.isOpeningArchive })
        }
        model.openArchive(url: f.archive)
        model.cancelArchiveOpening()
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.recognition == before && model.currentSurface?.metadata.generationID == picture && picture != nil)
        #expect(model.session.accessMode == .folder(rootURL: f.a, bookmarkState: .none))
    }

    @Test("The message of a refused archive leaves when a folder without images opens, and stays when a folder cannot be read (T130)")
    func oldMessage() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f)
        let broken = f.b.appendingPathComponent("broken.cbz")
        try Data("no archive".utf8).write(to: broken)
        let empty = try GalleryFixtureBuilder.makeFolder("empty", in: f.root)
        let locked = try GalleryFixtureBuilder.makeFolder("locked", in: f.root)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        func refuseArchive() async {
            model.openArchive(url: broken)
            #expect(await waitUntil { model.diagnosticMessage == model.localized("error.archiveCorrupt") })
        }
        await refuseArchive()
        #expect(await model.openFolderAndWait(url: empty, persistBookmark: false))
        #expect(model.session.entries.isEmpty && model.diagnosticMessage == nil)

        await refuseArchive()
        #expect(!(await model.openFolderAndWait(url: locked, persistBookmark: false)))
        #expect(model.diagnosticMessage != nil && model.currentFolderURL?.lastPathComponent == "empty")
        // An old message is gone after that as well.
        #expect((await model.openFolderAndWait(url: empty, persistBookmark: false)) && model.diagnosticMessage == nil)
    }

    @Test("Zoom, pan, and rotation keep the result")
    func viewChanges() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f)
        await result(model, "text")
        model.zoomBy(factor: 2)
        model.panBy(delta: CGPoint(x: 5, y: 5))
        model.rotateClockwise()
        #expect(model.recognizedText?.fullText == "text")
    }

    // MARK: When it is available

    @Test("It is not available in the browser, for videos, without an image, in a hidden tab, and under a prompt")
    func availability() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let empty = model(f)
        #expect(!empty.canRecognize)
        let model = await showing(f)
        #expect(model.canRecognize)
        model.viewMode = .browser
        #expect(!model.canRecognize)
        model.viewMode = .singleImage
        model.requestRename(model.session.currentEntry)
        #expect(model.isRenamePresented && !model.canRecognize)
        model.recognizeText()
        #expect(model.recognition == .idle)
        model.cancelRename()
        #expect(model.canRecognize)
        model.hideTab()
        #expect(!model.canRecognize)
        try Data([0]).write(to: f.b.appendingPathComponent("a.mp4"))
        let video = self.model(f)
        video.openSingleVideo(url: f.b.appendingPathComponent("a.mp4"))
        #expect(!video.canRecognize)
        video.recognizeText()
        #expect(video.recognition == .idle && desk.questions.isEmpty)
    }

    // MARK: Animated images and archives

    @Test("An animated image stands still while its frame is read and the result is seen, and goes on afterwards")
    func animation() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let url = try movingImage(f)
        let model = model(f)
        model.openSingleFile(url: url)
        #expect(await waitUntil { (model.currentSurface?.frameIndex ?? 0) > 0 })
        await start(model)
        let index = try #require(model.currentSurface?.frameIndex)
        #expect(desk.questions[0].source == .frame(index))
        try await Task.sleep(for: .milliseconds(400))
        #expect(model.currentSurface?.frameIndex == index && model.recognition != .idle)
        desk.questions[0].answer(.success(.sample("Frame")))
        #expect(await waitUntil { model.recognizedText != nil })
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.currentSurface?.frameIndex == index && model.recognizedText != nil)
        model.endRecognition()
        #expect(await waitUntil { model.currentSurface?.frameIndex != index })
    }

    @Test("An animated image goes on after a file action on it that failed, and stays turned (T149)", arguments: ["trash", "move", "rename"])
    func animationAfterFailure(action: String) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        f.context.settings.update { $0.confirmBeforeTrash = false }
        let url = try movingImage(f)
        f.trash.failOn(url.lastPathComponent)
        let model = model(f)
        model.openSingleFile(url: url)
        #expect(await waitUntil { (model.currentSurface?.frameIndex ?? 0) > 0 })
        model.rotateClockwise()
        let transform = model.session.transform
        switch action {
        case "trash":
            model.requestMoveToTrash()
            await model.waitForActiveFileCommand()
        case "move":
            try Data("in the way".utf8).write(to: f.a.appendingPathComponent(url.lastPathComponent))
            await model.moveCurrentToFolderAsync(destinationFolderURL: f.a)
        default:
            let folder = url.deletingLastPathComponent().path
            model.requestRename()
            model.renameBaseNameInput = "new"
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder)
            await model.confirmRenameAsync()
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
            #expect(model.renameError != nil)
        }
        #expect(action == "rename" || model.diagnosticMessage != nil)
        var shown: Set<Int> = []
        #expect(await waitUntil(timeout: .seconds(10)) {
            if let index = model.currentSurface?.frameIndex { shown.insert(index) }
            return shown.count > 1
        })
        #expect(model.session.transform == transform)
    }

    @Test("A recognition that starts while the next frame is about to be shown keeps the frame it reads")
    func recognitionBetweenFrames() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = model(f)
        let (arrived, free) = (DispatchSemaphore(value: 0), DispatchSemaphore(value: 0))
        let isWaiting = OSAllocatedUnfairLock(initialState: false)
        defer { free.signal() }
        // The next frame arrives, and the question whether it is still wanted has to wait.
        desk.afterDecoding = { [coordinator = model.generationCoordinator] index in
            guard index == 1 else { return }
            Task { await coordinator.keepBusy(until: free) { arrived.signal() } }
            await withCheckedContinuation { continuation in DispatchQueue.global().async { arrived.wait(); continuation.resume() } }
            isWaiting.withLock { $0 = true }
        }
        model.openSingleFile(url: try movingImage(f))
        #expect(await waitUntil { isWaiting.withLock { $0 } })
        desk.afterDecoding = nil
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.currentSurface?.frameIndex == 0)
        await start(model)
        free.signal()
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.currentSurface?.frameIndex == 0 && desk.questions[0].source == .frame(0))
        desk.questions[0].answer(.success(.sample("Frame")))
        #expect(await waitUntil { model.recognizedText != nil })
        try await Task.sleep(for: .milliseconds(150))
        #expect(model.currentSurface?.frameIndex == 0 && model.recognizedText != nil)
        model.endRecognition()
        #expect(await waitUntil { model.currentSurface?.frameIndex != 0 })
    }

    /// Four frames that follow each other after `0.1 s`.
    private func movingImage(_ f: SessionFixture) throws -> URL {
        let url = f.b.appendingPathComponent("moving.gif")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 4, nil))
        for index in 0..<4 {
            CGImageDestinationAddImage(destination, RecognitionFixtureBuilder.page(["Frame \(index)"], size: CGSize(width: 300, height: 100), fontSize: 30),
                                       [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    @Test("An image in an archive is read from the archive, with the password that opened it", arguments: [nil, "pass 1"] as [String?])
    func archive(password: String?) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let archive = try f.zip(["img001.png"], password: password)
        let model = model(f)
        model.openArchive(url: archive)
        if let password {
            #expect(await waitUntil { model.isArchivePasswordPresented })
            #expect(!model.canRecognize)
            model.submitArchivePassword(password)
        }
        #expect(await waitUntil { model.currentSurface != nil && model.canRecognize })
        await start(model)
        guard case .archiveEntry(let entry, let data, 0) = desk.questions[0].source else { return #expect(Bool(false), "not read from the archive") }
        #expect(entry.id == "img001.png" && data == password.map { Data($0.utf8) })
        desk.questions[0].answer(.success(.sample("in the archive")))
        #expect(await waitUntil { model.recognizedText?.fullText == "in the archive" })
    }

    @Test("Nothing is read while the picture on screen is not that of the current item (T172)", arguments: [true, false])
    func delayedPicture(inArchive: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = model(f)
        if inArchive { model.openArchive(url: try f.zip(["img001.png", "img002.png"])) } else { _ = await model.openFolderAndWait(url: f.a, persistBookmark: false) }
        #expect(await waitUntil { model.currentSurface != nil && model.canRecognize })
        let gate = ArchiveGate()
        gate.close()
        desk.afterDecoding = { _ in await gate.pass() }
        model.selectEntry(at: 1)
        #expect(await waitUntil { gate.waitingCount == 1 })
        #expect(model.session.currentIndex == 1 && model.currentSurface != nil && !model.canRecognize)
        model.recognizeText()
        model.readQRCodes()
        #expect(model.recognition == .idle && model.recognitionTask == nil && model.gallery.notice == nil)
        gate.open()
        #expect(await waitUntil { model.canRecognize })
        await start(model)
        #expect(desk.questions.count == 1)
        if inArchive, case .archiveEntry(let entry, _, _) = desk.questions[0].source { #expect(entry.id == "img002.png") }
    }

    @Test("Two pages side by side offer no recognition, and a result of one page goes when the second one comes (T172)")
    func twoPages() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f)
        await result(model, "one page")
        model.setPageLayoutMode(.twoPage)
        try #require(model.activeSpread?.isPaired == true)
        #expect(model.recognition == .idle && !model.canRecognize)
        model.recognizeText()
        #expect(desk.questions.count == 1 && model.recognitionTask == nil)
        model.setPageLayoutMode(.single)
        #expect(model.canRecognize)
    }

    @Test("A result of one page goes when turning it brings the second page back (T149)", arguments: [true, false])
    func turnedPages(clockwise: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f)
        for entry in model.session.entries {
            model.knownSpreadMetadata[entry.id] = ImageMetadata(format: .png, pixelWidth: 600, pixelHeight: 900, frameCount: 1, fileSizeBytes: 1, exifOrientation: .up)
        }
        model.setPageLayoutMode(.twoPage)
        try #require(model.activeSpread?.isPaired == true)
        func turn() { if clockwise { model.rotateClockwise() } else { model.rotateCounterClockwise() } }
        turn()
        try #require(model.activeSpread?.isPaired == false)
        #expect(model.secondaryEntryID == nil && model.canRecognize)
        await result(model, "one page")
        turn()
        #expect(model.activeSpread?.isPaired == true && model.recognition == .idle && !model.canRecognize)
    }

    @Test("An animated image in an archive stands still while it is read and the result is seen, and goes on afterwards (021 T014)",
          arguments: [nil, "pass 1"] as [String?])
    func animationInArchive(password: String?) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        try FileManager.default.moveItem(at: try movingImage(f), to: f.a.appendingPathComponent("moving.gif"))
        let archive = try f.zip(["moving.gif"], password: password)
        let model = model(f)
        model.openArchive(url: archive)
        if let password {
            #expect(await waitUntil { model.isArchivePasswordPresented })
            model.submitArchivePassword(password)
        }
        #expect(await waitUntil { (model.currentSurface?.frameIndex ?? 0) > 0 })
        await start(model)
        let index = try #require(model.currentSurface?.frameIndex)
        guard case .archiveEntry(_, let data, let read) = desk.questions[0].source else { return #expect(Bool(false), "not read from the archive") }
        #expect(data == password.map { Data($0.utf8) } && read == index)
        try await Task.sleep(for: .milliseconds(400))
        #expect(model.currentSurface?.frameIndex == index && model.recognition != .idle)
        desk.questions[0].answer(.success(.sample("Frame")))
        #expect(await waitUntil { model.recognizedText != nil })
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.currentSurface?.frameIndex == index && model.recognizedText != nil)
        model.endRecognition()
        #expect(await waitUntil { model.currentSurface?.frameIndex != index })
        #expect(model.diagnostic == nil && !model.isArchivePasswordPresented)
        // QR codes are looked for in the frame that is seen as well.
        #expect(await waitUntil { (model.currentSurface?.frameIndex ?? 0) > 0 })
        model.readQRCodes()
        #expect(await waitUntil { desk.questions.count == 2 })
        guard case .archiveEntry(_, _, let looked) = desk.questions[1].source else { return #expect(Bool(false), "not read from the archive") }
        #expect(desk.questions[1].wantsCodes && looked > 0 && looked == model.currentSurface?.frameIndex)
        model.endRecognition()
    }

    @Test("The text of an animated image in an archive is that of the frame that is seen (021)", arguments: [nil, "pass 1"] as [String?])
    func textOfTheFrameInAnArchive(password: String?) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        try FileManager.default.moveItem(at: try movingImage(f), to: f.a.appendingPathComponent("moving.gif"))
        let model = MacViewerModel(context: f.context, isolatedDecoderClient: RecognitionFlowTransport.Desk(reads: true).client(), trashOperator: f.trash,
                                   clipboardPresenter: clipboard)
        defer { model.endSession() }
        model.openArchive(url: try f.zip(["moving.gif"], password: password))
        if let password {
            #expect(await waitUntil { model.isArchivePasswordPresented })
            model.submitArchivePassword(password)
        }
        #expect(await waitUntil { (model.currentSurface?.frameIndex ?? 0) > 0 })
        let index = try #require(model.currentSurface?.frameIndex)
        model.recognizeText()
        #expect(await waitUntil { model.recognizedText != nil || model.recognition == .idle })
        #expect(model.currentSurface?.frameIndex == index && model.recognizedText?.fullText == "Frame \(index)")
    }

    // MARK: Keys

    private func key(_ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags = [], in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                      characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    @Test("⌘C, ⌘A, and Esc belong to a result while it is seen, and to a focused text field before that")
    func keys() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let delegate = ImageViewerAppDelegate()
        delegate.coordinator = WindowCoordinator(context: f.context, makeModel: { self.model(f) }, makeWindow: { OffscreenWindow() }, frameName: nil)
        delegate.coordinator.open([f.a])
        #expect(await waitUntil { !delegate.coordinator.hasPendingExternalOpens && delegate.coordinator.controllers.count == 1 })
        let controller = try #require(delegate.coordinator.controllers.first)
        defer { controller.window.close() }
        let (model, window) = (controller.model, controller.window)
        #expect(await waitUntil { model.currentSurface != nil })
        let (copy, all, escape) = (try key("c", code: 8, .command, in: window), try key("a", code: 0, .command, in: window), try key("\u{1b}", code: 53, in: window))
        #expect(delegate.handleKeyDown(copy) === copy && delegate.handleKeyDown(all) === all && clipboard.copiedTexts.isEmpty)
        await result(model, "one", "two")
        #expect(delegate.handleKeyDown(all) == nil)
        let shown = try #require(model.recognizedText)
        #expect(model.recognitionSelection == ImageViewerCore.TextSelection.all(of: shown))
        #expect(delegate.handleKeyDown(copy) == nil)
        #expect(await waitUntil { clipboard.copiedTexts == ["one\ntwo"] })

        let field = NSTextView(frame: CGRect(x: 0, y: 0, width: 50, height: 20))
        window.contentView?.addSubview(field)
        #expect(window.makeFirstResponder(field))
        #expect(delegate.handleKeyDown(copy) === copy && clipboard.copiedTexts.count == 1)
        window.makeFirstResponder(nil)
        field.removeFromSuperview()

        #expect(delegate.handleKeyDown(escape) == nil && model.recognition == .idle)
        #expect(delegate.handleKeyDown(escape) === escape)
        await start(model)
        #expect(delegate.handleKeyDown(copy) === copy, "there is nothing to copy yet")
        #expect(delegate.handleKeyDown(escape) == nil && model.recognition == .idle)
    }

    // MARK: Privacy

    @Test("Recognized text is in no message, notice, title, or setting")
    func content() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f)
        await result(model, "SECRET-4711")
        await model.copyRecognizedText()
        try model.context.settings.save()
        let texts = [model.gallery.notice?.text, model.diagnosticMessage, model.recognitionNotice,
                     ViewerWindowController.title(for: model.session, viewMode: model.viewMode), try String(contentsOf: f.store.fileURL, encoding: .utf8)]
        #expect(texts.allSatisfy { $0?.contains("SECRET") != true })
        #expect(!"\(String(describing: RecognitionError.failed))".contains("SECRET"))
    }
}

extension RecognizedText {
    /// One line at the place with this number.
    fileprivate static func sample(contentsOf lines: [String], from number: Int) -> [RecognizedTextLine] {
        lines.enumerated().map { offset, text in
            let (y, width) = (0.1 + 0.1 * Double(number + offset), 0.8 / Double(max(text.count, 1)))
            return RecognizedTextLine(text: text, box: NormalizedQuad(x: 0.1, y: y, width: 0.8, height: 0.05),
                                      characterBoxes: (0..<text.count).map { NormalizedQuad(x: 0.1 + width * Double($0), y: y, width: width, height: 0.05) })
        }
    }
}

extension GenerationCoordinator {
    /// Answers nobody until the semaphore is signalled.
    fileprivate func keepBusy(until free: DispatchSemaphore, _ started: @Sendable () -> Void) {
        started()
        free.wait()
    }
}
