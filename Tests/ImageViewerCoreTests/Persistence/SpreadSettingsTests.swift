import Foundation
import ImageViewerCore
import Testing

@Suite("Spread Settings & SessionViewOptions")
struct SpreadSettingsTests {
    @Test("Default AppSettings values are single, leftToRight, and oddEven")
    func defaults() {
        let settings = AppSettings.default
        #expect(settings.pageLayoutMode == .single)
        #expect(settings.readingDirection == .leftToRight)
        #expect(settings.spreadPairingOffset == .oddEven)
    }

    @Test("Round-trip JSON persistence preserves all spread fields")
    func roundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spread-settings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("settings.json")
        let store = SettingsStore(fileURL: fileURL)

        var settings = AppSettings.default
        settings.pageLayoutMode = .autoWhenWide
        settings.readingDirection = .rightToLeft
        settings.spreadPairingOffset = .shiftedEvenOdd
        try store.save(settings)

        let loaded = store.load()
        #expect(loaded.recoveredFromError == nil)
        #expect(loaded.settings.pageLayoutMode == .autoWhenWide)
        #expect(loaded.settings.readingDirection == .rightToLeft)
        #expect(loaded.settings.spreadPairingOffset == .shiftedEvenOdd)
    }

    @Test("Legacy JSON missing spread keys and unknown raw values fall back to safe defaults")
    func legacyFallback() throws {
        let json = """
        {
          "schemaVersion": 1,
          "pageLayoutMode": "unknown_future_mode",
          "readingDirection": 123
        }
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(decoded.pageLayoutMode == .single)
        #expect(decoded.readingDirection == .leftToRight)
        #expect(decoded.spreadPairingOffset == .oddEven)
    }

    @Test("SessionViewOptions isolates, overlays, and selectively adopts spread fields")
    func sessionViewOptionsIsolation() {
        var defaults = AppSettings.default
        defaults.pageLayoutMode = .twoPage
        defaults.readingDirection = .rightToLeft
        defaults.spreadPairingOffset = .shiftedEvenOdd

        var tabA = SessionViewOptions(defaults: defaults)
        var tabB = SessionViewOptions(defaults: .default)

        #expect(tabA.pageLayoutMode == .twoPage)
        #expect(tabA.readingDirection == .rightToLeft)
        #expect(tabA.spreadPairingOffset == .shiftedEvenOdd)
        #expect(tabB.pageLayoutMode == .single)

        let overlaid = tabA.overlay(on: .default)
        #expect(overlaid.pageLayoutMode == .twoPage)
        #expect(overlaid.readingDirection == .rightToLeft)
        #expect(overlaid.spreadPairingOffset == .shiftedEvenOdd)

        var updated = tabA
        updated.readingDirection = .leftToRight
        tabB.adopt(changesFrom: tabA, to: updated)
        #expect(tabB.readingDirection == .leftToRight)
        #expect(tabB.pageLayoutMode == .single)
        #expect(tabB.spreadPairingOffset == .oddEven)

        tabA.spreadPairingOffset = tabA.spreadPairingOffset.toggled
        #expect(tabA.spreadPairingOffset == .oddEven)
    }
}
