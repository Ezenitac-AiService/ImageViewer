import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T075 (contracts C8 and C9, FR-014–FR-018, FR-023, SC-008).
@Suite("019 Reading QR codes in a window (T075)", .serialized)
@MainActor
struct QRCodeFlowTests {
    private final class Opener: WebAddressOpening {
        var opened: [URL] = []
        var succeeds = true
        var delay = Duration.zero
        func open(_ url: URL) async -> Bool {
            opened.append(url)
            let succeeds = succeeds
            try? await Task.sleep(for: delay)
            return succeeds
        }
    }

    private let desk = RecognitionFlowTransport.Desk()
    private let clipboard = RevealRecorder()
    private let opener = Opener()

    /// A window that shows an image in which these codes were found, side by side.
    private func showing(_ f: SessionFixture, _ contents: String...) async -> MacViewerModel {
        let model = MacViewerModel(context: f.context, isolatedDecoderClient: desk.client(), trashOperator: f.trash, clipboardPresenter: clipboard)
        model.addressOpener = opener
        await model.openFolderAndWait(url: f.a, persistBookmark: false, acquireSecurityScope: false)
        #expect(await waitUntil { model.currentSurface != nil })
        await read(model, contents)
        return model
    }

    private func read(_ model: MacViewerModel, _ contents: [String]) async {
        let before = desk.questions.count
        model.readQRCodes()
        #expect(await waitUntil { desk.questions.count == before + 1 })
        #expect(desk.questions.last?.wantsCodes == true)
        desk.questions.last?.answerCodes(.success(Self.codes(contents)))
        #expect(await waitUntil { model.recognitionTask == nil })
    }

    private static func codes(_ contents: [String]) -> [RecognizedCode] {
        contents.enumerated().map { RecognizedCode(content: $0.element, box: NormalizedQuad(x: 0.05 + 0.3 * Double($0.offset), y: 0.4, width: 0.2, height: 0.2)) }
    }

    // MARK: Showing, choosing, copying

    @Test("Each of several codes can be chosen and copied completely; nothing happens by itself")
    func choosing() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let long = String(repeating: "x", count: 5_000)
        let model = await showing(f, "https://example.com/a", "line\nbreak\u{202E}", long)
        #expect(model.recognizedCodes.count == 3 && model.chosenCode?.content == "https://example.com/a")
        #expect(clipboard.copiedTexts.isEmpty && opener.opened.isEmpty && model.addressConfirmation == nil)
        model.chooseCode(1)
        await model.copyRecognized()
        model.chooseCode(2)
        await model.copyRecognized()
        #expect(clipboard.copiedTexts == ["line\nbreak\u{202E}", long])
        model.chooseCode(9)
        #expect(model.chosenCode?.content == long)
        #expect(model.endRecognition() && model.recognizedCodes.isEmpty && model.chosenCode == nil)
    }

    @Test("Without a code a notice says so; another image, and Esc, put codes away")
    func endings() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f)
        #expect(model.recognition == .idle && model.gallery.notice?.text == model.localized("qr.noCode"))
        await read(model, ["https://example.com"])
        model.askToOpenChosenCode()
        model.nextImage()
        #expect(model.session.currentIndex == 0 && model.addressConfirmation != nil)
        model.cancelOpeningAddress()
        model.nextImage()
        #expect(model.session.currentIndex == 1 && model.recognition == .idle && opener.opened.isEmpty)
    }

    @Test("A code whose content is not text is never reported as no code, and offers nothing")
    func codeWithoutText() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f)
        // On a busy Mac the progress would be announced meanwhile, which is right but not looked at here.
        model.recognitionDelays = .init(progress: .seconds(60), preparing: .seconds(90))
        var spoken: [String] = []
        model.gallery.announce = { text, _ in spoken.append(text) }
        model.readQRCodes()
        #expect(await waitUntil { desk.questions.count == 2 })
        desk.questions[1].answerUnreadable([], 1)
        #expect(await waitUntil { model.recognitionTask == nil })
        #expect(model.recognition == .idle && model.chosenCode == nil && !model.canOpenChosenCode)
        #expect(model.gallery.notice?.text == model.localized("qr.notText") && spoken == [model.localized("qr.notText")])
        await model.copyRecognized()
        #expect(clipboard.copiedTexts.isEmpty)

        model.readQRCodes()
        #expect(await waitUntil { desk.questions.count == 3 })
        desk.questions[2].answerUnreadable(Self.codes(["one"]), 2)
        #expect(await waitUntil { model.recognitionTask == nil })
        #expect(model.recognizedCodes.map(\.content) == ["one"] && model.gallery.notice?.text == model.localized("qr.notText"))
        // In one announcement: a second one would cut the first one off.
        #expect(spoken.count == 2 && spoken.last?.contains(String(format: model.localized("qr.found"), 1)) == true && spoken.last?.contains(model.localized("qr.notText")) == true)

        // More than the helper may ever report.
        model.readQRCodes()
        #expect(await waitUntil { desk.questions.count == 4 })
        desk.questions[3].answerUnreadable([], 101)
        #expect(await waitUntil { model.recognitionTask == nil })
        #expect(model.recognition == .idle && model.gallery.notice?.text == model.localized("qr.failed"))
    }

    @Test("A location without a picture puts the codes, the open question, and a running reading away", arguments: PlaceWithoutPicture.allCases)
    func leaving(place: PlaceWithoutPicture) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f, "https://example.com")
        model.askToOpenChosenCode()
        #expect(model.addressConfirmation != nil)
        try await f.openWithoutPicture(place, in: model)
        #expect(model.recognition == .idle && model.addressConfirmation == nil && model.chosenCode == nil && model.currentSurface == nil)
        model.openConfirmedAddress()
        await model.copyRecognized()
        #expect(opener.opened.isEmpty && clipboard.copiedTexts.isEmpty)

        let other = await showing(f)
        other.readQRCodes()
        #expect(await waitUntil { desk.questions.count == 3 })
        try await f.openWithoutPicture(place, in: other)
        desk.questions[2].answerCodes(.success(Self.codes(["late"])))
        try await Task.sleep(for: .milliseconds(40))
        #expect(other.recognition == .idle && other.chosenCode == nil)
    }

    // MARK: Opening

    @Test("An address is opened only after the confirmation, and exactly once")
    func opening() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f, "https://example.com/a?b=c")
        // Without the question there is nothing to confirm.
        model.activateAddressChoice()
        #expect(opener.opened.isEmpty)
        model.askToOpenChosenCode()
        let question = try #require(model.addressConfirmation)
        #expect(question.host == "example.com" && question.url.absoluteString == "https://example.com/a?b=c" && !question.isOpenFocused)
        #expect(opener.opened.isEmpty && model.shortcutContext.hasBlockingFocus && !model.canRecognize)
        // Return, with Cancel as the default.
        model.activateAddressChoice()
        #expect(opener.opened.isEmpty && model.addressConfirmation == nil && model.recognizedCodes.count == 1)
        model.askToOpenChosenCode()
        model.cancelOpeningAddress()
        #expect(opener.opened.isEmpty && model.addressConfirmation == nil)
        model.askToOpenChosenCode()
        model.toggleAddressChoice()
        model.activateAddressChoice()
        model.activateAddressChoice()
        #expect(await waitUntil { !opener.opened.isEmpty })
        try await Task.sleep(for: .milliseconds(30))
        #expect(opener.opened.map(\.absoluteString) == ["https://example.com/a?b=c"] && model.addressConfirmation == nil)
        #expect(model.gallery.notice == nil)
        // The browser reports the failure late.
        opener.succeeds = false
        opener.delay = .milliseconds(100)
        model.askToOpenChosenCode()
        model.openConfirmedAddress()
        #expect(await waitUntil { opener.opened.count == 2 })
        #expect(model.gallery.notice == nil)
        #expect(await waitUntil { model.gallery.notice?.text == model.localized("qr.openFailed") })
    }

    @Test("Toggling the address choice announces the newly selected button to VoiceOver with high priority")
    func toggleAddressChoiceAnnounces() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f, "https://example.com")
        var announcements: [(String, AccessibilityAnnouncer.Priority)] = []
        model.gallery.announce = { text, priority in announcements.append((text, priority)) }

        model.toggleAddressChoice()
        #expect(announcements.isEmpty)

        model.askToOpenChosenCode()
        try #require(model.addressConfirmation != nil)
        model.toggleAddressChoice()
        model.toggleAddressChoice()
        try #require(announcements.count == 2)
        #expect(announcements[0].0 == model.localized("qr.confirm.open") && announcements[0].1 == .high)
        #expect(announcements[1].0 == model.localized("qr.confirm.cancel") && announcements[1].1 == .high)
    }

    @Test("The address goes to the default browser by name, never to the app of the site; no browser and a refusal are failures")
    func defaultBrowser() async throws {
        let (address, browser) = (try #require(URL(string: "https://numbers.apple.com/a?b=c")), URL(fileURLWithPath: "/Applications/Browser.app"))
        var asked: [URL] = []
        var launched: [[URL]] = []
        var system = SystemWebAddressOpener(application: { asked.append($0); return browser }, launch: { launched.append([$0, $1]) })
        #expect(await system.open(address))
        #expect(launched == [[address, browser]])
        // Nothing about the site is asked: an app can have its own answer for it.
        #expect(asked.count == 1 && asked[0].scheme == "https" && asked[0].host() != address.host())
        system.launch = { _, _ in
            try await Task.sleep(for: .milliseconds(20))
            throw CocoaError(.executableNotLoadable)
        }
        #expect(await !system.open(address))
        system.application = { _ in nil }
        system.launch = { launched.append([$0, $1]) }
        #expect(await !system.open(address))
        #expect(launched.count == 1)
    }

    @Test("The default browser opener rejects non-http(s) schemes without looking up or launching any browser", arguments: [
        "file:///etc/passwd", "javascript:alert(1)", "mailto:a@example.com",
    ])
    func defaultBrowserRejectsDisallowedSchemes(rawURL: String) async throws {
        let address = try #require(URL(string: rawURL))
        let browser = URL(fileURLWithPath: "/Applications/Browser.app")
        var asked: [URL] = []
        var launched: [[URL]] = []
        let system = SystemWebAddressOpener(application: { asked.append($0); return browser }, launch: { launched.append([$0, $1]) })
        #expect(await !system.open(address))
        #expect(asked.isEmpty && launched.isEmpty)
    }

    @Test("Hostile contents never offer to open anything, also when asked for it", arguments: [
        "javascript:alert(1)", "file:///etc/passwd", "https://user:pw@example.com", "https:///path", "x-apple.systempreferences:", "https://example.com\nhttps://evil.com", "plain",
    ])
    func hostile(content: String) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f, content)
        #expect(!model.canOpenChosenCode)
        model.askToOpenChosenCode()
        #expect(model.addressConfirmation == nil)
        model.toggleAddressChoice()
        model.activateAddressChoice()
        model.openConfirmedAddress()
        #expect(opener.opened.isEmpty)
        // It is in no message (FR-020).
        #expect(model.gallery.notice?.text.contains(content) != true && model.diagnosticMessage?.contains(content) != true)
    }

    @Test("The menu of the image offers it, and Command-C copies the chosen code")
    func menuAndKeys() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f, "one", "two")
        #expect(model.canvasContextMenu()?.items.contains { $0.title == model.localized("menu.readQRCode") } == true)
        model.chooseCode(1)
        await model.copyRecognized()
        #expect(clipboard.copiedTexts == ["two"])
    }

    // MARK: An open prompt (T137, contract C2)

    enum Prompt: CaseIterable, Sendable {
        case question, rename, newFolder, trash, batchTrash, password

        /// The keys of a control that only this prompt has, and of the label of its field.
        var control: String {
            switch self {
            case .question: "qr.confirm.open"
            case .rename: "rename.confirm"
            case .newFolder: "group.prompt.create"
            case .trash: "trash.confirm.move"
            case .batchTrash: "batch.trash.confirm"
            case .password: "archive.password.unlock"
            }
        }

        var field: String? {
            switch self {
            case .rename: "rename.placeholder"
            case .newFolder: "group.prompt.placeholder"
            case .password: "archive.password.placeholder"
            case .question, .trash, .batchTrash: nil
            }
        }

        @MainActor func open(in model: MacViewerModel) async {
            switch self {
            case .question: model.askToOpenChosenCode()
            case .rename: model.requestRename(model.session.currentEntry)
            case .newFolder: model.requestNewFolderFromSelection(model.items("img001.png", "img002.png"))
            case .trash: await model.perform(.trash)
            case .batchTrash: await model.requestBatchTrash(model.items("img001.png", "img002.png"))
            case .password: model.pendingEncryptedArchiveURL = URL(fileURLWithPath: "/tmp/locked.cbz")
            }
            #expect(model.hasOpenPrompt, "\(self)")
        }

        @MainActor func cancel(in model: MacViewerModel) {
            switch self {
            case .question: model.cancelOpeningAddress()
            case .rename: model.cancelRename()
            case .newFolder: model.cancelNewFolderPrompt()
            case .trash: model.cancelTrashConfirmation()
            case .batchTrash: model.cancelBatchTrash()
            case .password: model.cancelArchivePasswordPrompt()
            }
            #expect(!model.hasOpenPrompt, "\(self)")
        }
    }

    @Test("While a prompt is open every menu item that changes the tab waits, and so do Space and the browser", arguments: Prompt.allCases)
    func commandsWait(prompt: Prompt) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f, "https://example.com", "two")
        func allowed() -> [ViewerMenuItem] { ViewerMenuItem.allCases.filter(model.allows) }
        let all = ViewerMenuItem.allCases.filter { $0 != .clearTagFilter }
        #expect(allowed() == all && model.viewMode == .singleImage)
        await prompt.open(in: model)
        #expect(allowed().isEmpty)
        model.toggleSpaceAction()
        model.toggleBrowserMode()
        #expect(!model.session.isSlideshowActive && model.viewMode == .singleImage && model.hasOpenPrompt)
        prompt.cancel(in: model)
        #expect(allowed() == all)
        model.toggleUntaggedFilter()
        #expect(model.allows(.clearTagFilter))
        await prompt.open(in: model)
        #expect(!model.allows(.clearTagFilter))
        prompt.cancel(in: model)
        model.clearTagFilter()
        model.toggleBrowserMode()
        #expect(model.viewMode == .browser)
        model.toggleSpaceAction()
        #expect(model.session.isSlideshowActive)
        model.stopSlideshow()
    }

    @Test("A running slideshow stops when a prompt opens, and nothing shows another picture behind it (T170)", arguments: Prompt.allCases)
    func picturesWait(prompt: Prompt) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f, "https://example.com", "two")
        model.toggleSlideshow()
        try #require(model.session.isSlideshowActive)
        await prompt.open(in: model)
        // The password is asked for by a picture; see `passwordDuringSlideshow`.
        if prompt == .password { model.stopSlideshow() }
        #expect(!model.session.isSlideshowActive)
        model.nextImage(isSlideshowAdvance: true)
        model.previousImage()
        model.selectEntry(at: 3)
        model.openEntryFromBrowser(at: 3)
        model.toggleSlideshow()
        #expect(model.session.currentIndex == 0 && !model.session.isSlideshowActive && model.hasOpenPrompt)
        prompt.cancel(in: model)
        model.selectEntry(at: 3)
        #expect(model.session.currentIndex == 3)
    }

    // No code is read from two pages, so nothing asks about its address.
    @Test("Two pages do not turn behind a prompt either (T170, `020`)", arguments: Prompt.allCases.filter { $0 != .question })
    func pagesWait(prompt: Prompt) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f, "https://example.com", "two")
        model.spreadViewportSize = CGSize(width: 1600, height: 1000)
        model.setReadingDirection(.leftToRight)
        model.setSpreadPairingOffset(.oddEven)
        model.setPageLayoutMode(.twoPage)
        try #require(model.activeSpread == .pair(leftIndex: 0, rightIndex: 1, anchorIndex: 0))
        await prompt.open(in: model)
        await model.navigateHorizontal(.right)
        await model.navigateVertical(.down)
        await model.runEdgeClick(.next)
        #expect(model.session.currentIndex == 0 && model.hasOpenPrompt)
        prompt.cancel(in: model)
        await model.navigateHorizontal(.right)
        #expect(model.session.currentIndex == 2)
    }

    @Test("A slideshow stops when a picture of an archive asks for the password again (T170)")
    func passwordDuringSlideshow() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let locked = try GalleryFixtureBuilder.writeArchive("locked.cbz", in: f.b, data: GalleryFixtureBuilder.imageZip(encrypted: true))
        let model = await showing(f, "two")
        await model.loadArchive(url: locked, acquireSecurityScope: false, authorizedRoot: nil)
        try #require(model.isArchivePasswordPresented)
        model.submitArchivePassword("wrong")
        model.toggleSlideshow()
        try #require(model.session.isSlideshowActive && !model.isArchivePasswordPresented)
        await model.decodeTask?.value
        #expect(model.isArchivePasswordPresented && !model.session.isSlideshowActive)
    }

    @Test("A location that cannot be opened closes every prompt; a prompt that opens during the reading ends the reading and stays (T170)",
          arguments: Prompt.allCases.filter { $0 != .password }, [true, false])
    func failedOpening(prompt: Prompt, isOpenBefore: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let damaged = f.b.appendingPathComponent("damaged.zip")
        try Data("not an archive".utf8).write(to: damaged)
        let model = await showing(f, "https://example.com")
        if isOpenBefore { await prompt.open(in: model) }
        #expect(model.handleDroppedURLs([damaged]))
        let deadline = ContinuousClock.now + .seconds(2)
        while !model.isOpeningArchive && ContinuousClock.now < deadline {
            await Task.yield()
        }
        #expect(!model.hasOpenPrompt && model.isOpeningArchive)
        if isOpenBefore {
            #expect(await waitUntil { !model.isOpeningArchive })
        } else {
            await prompt.open(in: model)
            #expect(!model.isOpeningArchive)
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(!model.isArchiveSession)
        #expect(model.diagnosticMessage == (isOpenBefore ? model.localized("error.archiveCorrupt") : String(format: model.localized("archive.opening.givenUp"), "damaged.zip")))
        #expect(model.hasOpenPrompt == !isOpenBefore && opener.opened.isEmpty && f.trash.trashedNames.isEmpty)
    }

    @Test("A prompt is still there when its tab returns; only the question for an address ends with the recognition (T170)", arguments: Prompt.allCases)
    func hiddenTab(prompt: Prompt) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f, "https://example.com")
        model.toggleSlideshow()
        await prompt.open(in: model)
        if prompt == .password { model.stopSlideshow() }
        model.hideTab()
        #expect(model.hasOpenPrompt == (prompt != .question))
        model.showTab()
        #expect(model.hasOpenPrompt == (prompt != .question) && !model.session.isSlideshowActive)
        #expect(opener.opened.isEmpty && f.trash.trashedNames.isEmpty)
    }

    @Test("The question for an address closes and opens nothing when its picture is trashed or renamed in another tab (T170)", arguments: [true, false])
    func pictureGoneElsewhere(isTrash: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f, "https://example.com")
        model.askToOpenChosenCode()
        try #require(model.addressConfirmation != nil)
        let other = await f.session(showing: f.a)
        if isTrash {
            other.requestMoveToTrash()
            await other.confirmMoveToTrashAsync()
        } else {
            other.requestRename()
            other.renameBaseNameInput = "new"
            await other.confirmRenameAsync()
        }
        #expect(await waitUntil { model.addressConfirmation == nil })
        model.openConfirmedAddress()
        #expect(model.recognition == .idle && opener.opened.isEmpty && model.session.currentEntry?.id == (isTrash ? "img002.png" : "new.png"))
    }

    @Test("A video does not start behind a prompt when its tab returns (T170)", arguments: [true, false])
    func videoBehindPrompt(hasPrompt: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let clip = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: f.b, frames: 240)
        let model = f.session()
        model.settings.videoAutoplayEnabled = true
        model.openSingleVideo(url: clip)
        _ = await model.waitForVideoPlayer()
        try #require(model.videoController.isPlaying)
        if hasPrompt { model.requestRename() }
        model.hideTab()
        model.showTab()
        _ = await model.waitForVideoPlayer()
        #expect(model.hasOpenPrompt == hasPrompt && model.videoController.player != nil && model.videoController.isPlaying == !hasPrompt)
    }

    @Test("A video that was playing stays paused behind a prompt when its tab returns (T170)", arguments: [true, false])
    func playingVideoBehindPrompt(hasPrompt: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        try await GalleryFixtureBuilder.writeClip("a.mp4", in: f.a, frames: 240)
        let model = await f.session(showing: f.a)
        model.settings.videoAutoplayEnabled = true
        model.viewMode = .singleImage
        model.selectEntry(at: 0)
        _ = await model.waitForVideoPlayer()
        try #require(model.session.currentEntry?.mediaKind == .video && model.videoController.isPlaying)
        let player = try #require(model.videoController.player)
        #expect(await waitUntil { player.currentItem?.status == .readyToPlay && player.rate > 0 })  // only then it has a position
        model.viewMode = .browser
        if hasPrompt { model.requestNewFolderFromSelection(model.items("img001.png", "img002.png")) }
        #expect(model.videoController.isPlaying)
        model.hideTab()
        model.showTab()
        _ = await model.waitForVideoPlayer()
        #expect(model.hasOpenPrompt == hasPrompt && model.videoController.player != nil && model.videoController.isPlaying == !hasPrompt)
    }

    @Test("The controls behind a prompt are disabled, not only covered (T170)", arguments: Prompt.allCases)
    func controlsAreDisabled(prompt: Prompt) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f, "https://example.com", "two")
        model.toggleFilterBar()
        let hosted = Hosted(MainViewerView(model: model), size: CGSize(width: 1_100, height: 700))
        defer { hosted.window.close() }
        func filterField() async throws -> NSTextField {
            await hosted.layout()
            func fields(in view: NSView) -> [NSTextField] { [view as? NSTextField].compactMap { $0 } + view.subviews.flatMap(fields) }
            return try #require(fields(in: hosted.host).first { $0.placeholderString == model.localized("filter.placeholder") })
        }
        try #require(await filterField().isEnabled)
        await prompt.open(in: model)
        #expect(try await !filterField().isEnabled)
        prompt.cancel(in: model)
        #expect(try await filterField().isEnabled)
    }

    @Test("VoiceOver reaches only the prompt while it is open, and everything again afterwards", arguments: Prompt.allCases, [AppLocale.ko, .en])
    func onlyThePromptIsReachable(prompt: Prompt, locale: AppLocale) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        f.context.settings.update { $0.locale = locale }
        let model = await showing(f, "https://example.com", "two")
        let hosted = Hosted(MainViewerView(model: model), size: CGSize(width: 1_100, height: 700))
        defer { hosted.window.close() }
        hosted.window.orderFrontRegardless()
        let behind = ["toolbar.sidebar", "toolbar.browserToggle", "toolbar.strip"].map(model.localized) + [String(format: model.localized("qr.codeName"), 2)]
        try await AccessibilityTree.enabled {
            @MainActor func labels() async -> [String] {
                await hosted.layout()
                return AccessibilityTree.elements(in: hosted.host).map(\.label)
            }
            let before = await labels()
            try #require(behind.allSatisfy(before.contains), "no tree: \(before)")
            await prompt.open(in: model)
            let during = await labels()
            #expect(during.contains(model.localized(prompt.control)))
            #expect(!behind.contains(where: during.contains), "\(during)")
            if let field = prompt.field {
                let fields = AccessibilityTree.elements(in: hosted.host).filter { $0.role == .textField }
                #expect(fields.map(\.label) == [model.localized(field)])
            }
            prompt.cancel(in: model)
            let after = await labels()
            #expect(behind.allSatisfy(after.contains), "\(after)")
        }
    }

    @Test("The arrow keys belong to the pictures again after a prompt, also after one with a field", arguments: Prompt.allCases)
    func arrowKeysAfterwards(prompt: Prompt) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f, "https://example.com")
        let delegate = ImageViewerAppDelegate()
        delegate.coordinator = WindowCoordinator(context: f.context, makeModel: { model }, makeWindow: { OffscreenWindow() }, frameName: nil)
        delegate.coordinator.openWindow()
        let window = try #require(delegate.coordinator.controllers.first?.window)
        defer { window.close() }
        func settle() async throws {
            for _ in 0..<15 {
                window.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(40))
            }
        }
        try await settle()
        await prompt.open(in: model)
        try await settle()
        if prompt.field != nil { try #require(window.firstResponder is NSText, "the field has the focus") }
        prompt.cancel(in: model)
        try await settle()
        #expect(!(window.firstResponder is NSText))
        #expect(ShortcutGate.allows(.nextItem, context: model.shortcutContext) && ShortcutGate.allows(.previousItem, context: model.shortcutContext))
        model.toggleBrowserMode()
        model.browserSelectedID = nil
        let down = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.numericPad, .function], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125))
        #expect(delegate.handleKeyDown(down) == nil)
        #expect(model.browserSelectedID != nil)
    }

    @Test("A text field in a window of a test starts no view of another process (T149)")
    func noPasswordAutoFill() { #expect(PasswordAutoFill.isOff, "macOS has renamed it; see `PasswordAutoFill`") }

    @Test("Esc cancels every prompt, also when the window has taken the focus, and nothing behind it", arguments: Prompt.allCases, [true, false])
    func escape(prompt: Prompt, hasFocus: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f, "https://example.com")
        let hosted = Hosted(MainViewerView(model: model), size: CGSize(width: 1_100, height: 700))
        defer { hosted.window.close() }
        hosted.window.makeKeyAndOrderFront(nil)
        await hosted.layout()
        await prompt.open(in: model)
        await hosted.layout()
        try await Task.sleep(for: .milliseconds(600))  // `promptFocus` asks for the focus until then
        if !hasFocus { hosted.window.makeFirstResponder(nil) }
        await hosted.layout()
        let escape = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: hosted.window.windowNumber,
            context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53))
        // As AppKit does with the key window. No window of a test is one, and with a second one on screen the application gives the key to
        // that one (measured in the review T149).
        if !hosted.window.performKeyEquivalent(with: escape) { hosted.window.sendEvent(escape) }
        #expect(await waitUntil { !model.hasOpenPrompt })
        #expect(model.chosenCode != nil && opener.opened.isEmpty && f.trash.trashedNames.isEmpty)
    }

    @Test("A folder dropped while a prompt is open opens, and the prompt closes without doing anything")
    func dropDuringPrompt() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f, "https://example.com")
        await Prompt.rename.open(in: model)
        model.renameBaseNameInput = "other"
        #expect(model.handleDroppedURLs([f.b]))
        #expect(await waitUntil {
            !model.hasOpenPrompt && model.session.entries.first?.url.deletingLastPathComponent().lastPathComponent == "B"
        })
        await model.scanCoordinator.waitUntilIdle()
        #expect(!model.hasOpenPrompt && model.session.entries.first?.url.deletingLastPathComponent().lastPathComponent == "B")
        #expect(FileManager.default.fileExists(atPath: f.a.appendingPathComponent("img001.png").path))
    }

    // MARK: On the screen

    private func window(_ content: NSView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -6_000, y: -6_000, width: content.frame.width, height: content.frame.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = content
        return window
    }

    @Test("A click chooses the code under it, the place beside belongs to the image, and VoiceOver can do the same")
    func marks() throws {
        let view = CodeOverlayView(frame: CGRect(x: 0, y: 0, width: 1_000, height: 500))
        view.show(codes: Self.codes(["one", "two\n"]), chosen: 0, names: ["Code 1", "Code 2"], imageSize: CGSize(width: 1_000, height: 500), transform: ViewTransform())
        let window = window(view)
        defer { window.close() }
        var chosen: [Int] = []
        view.onChoose = { chosen.append($0) }
        // The second one lies at 350…550 and 200…300.
        let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 450, y: 250), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        view.mouseDown(with: click)
        #expect(view.hitTest(CGPoint(x: 450, y: 250)) === view && view.hitTest(CGPoint(x: 700, y: 250)) == nil)
        let children = try #require(view.accessibilityChildren() as? [NSAccessibilityElement])
        #expect(children.map { $0.accessibilityLabel() } == ["Code 1", "Code 2"] && children.map { $0.accessibilityValue() as? String } == ["one", "two↵"])
        #expect(children.allSatisfy { $0.accessibilityRole() == .button && $0.isAccessibilityEnabled() } && children[0].accessibilityPerformPress())
        #expect(chosen == [1, 0])
    }

    @Test("Marks are drawn while they grow, shrink, and become empty at once")
    func changingMarks() throws {
        let view = CodeOverlayView(frame: CGRect(x: 0, y: 0, width: 1_000, height: 500))
        let window = window(view)
        defer { window.close() }
        for count in [1, 40, 2, 0, 100, 0, 3] {
            let codes = Array(repeating: Self.codes(["a"])[0], count: count)
            view.show(codes: codes, chosen: 99, names: codes.map(\.content), imageSize: CGSize(width: 1_000, height: 500), transform: ViewTransform())
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            #expect(view.accessibilityChildren()?.count == count)
        }
    }

    @Test("The question and the card of a code stay within a small window in both languages, also with a long address", arguments: ["ko", "en"])
    func layout(language: String) throws {
        let strings = try #require(Bundle.module(forLocalization: language))
        func text(_ key: String) -> String {
            let value = strings.localizedString(forKey: key, value: "?", table: nil)
            #expect(value != "?", "\(key)")
            return value
        }
        for address in ["https://example.com", "https://example.com/" + String(repeating: "a", count: 4_000)] {
            let question = AddressQuestion(host: String(repeating: "sub.", count: address.count > 100 ? 60 : 1) + "example.com", address: address, isOpenFocused: false, text: text, cancel: {}, open: {})
            let card = CodeCard(content: address, position: "3 / 12", canOpen: true, canStep: true, text: text, step: { _ in }, copy: {}, open: {}, close: {})
            for view in [NSHostingView(rootView: AnyView(question)), NSHostingView(rootView: AnyView(card))] {
                view.frame = CGRect(x: 0, y: 0, width: 480, height: 360)
                view.layoutSubtreeIfNeeded()
                #expect(view.fittingSize.width <= 480 && view.fittingSize.height <= 360, "\(language): \(view.fittingSize)")
            }
        }
    }
}
