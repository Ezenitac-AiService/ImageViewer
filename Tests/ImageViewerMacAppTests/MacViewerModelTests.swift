import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("MacViewerModel Tests")
struct MacViewerModelTests {
    @Test("Single-file launch disables sibling navigation")
    @MainActor
    func singleFileDisablesNavigation() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-macmodel-\(UUID().uuidString)")
        let settingsURL = dir.appendingPathComponent("settings.json")
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: settingsURL))
        model.openSingleFile(url: dir.appendingPathComponent("missing.png"))
        #expect(!model.session.canNavigateSiblings)
    }

    @Test("Settings updates clamp bounds and persist atomically")
    @MainActor
    func settingsUpdatePersistsAndClamps() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-macset-\(UUID().uuidString)")
        let settingsURL = dir.appendingPathComponent("settings.json")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SettingsStore(fileURL: settingsURL)
        let model = MacViewerModel(settingsStore: store)
        model.updateSettings(maxPixelMegapixels: 5000, slideshowIntervalSeconds: 0.1, locale: .en)

        let reloaded = store.load().settings
        #expect(reloaded.maxPixelMegapixels == 1000)
        #expect(reloaded.slideshowIntervalSeconds == 0.5)
        #expect(reloaded.locale == .en)
        #expect(model.session.slideshowIntervalSeconds == 0.5)
        #expect(model.session.localePreference == .en)
    }

    @Test("Slideshow toggle flips active state safely")
    @MainActor
    func slideshowToggle() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-macss-\(UUID().uuidString)")
        let settingsURL = dir.appendingPathComponent("settings.json")
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: settingsURL))
        #expect(!model.session.isSlideshowActive)
        model.toggleSlideshow()
        #expect(model.session.isSlideshowActive)
        model.toggleSlideshow()
        #expect(!model.session.isSlideshowActive)
    }

    @Test("System locale resolves cleanly to ko or en")
    func systemLocaleResolution() {
        let locale = MacSystemLocale.current()
        #expect(locale == .ko || locale == .en)
    }
}
