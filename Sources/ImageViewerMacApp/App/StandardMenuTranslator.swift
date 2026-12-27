import AppKit
import Combine
import ImageViewerCore

/// Keeps the menu titles and items that SwiftUI and AppKit add ("Edit", "Copy", "Hide", …) in the
/// language setting. macOS translates them once, at launch, so a fixed language needs new titles.
/// With `system` they get back the titles macOS gave them. Items macOS inserts for its own features
/// (window tiling, Writing Tools, AutoFill, dictation, emoji) are not touched.
@MainActor
final class StandardMenuTranslator {
    /// A title of macOS and the one shown in its place.
    private struct Replacement {
        let original: String
        let shown: String
    }

    private let menuBar: () -> NSMenu?
    private let appName: String
    private var locale: AppLocale = .system
    private let replacements = NSMapTable<AnyObject, Box>.weakToStrongObjects()
    private var observations: Set<AnyCancellable> = []
    private var isTranslating = false
    private var isScheduled = false

    private final class Box {
        let value: Replacement
        init(_ value: Replacement) { self.value = value }
    }

    init(
        locale: AnyPublisher<AppLocale, Never>,
        menuBar: @escaping () -> NSMenu? = { NSApp?.mainMenu },
        appName: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? ProcessInfo.processInfo.processName
    ) {
        self.menuBar = menuBar
        self.appName = appName
        locale.removeDuplicates().sink { [weak self] in
            self?.locale = $0
            self?.translate()
        }.store(in: &observations)
        // SwiftUI sets its own titles again when it rebuilds the menu bar, and makes new items each
        // time a menu opens. Translating at once keeps the old language from showing.
        for name in [NSMenu.didAddItemNotification, NSMenu.didChangeItemNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] notification in
                MainActor.assumeIsolated { self?.menuDidChange(notification.object as? NSMenu) }
            }.store(in: &observations)
        }
    }

    private func menuDidChange(_ menu: NSMenu?) {
        guard !isTranslating, let menu, let bar = menuBar() else { return }
        if menu === bar {
            translate()
        } else if let index = bar.items.firstIndex(where: { $0.submenu === menu }) {
            translate(bar.items[index], isAppMenu: index == 0)
        }
        schedule()
    }

    /// Once more after the current event: SwiftUI sets the VoiceOver titles after it adds the items,
    /// and posts nothing for them.
    private func schedule() {
        guard !isScheduled else { return }
        isScheduled = true
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                self?.isScheduled = false
                self?.translate()
            }
        }
    }

    func translate() {
        for (index, top) in (menuBar()?.items ?? []).enumerated() { translate(top, isAppMenu: index == 0) }
    }

    private func translate(_ top: NSMenuItem, isAppMenu: Bool) {
        guard let menu = top.submenu else { return }
        isTranslating = true  // each new title posts the notification again
        defer { isTranslating = false }
        if !isAppMenu, let key = menuKey(of: top) {
            retitle(top, key: key)
            let shown = newTitle(for: menu, current: menu.title, key: key)
            if menu.title != shown { menu.title = shown }
        }
        for item in menu.items {
            guard let key = Self.itemKey(of: item, inAppMenu: isAppMenu) else { continue }
            retitle(item, key: key)
        }
    }

    private func retitle(_ item: NSMenuItem, key: String) {
        let shown = newTitle(for: item, current: item.title, key: key)
        if item.title != shown { item.title = shown }
        // SwiftUI overrides the title that VoiceOver reads; only another override replaces it. It is set without
        // looking at the old one: `accessibilityTitle()` makes macOS fill the menu, and when the notification comes
        // while macOS changes the key equivalents, that waits for a lock of this same thread forever (`019` T199).
        _ = item.accessibilitySetOverrideValue(shown, forAttribute: .title)
    }

    private func newTitle(for target: AnyObject, current: String, key: String) -> String {
        let known = replacements.object(forKey: target)?.value
        // A title that is not ours was set by macOS since the last pass.
        let original = known.flatMap { $0.shown == current ? $0.original : nil } ?? current
        let shown = locale == .system ? original : AppLanguage.text(key, in: locale).replacingOccurrences(of: "%@", with: appName)
        replacements.setObject(Box(Replacement(original: original, shown: shown)), forKey: target)
        return shown
    }

    /// The menus macOS creates, known by what is in them. The app's own menus name themselves.
    private func menuKey(of top: NSMenuItem) -> String? {
        guard let menu = top.submenu else { return nil }
        if menu === NSApp?.helpMenu { return "menu.title.help" }
        if Self.contains("performClose:", in: menu) { return "menu.title.file" }
        if Self.contains("paste:", in: menu) { return "menu.title.edit" }
        if Self.contains("performMiniaturize:", in: menu) { return "menu.title.window" }
        if Self.contains("showHelp:", in: menu) { return "menu.title.help" }
        // The View menu can still be without its standard items, but it always follows Edit.
        guard let bar = top.menu, let index = bar.items.firstIndex(of: top), index > 0,
              let previous = bar.items[index - 1].submenu, Self.contains("paste:", in: previous) else { return nil }
        return "menu.title.view"
    }

    private static func contains(_ action: String, in menu: NSMenu) -> Bool {
        menu.items.contains { $0.action.map(NSStringFromSelector) == action }
    }

    /// Items whose title depends on the front window.
    private static func stateKey(for action: String) -> String? {
        let window = NSApp?.keyWindow ?? NSApp?.mainWindow
        switch action {
        case "toggleFullScreen:":
            return window?.styleMask.contains(.fullScreen) == true ? "menu.standard.exitFullScreen" : "menu.standard.enterFullScreen"
        case "toggleTabBar:":
            return window?.tabGroup?.isTabBarVisible == true ? "menu.standard.hideTabBar" : "menu.standard.showTabBar"
        case "toggleTabOverview:":
            return window?.tabGroup?.isOverviewVisible == true ? "menu.standard.exitTabOverview" : "menu.standard.showAllTabs"
        default:
            return nil
        }
    }

    private static func itemKey(of item: NSMenuItem, inAppMenu: Bool) -> String? {
        if inAppMenu {
            if let services = NSApp?.servicesMenu, item.submenu === services { return "menu.standard.services" }
            if item.keyEquivalent == ",", item.keyEquivalentModifierMask == .command { return "menu.standard.settings" }
        }
        guard let action = item.action.map(NSStringFromSelector) else { return nil }
        if item.isAlternate, action == "terminate:" { return "menu.standard.quitKeepingWindows" }
        return stateKey(for: action) ?? itemKeys[action]
    }

    private static let itemKeys = [
        "orderFrontStandardAboutPanel:": "menu.standard.about",
        "hide:": "menu.standard.hide",
        "hideOtherApplications:": "menu.standard.hideOthers",
        "unhideAllApplications:": "menu.standard.showAll",
        "terminate:": "menu.standard.quit",
        "performClose:": "menu.standard.close",
        "closeAll:": "menu.standard.closeAll",
        "undo:": "menu.standard.undo",
        "redo:": "menu.standard.redo",
        "cut:": "menu.standard.cut",
        "copy:": "menu.standard.copy",
        "paste:": "menu.standard.paste",
        "delete:": "menu.standard.delete",
        "selectAll:": "menu.standard.selectAll",
        "performMiniaturize:": "menu.standard.minimize",
        "miniaturizeAll:": "menu.standard.minimizeAll",
        "performZoom:": "menu.standard.zoom",
        "zoomAll:": "menu.standard.zoomAll",
        "arrangeInFront:": "menu.standard.bringAllToFront",
        "selectPreviousTab:": "menu.standard.previousTab",
        "selectNextTab:": "menu.standard.nextTab",
        "moveTabToNewWindow:": "menu.standard.moveTab",
        "mergeAllWindows:": "menu.standard.mergeWindows",
        "showHelp:": "menu.standard.help",
    ]
}
