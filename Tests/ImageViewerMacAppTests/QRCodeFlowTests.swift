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
        model.openFolder(url: f.a, persistBookmark: false, acquireSecurityScope: false)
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
        #expect(model.addressConfirmation != nil)
        model.nextImage()
        #expect(model.recognition == .idle && model.addressConfirmation == nil && opener.opened.isEmpty)
    }

    @Test("A code whose content is not text is never reported as no code, and offers nothing")
    func codeWithoutText() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await showing(f)
        var spoken: [String] = []
        model.gallery.announce = { spoken.append($0) }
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

    @Test("The address goes to the default browser by name, never to the app of the site; no browser and a refusal are failures")
    func defaultBrowser() async throws {
        let (address, browser) = (try #require(URL(string: "https://numbers.apple.com/a?b=c")), URL(fileURLWithPath: "/Applications/Browser.app"))
        var asked: [URL] = [], launched: [[URL]] = []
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
