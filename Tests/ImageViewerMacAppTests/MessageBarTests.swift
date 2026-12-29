import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// Writes no tag, as a locked file answers.
private struct FailingTags: FinderTagging {
    func readTagNames(at url: URL) throws -> [String] { [] }
    func writeTagNames(_ tagNames: [String], at url: URL) throws { throw CocoaError(.fileWriteNoPermission) }
}

/// `019` T169 (FR-027 (g), Constitution VII "Honest Outcomes"): a message goes only with what it belongs to. The pictures are
/// decoded with the real code of the helper, and their answers can be held back.
@Suite("019 The message bar (T169, T139, T142)", .serialized)
@MainActor
struct MessageBarTests {
    private let pictures = ArchiveGate()

    /// `damaged` files of folder A cannot be decoded.
    private func fixture(damaged: Int...) throws -> SessionFixture {
        let f = try SessionFixture.build()
        for number in damaged { try Data("no picture".utf8).write(to: f.a.appendingPathComponent(SessionFixture.names[number - 1])) }
        return f
    }

    private func session(_ f: SessionFixture, organizer: FileOrganizing = SystemFileOrganizer()) -> MacViewerModel {
        let pictures = pictures
        return MacViewerModel(
            context: f.context,
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: {
                GatedArchiveTransport(pictures: pictures, decoder: RecognitionFlowTransport(desk: .init()))
            }),
            trashOperator: f.trash, fileOrganizer: organizer, finderTagOperator: FailingTags(), clipboardPresenter: RevealRecorder())
    }

    /// Shows the first picture of folder A.
    private func showing(_ f: SessionFixture, at index: Int = 0, organizer: FileOrganizing = SystemFileOrganizer()) async -> MacViewerModel {
        let model = session(f, organizer: organizer)
        await model.openFolderAndWait(url: f.a, persistBookmark: false)
        await model.decodeTask?.value
        if index > 0 { await open(index, in: model) }
        return model
    }

    private func open(_ index: Int, in model: MacViewerModel) async {
        model.selectEntry(at: index)
        await model.decodeTask?.value
    }

    /// Starts to decode an item and waits until its answer is held back.
    private func hold(_ index: Int, in model: MacViewerModel, slideshow: Bool = false) async {
        pictures.close()
        if slideshow { model.nextImage(isSlideshowAdvance: true) } else { model.selectEntry(at: index) }
        #expect(await waitUntil { pictures.waitingCount == 1 })
    }

    private func answer(_ model: MacViewerModel) async {
        pictures.open()
        await model.decodeTask?.value
    }

    private func tagFailed(_ model: MacViewerModel) -> String { model.localized("error.tagFailed") }
    private func pictureError(_ model: MacViewerModel) -> String { LocalizedStrings.message(for: .unsupportedFormat, locale: model.settings.locale) }

    enum Action: CaseIterable { case tag, copy }

    /// A file action that fails. The copy leaves a file at the destination, which its message names.
    private func fail(_ action: Action, in model: MacViewerModel, _ f: SessionFixture) async throws -> String {
        switch action {
        case .tag: await model.toggleColorTagAsync(.red)
        case .copy: await model.copyCurrentToFolderAsync(destinationFolderURL: f.b)
        }
        let message = try #require(model.diagnosticMessage)
        if action == .copy { #expect(message.contains("img00")) }
        return message
    }

    private func leavingOrganizer(_ f: SessionFixture) -> FileOrganizing {
        for name in SessionFixture.names {
            f.trash.failOn(name)
            try? FileManager.default.removeItem(at: f.b.appendingPathComponent(name))
        }
        return PartialCopyOrganizer()
    }

    // MARK: T169 — while a picture is being decoded

    @Test("The message of a file action stays when the picture appears", arguments: Action.allCases)
    func staysWhenThePictureAppears(action: Action) async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let model = await showing(f, organizer: action == .copy ? leavingOrganizer(f) : SystemFileOrganizer())
        await hold(1, in: model)
        let message = try await fail(action, in: model, f)
        await answer(model)
        #expect(model.currentSurface != nil && model.diagnosticMessage == message)
        // The next picture that the user opens takes it away.
        await open(2, in: model)
        #expect(model.diagnosticMessage == nil)
    }

    @Test("The error of a picture waits until the message of a file action is gone", arguments: Action.allCases)
    func errorWaits(action: Action) async throws {
        let f = try fixture(damaged: 2)
        defer { f.cleanUp() }
        let model = await showing(f, organizer: action == .copy ? leavingOrganizer(f) : SystemFileOrganizer())
        await hold(1, in: model)
        let message = try await fail(action, in: model, f)
        await answer(model)
        #expect(model.currentSurface == nil && model.diagnosticMessage == message)
        model.diagnostic = nil
        #expect(model.diagnosticMessage == pictureError(model))
        // Closed, it does not come again.
        model.diagnostic = nil
        #expect(model.diagnosticMessage == nil)
    }

    @Test("The waiting error does not follow to another picture")
    func waitingErrorIsForgotten() async throws {
        let f = try fixture(damaged: 2)
        defer { f.cleanUp() }
        let model = await showing(f)
        await hold(1, in: model)
        _ = try await fail(.tag, in: model, f)
        await answer(model)
        await open(2, in: model)
        #expect(model.currentSurface != nil && model.diagnosticMessage == nil)
        model.diagnostic = nil
        #expect(model.diagnosticMessage == nil)
    }

    @Test("A message in the place of the error of the picture gives it back when it is closed, and it is said once (T149)")
    func errorComesBack() async throws {
        let f = try fixture(damaged: 2)
        defer { f.cleanUp() }
        let model = await showing(f, at: 1)
        let ear = await listen(to: model)
        await turn()
        ear.texts = []
        let message = try await fail(.tag, in: model, f)
        _ = try await fail(.tag, in: model, f)
        await turn()
        model.closeMessage()
        await turn()
        // `028`: async off-main-actor tagging yields between the two calls, so both failures speak (matching L436).
        #expect(model.diagnosticMessage == pictureError(model) && ear.texts == [message, message])
        model.closeMessage()
        #expect(model.diagnosticMessage == nil)
        _ = try await fail(.tag, in: model, f)
        await open(2, in: model)
        #expect(model.diagnosticMessage == nil && model.currentSurface != nil)
    }

    @Test("The error that a message replaced does not come back when its picture is gone, and nothing of the picture stays (T149)", arguments: [true, false])
    func movedIntoNewFolder(isDamaged: Bool) async throws {
        let f = try isDamaged ? fixture(damaged: 1) : fixture()
        defer { f.cleanUp() }
        for name in SessionFixture.names.dropFirst() { try FileManager.default.removeItem(at: f.a.appendingPathComponent(name)) }
        let model = await showing(f)
        _ = try await fail(.tag, in: model, f)
        model.requestNewFolderFromSelection(model.browserItems.filter { $0.name == "img001.png" })
        #expect(await model.confirmNewFolder() != nil)
        await model.decodeTask?.value
        #expect(model.session.currentEntry == nil && model.diagnosticMessage == nil && model.currentSurface == nil)
    }

    @Test("An error that was said is not said again when the same picture is decoded again behind a message (T149)", arguments: [true, false])
    func decodedAgainBehindMessage(byHiding: Bool) async throws {
        let f = try fixture(damaged: 1)
        defer { f.cleanUp() }
        f.trash.failOn("img003.png")
        let model = await showing(f)
        let ear = await listen(to: model)
        await turn()
        ear.texts = []
        if byHiding {
            _ = try await fail(.tag, in: model, f)
            await turn()
            for _ in 0..<2 {  // the second one comes before the first one has its answer
                model.hideTab()
                model.showTab()
            }
        } else {
            await model.requestBatchTrash(model.items("img002.png", "img003.png"))
            await model.confirmBatchTrash()
        }
        await model.decodeTask?.value
        await turn()
        #expect(model.diagnosticMessage != nil && model.diagnosticMessage != pictureError(model))
        model.closeMessage()
        await turn()
        #expect(model.diagnosticMessage == pictureError(model) && ear.texts.count == 1, "\(ear.texts)")
        // The user opens it: said again.
        await open(1, in: model)
        await open(0, in: model)
        await turn()
        #expect(ear.texts.count == 2)
    }

    @Test("The error of a picture that another window renames is not said again (T149)", arguments: [true, false])
    func renamedElsewhere(isSingleFile: Bool) async throws {
        let f = try fixture(damaged: 1)
        defer { f.cleanUp() }
        let model = isSingleFile ? session(f) : await showing(f)
        if isSingleFile {
            model.openSingleFile(url: f.a.appendingPathComponent("img001.png"))
            await model.decodeTask?.value
        }
        #expect(model.diagnosticMessage == pictureError(model))
        let ear = await listen(to: model)
        await turn()
        ear.texts = []
        let other = await f.session(showing: f.a)
        other.requestRename(other.session.entries.first)
        other.renameBaseNameInput = "img001b"
        await other.confirmRenameAsync()
        #expect(await waitUntil { model.session.currentEntry?.url.lastPathComponent == "img001b.png" })
        await model.decodeTask?.value
        await turn()
        #expect(model.diagnosticMessage == pictureError(model) && ear.texts.isEmpty, "\(ear.texts)")
    }

    enum Refused: CaseIterable { case trash, move, rename }

    @Test("A file action that fails while the picture is being decoded does not leave the picture before it on screen (T149)", arguments: Refused.allCases)
    func failsWhileDecoding(action: Refused) async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        f.context.settings.update { $0.confirmBeforeTrash = false }
        f.trash.failOn("img002.png")
        let model = await showing(f)
        let first = model.currentSurface?.metadata.generationID
        await hold(1, in: model)
        switch action {
        case .trash:
            model.requestMoveToTrash()
            await model.waitForActiveFileCommand()
        case .move:
            try Data("in the way".utf8).write(to: f.b.appendingPathComponent("img002.png"))
            await model.moveCurrentToFolderAsync(destinationFolderURL: f.b)
        case .rename:
            model.requestRename()
            model.renameBaseNameInput = "new"
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: f.a.path)
            await model.confirmRenameAsync()
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.a.path)
            #expect(model.renameError != nil)
        }
        let message = model.diagnosticMessage
        #expect((message == nil) == (action == .rename))
        pictures.open()
        #expect(await waitUntil(timeout: .seconds(5)) { model.isPictureOfCurrentItem })
        #expect(model.session.currentEntry?.id == "img002.png" && model.currentInfo?.basename == "img002.png")
        #expect(model.currentSurface?.metadata.generationID != first && model.diagnosticMessage == message)
    }

    @Test("Settings that cannot be read are said once, and not again with each new tab (T149)")
    func settingsError() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try Data("{".utf8).write(to: f.root.appendingPathComponent("broken.json"))
        let context = ViewerAppContext(settingsStore: SettingsStore(fileURL: f.root.appendingPathComponent("broken.json")), locationAccess: .direct)
        var said: [String] = []
        for _ in 0..<2 {
            let model = MacViewerModel(context: context, trashOperator: f.trash, clipboardPresenter: RevealRecorder())
            model.gallery.announce = { text, _ in said.append(text) }
            #expect(model.diagnosticMessage != nil)
            await turn()
        }
        #expect(said.count == 1)
    }

    @Test("The Rename prompt shows an extension without characters that break the line (T149)")
    func extensionInPrompt() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let model = await showing(f)
        let hosted = Hosted(RenameOverlay(model: model, originalExtension: "g\u{2028}p\nj"), size: CGSize(width: 400, height: 300))
        defer { hosted.window.close() }
        await AccessibilityTree.enabled {
            await hosted.layout()
            let texts = AccessibilityTree.elements(in: hosted.host).compactMap(\.text)
            #expect(texts.contains(".gpj"), "\(texts)")
        }
    }

    @Test("The same message given again while the picture is being decoded stays")
    func sameMessageAgain() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let model = await showing(f)
        let message = try await fail(.tag, in: model, f)
        await hold(1, in: model)
        #expect(try await fail(.tag, in: model, f) == message)
        await answer(model)
        #expect(model.diagnosticMessage == message)
    }

    @Test("An old message goes when the picture that the user opened appears, and its error replaces the message")
    func oldMessageGoes() async throws {
        let f = try fixture(damaged: 3)
        defer { f.cleanUp() }
        let model = await showing(f)
        let message = try await fail(.tag, in: model, f)
        await hold(1, in: model)
        #expect(model.diagnosticMessage == message)
        await answer(model)
        #expect(model.diagnosticMessage == nil)
        _ = try await fail(.tag, in: model, f)
        await open(2, in: model)
        #expect(model.diagnosticMessage == pictureError(model))
        await open(3, in: model)
        #expect(model.diagnosticMessage == nil)
    }

    // MARK: T169 — what comes by itself

    @Test("A message stays over the next pictures of the slideshow and goes with the one that the user opens", arguments: Action.allCases)
    func slideshow(action: Action) async throws {
        let f = try fixture(damaged: 3)
        defer { f.cleanUp() }
        let model = await showing(f, organizer: action == .copy ? leavingOrganizer(f) : SystemFileOrganizer())
        let message = try await fail(action, in: model, f)
        for _ in 0..<3 {  // the second one cannot be decoded
            model.nextImage(isSlideshowAdvance: true)
            await model.decodeTask?.value
            #expect(model.diagnosticMessage == message)
        }
        await open(4, in: model)
        #expect(model.diagnosticMessage == nil)
    }

    @Test("The error of a picture goes with the next one of the slideshow, before it is decoded")
    func slideshowError() async throws {
        let f = try fixture(damaged: 2)
        defer { f.cleanUp() }
        let model = await showing(f, at: 1)
        #expect(model.diagnosticMessage == pictureError(model))
        await hold(2, in: model, slideshow: true)
        #expect(model.diagnosticMessage == nil)
        await answer(model)
        #expect(model.currentSurface != nil && model.diagnosticMessage == nil)
    }

    @Test("A tab that is shown again keeps the error of its picture, once")
    func shownAgain() async throws {
        let f = try fixture(damaged: 1)
        defer { f.cleanUp() }
        let model = await showing(f)
        model.hideTab()
        model.showTab()
        #expect(model.diagnosticMessage == pictureError(model))
        await model.decodeTask?.value
        #expect(model.diagnosticMessage == pictureError(model))
        model.diagnostic = nil
        #expect(model.diagnosticMessage == nil)
    }

    enum Place: CaseIterable { case otherWindow, hiddenTab, lastItem }

    @Test("The error of a picture that is deleted elsewhere goes with it", arguments: Place.allCases)
    func deletedElsewhere(place: Place) async throws {
        let f = try fixture(damaged: 1)
        defer { f.cleanUp() }
        if place == .lastItem { for name in SessionFixture.names.dropFirst() { try FileManager.default.removeItem(at: f.a.appendingPathComponent(name)) } }
        let model = await showing(f)
        #expect(model.diagnosticMessage == pictureError(model))
        let other = await f.session(showing: f.a)
        if place == .hiddenTab { model.hideTab() }
        await other.requestBatchTrash(other.items("img001.png"))
        await other.confirmBatchTrash()
        #expect(await waitUntil { !model.entryNames.contains("img001.png") })
        if place == .hiddenTab { model.showTab() }
        await model.decodeTask?.value
        #expect(model.diagnosticMessage == nil && (model.currentSurface == nil) == (place == .lastItem))
    }

    @Test("The missing-folder state does not take the message of a file action away, only the error of the picture", arguments: [true, false])
    func missingFolder(hasFileMessage: Bool) async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try Data("no picture".utf8).write(to: f.nested.appendingPathComponent("inner.png"))
        let model = session(f)
        await model.openFolderAndWait(url: f.nested, persistBookmark: false)
        await model.decodeTask?.value
        #expect(model.diagnosticMessage == pictureError(model))
        if hasFileMessage { await model.toggleColorTagAsync(.red) }
        let other = await f.session(showing: f.a)
        await other.requestBatchTrash(other.items("nested"))
        await other.confirmBatchTrash()
        #expect(await waitUntil { model.missingLocation != nil })
        #expect(model.diagnosticMessage == (hasFileMessage ? tagFailed(model) : nil))
    }

    @Test("Videos follow the same rule", arguments: [true, false])
    func videos(userOpens: Bool) async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try await GalleryFixtureBuilder.writeClip("img002.mp4", in: f.a)
        let model = await showing(f)
        let message = try await fail(.tag, in: model, f)
        let index = try #require(model.session.entries.firstIndex { $0.mediaKind == .video })
        try #require(index == 1)
        if userOpens { model.selectEntry(at: index) } else { model.nextImage(isSlideshowAdvance: true) }
        #expect(await waitUntil { !model.videoController.isChecking })
        #expect(model.session.currentEntry?.mediaKind == .video && model.diagnosticMessage == (userOpens ? nil : message))
        model.endSession()
    }

    // MARK: T139 — VoiceOver

    private final class Ear { var texts: [String] = [] }

    /// What the window says from now on. Everything that was still to be said has been said.
    private func listen(to model: MacViewerModel) async -> Ear {
        await turn()
        let ear = Ear()
        model.gallery.announce = { text, priority in ear.texts.append(priority == .high ? text : "low: " + text) }
        return ear
    }

    private func turn() async { try? await Task.sleep(for: .milliseconds(50)) }

    @Test("Each message that an action causes is said once, also the same one again, and not for a change of the language")
    func spoken() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let model = await showing(f)
        let ear = await listen(to: model)
        let message = try await fail(.tag, in: model, f)
        await turn()
        #expect(ear.texts == [message])
        _ = try await fail(.tag, in: model, f)
        await turn()
        #expect(ear.texts == [message, message])
        model.updateGallerySettings { $0.locale = model.settings.locale == .ko ? .en : .ko }
        await turn()
        #expect(ear.texts.count == 2 && model.diagnosticMessage != message)
    }

    @Test("A message that another one replaces at once is not said, and no path is")
    func spokenText() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let model = await showing(f)
        let ear = await listen(to: model)
        model.diagnosticMessage = "first"
        model.diagnosticMessage = "/Users/somebody/secret folder/b.png failed"
        await turn()
        #expect(ear.texts == [LogRedactor.sanitize("/Users/somebody/secret folder/b.png failed")] && !ear.texts[0].contains("secret"))
    }

    @Test("The error of a picture is said when it appears, and never for a slideshow")
    func spokenPictureErrors() async throws {
        let f = try fixture(damaged: 2, 3)
        defer { f.cleanUp() }
        let model = await showing(f)
        let ear = await listen(to: model)
        await open(1, in: model)
        await turn()
        #expect(ear.texts == [pictureError(model)])
        model.nextImage(isSlideshowAdvance: true)
        await model.decodeTask?.value
        await turn()
        #expect(ear.texts.count == 1 && model.diagnosticMessage == pictureError(model))
        // Waiting behind a message.
        await open(0, in: model)
        await hold(1, in: model)
        let message = try await fail(.tag, in: model, f)
        await answer(model)
        await turn()
        #expect(ear.texts == [pictureError(model), message])
        model.closeMessage()
        await turn()
        #expect(ear.texts == [pictureError(model), message, pictureError(model)])
        // Waiting behind a message, but shown by the slideshow.
        await open(0, in: model)
        _ = try await fail(.tag, in: model, f)
        await turn()
        model.nextImage(isSlideshowAdvance: true)
        await model.decodeTask?.value
        model.closeMessage()
        await turn()
        #expect(ear.texts.count == 4 && model.diagnosticMessage == pictureError(model))
    }

    @Test("A hidden tab says its message when it is shown, once", arguments: [true, false])
    func hiddenTab(isSaidBefore: Bool) async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let model = await showing(f)
        let ear = await listen(to: model)
        if isSaidBefore {
            _ = try await fail(.tag, in: model, f)
            await turn()
            model.hideTab()
        } else {
            model.hideTab()
            model.diagnostic = .key("error.tagFailed")
            await turn()
            #expect(ear.texts.isEmpty)
        }
        model.showTab()
        await model.decodeTask?.value
        await turn()
        #expect(ear.texts == [tagFailed(model)] && model.diagnosticMessage == tagFailed(model))
    }

    @Test("A long list of files is said with its first names and the number of the others", arguments: [AppLocale.ko, .en])
    func longList(locale: AppLocale) async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        f.context.settings.update { $0.locale = locale }
        let model = await showing(f)
        let ear = await listen(to: model)
        model.diagnostic = .failures((1...100).map { BatchFailure(itemName: "file\($0).png", error: FileOrganizationError.permissionDenied) })
        await turn()
        let said = try #require(ear.texts.first)
        #expect(said.contains("file5.png") && !said.contains("file6.png") && said.contains(String(format: model.localized("message.andOthers"), 95)))
        #expect(model.diagnosticMessage?.contains("file100.png") == true && model.diagnosticMessage?.contains(String(format: model.localized("message.andOthers"), 95)) == false)
    }

    @Test("The new page pairing is a brief notice, said together with the pages, and no message")
    func pairing() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let model = await showing(f)
        model.setPageLayoutMode(.twoPage)
        await model.decodeTask?.value
        let ear = await listen(to: model)
        model.shiftPagePairing()
        await turn()
        let notice = try #require(model.gallery.notice?.text)
        #expect(ear.texts.count == 1 && ear.texts[0].contains(notice) && ear.texts[0].contains(model.spreadVoiceOverLabel))
        #expect(model.diagnosticMessage == nil)
    }

    // MARK: T142 — the bar

    private static let size = CGSize(width: 900, height: 600)

    private func bar(_ message: String, locale: AppLocale = .en, floats: Bool, _ appearance: NSAppearance.Name, over backdrop: Color, size: CGSize = CGSize(width: 480, height: 132)) throws -> Rendered {
        try Rendered(MessageBarView(text: message, closeTitle: "Close", floats: floats, onFocus: { _ in }, close: {}).background(backdrop), appearance, size: size)
    }

    @Test("The text can be read in both appearances, in the window and over a white and a black picture",
          arguments: [NSAppearance.Name.aqua, .darkAqua], [true, false])
    func contrast(appearance: NSAppearance.Name, floats: Bool) throws {
        for backdrop in floats ? [Color.white, .black] : [Color(nsColor: .windowBackgroundColor)] {
            // So long that the bar fills the whole picture, and nothing of the backdrop is measured.
            let text = String(repeating: "The file could not be moved to the Trash. ", count: 40)
            let contrast = try bar(text, floats: floats, appearance, over: backdrop).contrast(insetBy: 8)
            #expect(contrast >= 4.5, "\(contrast) to 1")
        }
    }

    @Test("A refused command changes the window, also in fullscreen, where the toolbar stays hidden and the canvas keeps its size", arguments: [true, false])
    func isVisible(isFullscreen: Bool) async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let model = await showing(f)
        model.isFullscreen = isFullscreen
        let hosted = Hosted(MainViewerView(model: model), size: Self.size)
        defer { hosted.window.close() }
        let before = try await hosted.pixels()
        let canvas = model.canvasViewportSize
        _ = try await fail(.tag, in: model, f)
        let during = try await hosted.pixels()
        #expect(before != during)
        if isFullscreen { #expect(model.canvasViewportSize == canvas && !model.isTopHovering) }
        model.closeMessage()
        #expect(try await hosted.pixels() == before)
    }

    @Test("The button has its name in both languages and takes the message away; the error of the picture follows", arguments: [AppLocale.ko, .en], [true, false])
    func closing(locale: AppLocale, isFullscreen: Bool) async throws {
        let f = try fixture(damaged: 2)
        defer { f.cleanUp() }
        f.context.settings.update { $0.locale = locale }
        let model = await showing(f)
        model.isFullscreen = isFullscreen
        let hosted = Hosted(MainViewerView(model: model), size: Self.size)
        defer { hosted.window.close() }
        await hold(1, in: model)
        let message = try await fail(.tag, in: model, f)
        await answer(model)
        try await AccessibilityTree.enabled {
            await hosted.layout()
            let elements = AccessibilityTree.elements(in: hosted.host)
            #expect(elements.contains { $0.label == message || $0.text == message })
            let button = try #require(elements.first { $0.role == .button && $0.label == model.localized("message.close") })
            #expect(button.press())
            await hosted.layout()
        }
        #expect(model.diagnosticMessage == pictureError(model))
    }

    @Test("No arrow of the path is read by VoiceOver")
    func pathArrows() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let model = await showing(f)
        try #require(model.breadcrumbSegments.count > 1)
        let hosted = Hosted(UnifiedToolbarView(model: model), size: CGSize(width: 1_280, height: UnifiedToolbarView.height))
        defer { hosted.window.close() }
        await AccessibilityTree.enabled {
            await hosted.layout()
            let elements = AccessibilityTree.elements(in: hosted.host)
            #expect(elements.contains { $0.label == model.localized("toolbar.sidebar") }, "no tree")
            #expect(elements.filter { $0.role == .image }.isEmpty, "\(elements.filter { $0.role == .image }.map(\.label))")
        }
    }

    @Test("In a narrow window it covers neither the lock indicator nor the Info HUD, and 100 names scroll", arguments: [AppLocale.ko, .en], [1, 100])
    func layout(locale: AppLocale, count: Int) async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        f.context.settings.update { $0.locale = locale }
        let model = await showing(f)
        model.isFullscreen = true
        model.session.isInfoHUDVisible = true
        model.diagnostic = .failures((1...count).map { BatchFailure(itemName: "a rather long name of a file \($0).png", error: FileOrganizationError.permissionDenied) })
        var frames: [String: CGRect] = [:]
        let hosted = Hosted(CanvasOverlayColumn(model: model, showsMessage: true, onFrame: { frames[$0] = $1 }), size: CGSize(width: 420, height: 500))
        defer { hosted.window.close() }
        await hosted.layout()
        let (bar, status) = (try #require(frames["message"]), try #require(frames["status"]))
        #expect(bar.minY >= 12 && bar.minX >= 0 && bar.maxX <= 420 && bar.maxY <= status.minY && status.height > 50, "\(frames)")
        #expect(bar.height <= 120 + 16 && (count == 1 || bar.height >= 120), "\(bar)")
    }

    // MARK: T142 — keys

    /// A real window that takes keys, with the Slideshow item of the menu bar, which gets its key before the view.
    private func withKeys(_ f: SessionFixture, _ body: @MainActor (MacViewerModel, _ press: @MainActor (UInt16, String) async throws -> Void, NSWindow) async throws -> Void) async throws {
        let model = await showing(f)
        let delegate = ImageViewerAppDelegate()
        delegate.coordinator = WindowCoordinator(context: f.context, makeModel: { model }, makeWindow: { OffscreenWindow() }, frameName: nil)
        delegate.coordinator.openWindow()
        let window = try #require(delegate.coordinator.controllers.first?.window)
        defer { window.close() }
        window.makeKeyAndOrderFront(nil)
        func settle() async throws {
            for _ in 0..<10 {
                window.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(40))
            }
        }
        try await settle()
        try await body(model, { code, characters in
            // As AppKit does: the monitor of the app, the menu, then the window.
            if characters == " ", model.allows(.slideshow) { model.toggleSpaceAction(); return }
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                let event = try #require(NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
                if type == .keyUp || delegate.handleKeyDown(event) != nil { window.sendEvent(event) }
            }
            try await settle()
        }, window)
    }

    @Test("The button is reached with Tab and pressed with Space or Return, and no slideshow starts", arguments: [" ", "\r"])
    func keyboard(key: String) async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try await withKeys(f) { model, press, window in
            #expect(!model.isMessageButtonFocused && model.allows(.slideshow))
            _ = try await fail(.tag, in: model, f)
            // AppKit answers Tab with this, but only in the key window, which no window of a test can be.
            for _ in 0..<12 where !model.isMessageButtonFocused {
                window.selectNextKeyView(nil)
                try await Task.sleep(for: .milliseconds(100))
            }
            try #require(model.isMessageButtonFocused, "\(String(describing: window.firstResponder))")
            #expect(!model.allows(.slideshow))
            try await press(key == " " ? 49 : 36, key)
            #expect(model.diagnosticMessage == nil && !model.session.isSlideshowActive)
            #expect(!model.isMessageButtonFocused && model.allows(.slideshow))
            // The keys belong to the picture again.
            try await press(49, " ")
            #expect(model.session.isSlideshowActive)
            model.stopSlideshow()
        }
    }

    @Test("A window that opens with a message does not give the focus to its button")
    func openingWithMessage() async throws {
        let f = try fixture(damaged: 1)
        defer { f.cleanUp() }
        try await withKeys(f) { model, press, _ in
            #expect(model.diagnosticMessage == pictureError(model) && !model.isMessageButtonFocused)
            try await press(49, " ")
            #expect(model.session.isSlideshowActive)
            model.stopSlideshow()
        }
    }

    @Test("While the message is shown, and after it was closed with the pointer, the keys work as before", arguments: [true, false])
    func otherKeys(isClosed: Bool) async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        try await withKeys(f) { model, press, window in
            let message = try await fail(.tag, in: model, f)
            if isClosed { model.closeMessage() }
            #expect(!model.isMessageButtonFocused)
            #expect(ShortcutGate.allows(.nextItem, context: model.shortcutContext) && ShortcutGate.allows(.previousItem, context: model.shortcutContext))
            try await press(49, " ")
            #expect(model.session.isSlideshowActive)
            model.stopSlideshow()
            #expect(model.diagnosticMessage == (isClosed ? nil : message))
            model.toggleBrowserMode()
            model.browserSelectedID = nil
            try await press(125, "\u{F701}")
            #expect(model.browserSelectedID != nil)
            _ = model.selectAllBrowserItems()
            try await press(53, "\u{1B}")
            #expect(model.selectedBrowserItems.isEmpty)
        }
    }

    @Test("Slideshow is disallowed while a text input is focused")
    func slideshowBlockedWhileTextInputFocused() async throws {
        let f = try fixture()
        defer { f.cleanUp() }
        let model = await showing(f)
        try #require(model.session.canNavigateSiblings && !model.isMessageButtonFocused)
        #expect(model.allows(.slideshow))
        model.isTextInputFocused = true
        #expect(!model.allows(.slideshow))
        model.isTextInputFocused = false
        #expect(model.allows(.slideshow))
    }
}
