import AppKit
import Combine
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// The language setting (`AppSettings.locale`) decides every text of the app, not only error messages.
@Suite("Language setting", .serialized)
@MainActor
struct LanguageSettingTests {
    private static let resources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/ImageViewerMacApp/Resources")

    private func table(_ language: String) throws -> [String: String] {
        let url = Self.resources.appendingPathComponent("\(language).lproj/Localizable.strings")
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }

    private func withModel(_ body: (MacViewerModel, GalleryFixtureBuilder.SiblingTree) async throws -> Void) async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        try await body(GalleryTestModel.make(settingsDir: tree.root), tree)
    }

    @Test("ko and en give every text in that language", arguments: [AppLocale.ko, .en])
    func fixedLanguage(locale: AppLocale) async throws {
        let expected = try table(locale.rawValue)
        try await withModel { model, _ in
            model.updateGallerySettings { $0.locale = locale }
            let wrong = expected.filter { model.localized($0.key) != $0.value }.keys.sorted()
            #expect(wrong.isEmpty, "\(wrong.prefix(5)) and \(max(wrong.count - 5, 0)) more")
        }
    }

    @Test("System Default keeps the language macOS chose for the app")
    func systemLanguage() async throws {
        let ko = try table("ko")
        let en = try table("en")
        try await withModel { model, _ in
            let before = model.localized("menu.open")
            #expect([ko["menu.open"], en["menu.open"]].contains(before))
            for locale in [AppLocale.ko, .en, .system] { model.updateGallerySettings { $0.locale = locale } }
            #expect(model.localized("menu.open") == before)
        }
    }

    /// Two windows of one app, each with its own session. The change comes from the Settings window or
    /// from one of the windows; both must end up pixel-identical to a window opened in the new language.
    @Test("A change reaches two open windows and Settings at once, without a restart", arguments: [true, false])
    func liveChange(fromSettings: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let hub = f.context.settings
        hub.update { $0.locale = .ko }
        let size = CGSize(width: 900, height: 480)
        let (a, b) = (f.session(), f.session())
        let one = Hosted(MainViewerView(model: a), size: size)
        let two = Hosted(MainViewerView(model: b), size: size)
        let settings = Hosted(SettingsView(hub: hub), size: CGSize(width: 480, height: 600))
        let korean = (try await one.pixels(), try await settings.pixels())
        #expect(try await two.pixels() == korean.0)

        if fromSettings { hub.update { $0.locale = .en } } else { a.updateGallerySettings { $0.locale = .en } }
        let english = try await Hosted(MainViewerView(model: f.session()), size: size).pixels()
        #expect(english != korean.0)
        #expect(try await one.pixels() == english)
        #expect(try await two.pixels() == english)
        #expect(try await settings.pixels() != korean.1)
    }

    @Test("Messages and prompts already open in every window change language, whoever changes it", arguments: [true, false])
    func shownInEveryWindow(fromSettings: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let hub = f.context.settings
        let en = try table("en")
        let ko = try table("ko")
        hub.update { $0.locale = .ko }
        let windows = [await f.session(showing: f.a), await f.session(showing: f.b)]
        for (index, model) in windows.enumerated() {
            #expect(f.context.fileLock.acquire(by: windows[1 - index].id))
            #expect(model.refuseWhileOthersWork())
            f.context.fileLock.release(by: windows[1 - index].id)
            model.gallery.post(.openLimit, .openLimit(10, left: 3))
            model.newFolderPrompt = NewFolderPromptState(name: "", error: ko["error.organizeInvalidName"], itemIDs: [])
            await model.confirmNewFolder()
            #expect(model.diagnosticMessage == ko["batch.busyElsewhere"])
            #expect(model.gallery.notice?.text == String(format: ko["open.limit"]!, 10, 3))
        }
        if fromSettings { hub.update { $0.locale = .en } } else { windows[0].updateGallerySettings { $0.locale = .en } }
        for model in windows {
            #expect(model.diagnosticMessage == en["batch.busyElsewhere"])
            #expect(model.gallery.notice?.text == String(format: en["open.limit"]!, 10, 3))
            #expect(model.newFolderPrompt?.error == en["error.organizeInvalidName"])
        }
        // A window opened now starts in the new language.
        let new = f.session()
        new.gallery.post(.openLimit, .openLimit(10, left: 3))
        #expect(new.gallery.notice?.text == String(format: en["open.limit"]!, 10, 3))
    }

    @Test("The menu bar follows the setting while no viewer window is open")
    func menusWithoutWindow() throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        #expect(!f.coordinator.front.hasWindow)
        for locale in [AppLocale.ko, .en] {
            f.files.context.settings.update { $0.locale = locale }
            for key in ["menu.open", "menu.newTab", "menu.reopenTab", "menu.alwaysOnTop"] {
                #expect(ViewerCommands(coordinator: f.coordinator).text(key) == (try table(locale.rawValue))[key])
            }
        }
    }

    @Test("A message on screen changes language too, with its file name kept")
    func shownMessages() async throws {
        try await withModel { model, tree in
            model.updateGallerySettings { $0.locale = .ko }
            _ = model.handleDroppedURLs([])
            #expect(model.diagnosticMessage == LocalizedStrings.message(for: .unsupportedFormat, locale: .ko))
            model.updateGallerySettings { $0.locale = .en }
            #expect(model.diagnosticMessage == LocalizedStrings.message(for: .unsupportedFormat, locale: .en))

            model.reportBatch(BatchOperationRunner.Outcome<Int>.rolledBack(failedItemName: "a1.png", error: FileOrganizationError.nameCollision))
            let en = try table("en")
            let ko = try table("ko")
            #expect(model.diagnosticMessage == String(format: en["group.failedAt"]!, "a1.png", en["error.organizeCollision"]!))
            model.updateGallerySettings { $0.locale = .ko }
            #expect(model.diagnosticMessage == String(format: ko["group.failedAt"]!, "a1.png", ko["error.organizeCollision"]!))

            await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
            model.addFolderToFavorites(tree.folderA)
            model.addFolderToFavorites(tree.folderA)
            #expect(model.gallery.notice?.text == ko["favorites.error.duplicate"])
            model.updateGallerySettings { $0.locale = .en }
            #expect(model.gallery.notice?.text == en["favorites.error.duplicate"])
        }
    }

    @Test("Tab notices on screen change language (019)")
    func tabNotices() async throws {
        let en = try table("en")
        let ko = try table("ko")
        try await withModel { model, _ in
            for (message, key, value) in [(LocalizedMessage.tabsNotRestored(3), "tabs.notRestored", 3 as CVarArg),
                                          (.key("missing.notFound", name: "gone"), "missing.notFound", "gone" as CVarArg)] {
                model.updateGallerySettings { $0.locale = .ko }
                model.gallery.post(.tabsNotRestored, message)
                #expect(model.gallery.notice?.text == String(format: ko[key]!, value))
                model.updateGallerySettings { $0.locale = .en }
                #expect(model.gallery.notice?.text == String(format: en[key]!, value))
            }
        }
    }

    @Test("Finder tag names written to files follow macOS, not the app language")
    func finderTagNames() async throws {
        try await withModel { model, tree in
            await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false)
            let system = model.localized("tag.red")
            let file = try #require(model.session.currentEntry?.url)
            for locale in [AppLocale.ko, .en] {
                model.updateGallerySettings { $0.locale = locale }
                await model.toggleColorTagAsync(.red)
                #expect(try SystemFinderTagOperator().readTagNames(at: file) == [system])
                await model.toggleColorTagAsync(.red)
            }
        }
    }

    @Test("Sizes and dates use the language setting and keep the user's region")
    func formats() throws {
        let korea = Locale(identifier: "ko_KR")
        #expect(AppLanguage.formatLocale(for: .system, current: korea) == korea)
        let english = AppLanguage.formatLocale(for: .en, current: korea)
        #expect(english.language.languageCode == .english && english.region == .southKorea)
        let item = BrowserItem(id: "a", kind: .image, name: "a.png", url: URL(fileURLWithPath: "/tmp/a.png"), fileSize: 2_500_000, modifiedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let content = BrowserCardContent(item: item)
        #expect(content.metadataLine(locale: .ko, localize: { $0 }).contains("2023년"))
        #expect(content.metadataLine(locale: .en, localize: { $0 }).contains("Nov"))
        #expect(AppLanguage.byteCount(2_500_000, in: .system) == ByteCountFormatter.string(fromByteCount: 2_500_000, countStyle: .file))
        #expect(AppLanguage.byteCount(512, in: .ko) == "512바이트")
        #expect(AppLanguage.byteCount(512, in: .en) == "512 bytes")
    }

    @Test("Open prompts change language: rename, new folder")
    func prompts() async throws {
        let en = try table("en")
        let ko = try table("ko")
        try await withModel { model, tree in
            model.updateGallerySettings { $0.locale = .ko }
            await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false)
            model.newFolderPrompt = NewFolderPromptState(name: "", error: nil, itemIDs: [])
            await model.confirmNewFolder()
            #expect(model.newFolderPrompt?.error == ko["error.organizeInvalidName"])
            model.renameFailure = .organize(.nameCollision)
            model.updateGallerySettings { $0.locale = .en }
            #expect(model.newFolderPrompt?.error == en["error.organizeInvalidName"])
            #expect(model.renameError == en["error.organizeCollision"])
        }
    }

    @Test("Standard menus follow the setting, survive a rebuild, and return to the titles of macOS")
    func standardMenus() throws {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(String, String)]) -> NSMenuItem {
            let top = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            for (name, action) in items { menu.addItem(NSMenuItem(title: name, action: Selector((action)), keyEquivalent: "")) }
            top.submenu = menu
            bar.addItem(top)
            return top
        }
        let app = add("Viewer", [("Viewer 가리기", "hide:"), ("Viewer 종료", "terminate:")])
        let edit = add("편집", [("오려두기", "cut:"), ("붙여넣기", "paste:"), ("이모지 및 기호", "orderFrontCharacterPalette:")])
        let view = add("보기", [("전체 화면 시작", "toggleFullScreen:"), ("탭 막대 보기", "toggleTabBar:")])
        let own = add("태그", [("빨간색", "menuAction:")])
        let locale = CurrentValueSubject<AppLocale, Never>(.system)
        let translator = StandardMenuTranslator(locale: locale.eraseToAnyPublisher(), menuBar: { bar }, appName: "Viewer")
        #expect(edit.title == "편집" && edit.submenu?.items[0].title == "오려두기")

        locale.send(.en)
        #expect(app.title == "Viewer" && app.submenu?.items.map(\.title) == ["Hide Viewer", "Quit Viewer"])
        #expect(edit.title == "Edit" && edit.submenu?.title == "Edit")
        #expect(edit.submenu?.items.map(\.title) == ["Cut", "Paste", "이모지 및 기호"])
        #expect(view.title == "View" && view.submenu?.items.map(\.title) == ["Enter Full Screen", "Show Tab Bar"])
        #expect(own.title == "태그")  // the app names its own menus

        edit.title = "편집"  // what SwiftUI does when it rebuilds the bar
        #expect(edit.title == "Edit")
        // SwiftUI makes new items each time a menu opens; they must be right before it is drawn.
        edit.submenu?.removeItem(at: 0)
        let cut = SpokenItem(title: "오려두기", action: Selector(("cut:")), keyEquivalent: "x")
        _ = cut.accessibilitySetOverrideValue("오려두기", forAttribute: .title)  // as SwiftUI does, for VoiceOver
        edit.submenu?.insertItem(cut, at: 0)
        #expect(cut.title == "Cut" && cut.spokenTitle == "Cut")

        locale.send(.system)
        #expect(edit.title == "편집" && app.submenu?.items.map(\.title) == ["Viewer 가리기", "Viewer 종료"])
        #expect(edit.submenu?.items.map(\.title) == ["오려두기", "붙여넣기", "이모지 및 기호"])
        #expect(cut.spokenTitle == "오려두기")
        withExtendedLifetime(translator) {}
    }

    /// AppKit posts a change of a menu while it holds the lock of its key equivalents. Whoever makes it fill a menu
    /// in the answer waits for that lock forever (`019` T199). This counts the fillings instead of hanging.
    @Test("Translating a menu never makes macOS fill it again", arguments: [AppLocale.system, .en, .ko])
    func translatingFillsNoMenu(locale: AppLocale) async throws {
        let filler = MenuFiller()
        let bar = NSMenu()
        for (title, action) in [("Viewer", "hide:"), ("편집", "paste:")] {
            let top = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            menu.addItem(NSMenuItem(title: title, action: Selector((action)), keyEquivalent: "v"))
            menu.delegate = filler
            top.submenu = menu
            bar.addItem(top)
        }
        let edit = try #require(bar.items[1].submenu)
        let translator = StandardMenuTranslator(locale: Just(locale).eraseToAnyPublisher(), menuBar: { bar }, appName: "Viewer")
        #expect(filler.count == 0)
        let copy = SpokenItem(title: "복사하기", action: Selector(("copy:")), keyEquivalent: "c")
        _ = copy.accessibilitySetOverrideValue("SwiftUI", forAttribute: .title)
        edit.addItem(copy)
        edit.items[0].keyEquivalent = "b"
        #expect(filler.count == 0)
        #expect(copy.spokenTitle == copy.title)
        _ = copy.accessibilitySetOverrideValue("SwiftUI", forAttribute: .title)  // later, and without a notification
        try await Task.sleep(for: .milliseconds(50))
        #expect(filler.count == 0)
        #expect(copy.spokenTitle == copy.title)
        _ = copy.accessibilityTitle()
        #expect(filler.count > 0)  // reading the title for VoiceOver is what fills a menu
        withExtendedLifetime(translator) {}
    }

    /// Guards the ways a text could stop following the setting.
    @Test("No source stores a finished message or formats without the language")
    func sources() throws {
        let root = Self.resources.deletingLastPathComponent()
        var found: [String] = []
        for file in try FileManager.default.subpathsOfDirectory(atPath: root.path) where file.hasSuffix(".swift") && !file.hasSuffix("AppLanguage.swift") {
            let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            for banned in ["diagnosticMessage = ", "Self.message(for", "localizedText(", "NSLocalizedString(", "ByteCountFormatter", "formatted(date:"] where text.contains(banned) {
                found.append("\(file): \(banned)")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test("No menu title is a fixed text")
    func menuTitles() throws {
        let source = try String(contentsOf: Self.resources.deletingLastPathComponent().appendingPathComponent("App/ViewerCommands.swift"), encoding: .utf8)
        #expect(source.contains("CommandMenu("))
        #expect(!source.contains("CommandMenu(\""))
        // macOS always adds its own View menu; a second one with the same title would stand next to it.
        #expect(!source.contains("menu.title.view"))
        // Without a window `model` is a placeholder that does not know the language setting.
        #expect(!source.contains("model.localized("))
    }
}

/// Counts how often macOS asks for the items of a menu.
@MainActor
private final class MenuFiller: NSObject, NSMenuDelegate {
    private(set) var count = 0
    func menuNeedsUpdate(_ menu: NSMenu) { count += 1 }
}

/// Remembers the title set for VoiceOver. `accessibilityTitle()` does not give it back for an item made here, though it
/// does for the items of SwiftUI.
@MainActor
private final class SpokenItem: NSMenuItem {
    private(set) var spokenTitle: String?
    override func accessibilitySetOverrideValue(_ value: Any?, forAttribute attribute: NSAccessibility.Attribute) -> Bool {
        if attribute == .title { spokenTitle = value as? String }
        return super.accessibilitySetOverrideValue(value, forAttribute: attribute)
    }
}

/// A view in a real window that is never shown.
@MainActor
final class Hosted<Content: View> {
    let window: NSWindow
    let host: NSHostingView<Content>

    init(_ content: Content, size: CGSize) {
        _ = PasswordAutoFill.isOff
        host = NSHostingView(rootView: content)
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
    }

    func layout() async {
        for _ in 0..<5 {
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    func pixels() async throws -> Data {
        await layout()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return try #require(bitmap.tiffRepresentation)
    }
}
