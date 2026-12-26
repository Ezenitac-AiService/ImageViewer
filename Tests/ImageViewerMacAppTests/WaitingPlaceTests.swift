import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T136 (contract C6, FR-023, Constitution II): a tab that waits for its location says for which one.
@Suite("019 Text of a waiting tab (T136)", .serialized)
@MainActor
struct WaitingPlaceTests {
    private struct Spoken: Equatable { let text: String; let priority: AccessibilityAnnouncer.Priority }

    /// A tab in front whose location does not answer, and what it says.
    @MainActor private final class Waiting {
        let volume = SilentVolume(["*"])
        let fixture: WindowFixture
        var spoken: [Spoken] = []

        init() throws { fixture = try WindowFixture(locations: volume.access) }

        /// With a tab beside it, so that it can be hidden.
        func open(_ url: URL, mode: BrowserViewMode = .browser) throws -> ViewerWindowController {
            fixture.coordinator.newTab()
            let tab = try #require(fixture.coordinator.openTab(ClosedTabRecord(location: .folder(url), currentItemID: nil, viewMode: mode)))
            tab.model.gallery.announce = { [weak self] in self?.spoken.append(Spoken(text: $0, priority: $1)) }
            return tab
        }

        func cleanUp() {
            volume.answer()
            fixture.cleanUp()
        }
    }

    @Test("The text names the location, on screen and for VoiceOver, and nothing lies over it", arguments: [BrowserViewMode.browser, .singleImage])
    func text(mode: BrowserViewMode) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = f.session()
        model.viewMode = mode
        let hosted = Hosted(MainViewerView(model: model), size: CGSize(width: 900, height: 600))
        defer { hosted.window.close() }
        #expect(model.showsEmptyPrompt == (mode == .singleImage))
        // Set by hand: the real wait ends after 2 s, which a busy Mac needs for the layout alone.
        model.madeFor = ClosedTabRecord(location: .folder(f.b), currentItemID: nil, viewMode: mode)
        #expect(!model.showsEmptyPrompt, "also before the text comes (T149)")
        model.isWaitingForPlace = true
        let expected = String(format: model.localized("tab.waiting"), "B")
        #expect(expected.contains("B") && model.waitingText == expected && !model.showsEmptyPrompt)
        await AccessibilityTree.enabled {
            await hosted.layout()
            let labels = AccessibilityTree.elements(in: hosted.host).map(\.label)
            #expect(labels.contains(model.localized("toolbar.sidebar")), "no tree")
            #expect(labels.contains(expected) && !labels.contains(model.localized("empty.prompt")))
        }
    }

    @Test("A wait of 1 s is announced once, with low priority, and the result with high priority")
    func announcement() async throws {
        let waiting = try Waiting()
        defer { waiting.cleanUp() }
        let tab = try waiting.open(waiting.fixture.files.b)
        let start = ContinuousClock.now
        #expect(await waitUntil { !waiting.spoken.isEmpty })
        #expect(start.duration(to: .now) >= .seconds(1))
        #expect(waiting.spoken == [Spoken(text: try #require(tab.model.waitingText), priority: .low)])
        #expect(await waitUntil { tab.model.missingLocation != nil })
        #expect(waiting.spoken.map(\.priority) == [.low, .high] && waiting.spoken.last?.text == String(format: tab.model.localized("missing.noAnswer"), "B"))
        // Checked again while the state is shown: the state stays, without the text.
        tab.model.hideTab()
        tab.model.showTab()
        try await Task.sleep(for: .milliseconds(1_200))
        #expect(!tab.model.isWaitingForPlace && waiting.spoken.count == 2)
    }

    @Test("A short wait and one of a hidden tab are not announced", arguments: [true, false])
    func silence(isHidden: Bool) async throws {
        let waiting = try Waiting()
        defer { waiting.cleanUp() }
        let tab = try waiting.open(waiting.fixture.files.b)
        #expect(await waitUntil { tab.model.isWaitingForPlace })
        if isHidden { tab.model.hideTab() } else { waiting.volume.answer() }
        try await Task.sleep(for: .milliseconds(1_200))
        #expect(waiting.spoken.filter { $0.priority == .low }.isEmpty)
        if !isHidden { #expect(tab.model.madeFor == nil && tab.model.waitingText == nil) }
    }

    @Test("A name from the disk cannot break the text")
    func hostileName() throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = f.session()
        model.madeFor = ClosedTabRecord(location: .folder(f.root.appendingPathComponent("a\nb\u{202E}\u{85}c")), currentItemID: nil, viewMode: .browser)
        model.isWaitingForPlace = true
        #expect(model.waitingText == String(format: model.localized("tab.waiting"), "abc"))
    }

    @Test("It fits a narrow window and can be read in both appearances", arguments: ["ko", "en"], [NSAppearance.Name.aqua, .darkAqua])
    func layout(language: String, appearance: NSAppearance.Name) throws {
        let format = try #require(Bundle.module(forLocalization: language)).localizedString(forKey: "tab.waiting", value: "?", table: nil)
        let text = String(format: format, String(repeating: "아주 긴 폴더 이름 ", count: 12))
        let rendered = try Rendered(WaitingPlaceView(text: text, showsIndicator: false), appearance, size: CGSize(width: 320, height: 400))
        #expect(rendered.contrast >= 4.5, "\(rendered.contrast) to 1")
        let columns = try #require(rendered.inkedColumns)
        #expect(columns.lowerBound >= 16 && columns.upperBound <= 304, "\(columns)")
    }
}
