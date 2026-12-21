import Foundation
import Testing
@testable import ImageViewerCore

@Suite("011 Trash Deletion Domain & Settings Tests")
struct TrashDeletionTests {
    @Test("TrashConfirmationButton toggles strictly between cancel and moveToTrash")
    func buttonToggle() {
        var button: TrashConfirmationButton = .cancel
        button = button.toggled()
        #expect(button == .moveToTrash)
        button = button.toggled()
        #expect(button == .cancel)
    }

    @Test("TrashConfirmationState sanitizes display name and defaults to cancel with rememberChoice false")
    func confirmationStateDefaults() {
        let url = URL(fileURLWithPath: "/Users/secret/folder/photo\n.png")
        let state = TrashConfirmationState(entryID: "/Users/secret/folder/photo\n.png", url: url)
        #expect(state.focusedButton == .cancel)
        #expect(state.rememberChoice == false)
        #expect(!state.sanitizedDisplayName.contains("/Users/secret"))
        #expect(!state.sanitizedDisplayName.contains("\n"))
    }

    @Test("ViewerSession.removeEntry advances to next, previous on last, and nil when empty")
    func viewerSessionRemoveAndRestore() {
        let e1 = ImageEntry(id: "a.png", url: URL(fileURLWithPath: "/tmp/a.png"), detectedFormat: .png, fileSizeBytes: 1)
        let e2 = ImageEntry(id: "b.png", url: URL(fileURLWithPath: "/tmp/b.png"), detectedFormat: .png, fileSizeBytes: 2)
        let e3 = ImageEntry(id: "c.png", url: URL(fileURLWithPath: "/tmp/c.png"), detectedFormat: .png, fileSizeBytes: 3)

        var session = ViewerSession(
            accessMode: .folder(rootURL: URL(fileURLWithPath: "/tmp"), bookmarkState: .active),
            entries: [e1, e2, e3],
            currentIndex: 1
        )

        let removedMiddle = session.removeEntry(id: "b.png")
        #expect(removedMiddle?.entry == e2)
        #expect(removedMiddle?.index == 1)
        #expect(session.entries == [e1, e3])
        #expect(session.currentIndex == 1)
        #expect(session.currentEntry == e3)

        let removedLast = session.removeEntry(id: "c.png")
        #expect(removedLast?.entry == e3)
        #expect(session.entries == [e1])
        #expect(session.currentIndex == 0)
        #expect(session.currentEntry == e1)

        // Restore c.png back at index 1
        session.insertRestoredEntry(e3, at: 1)
        #expect(session.entries == [e1, e3])
        #expect(session.currentIndex == 1)
        #expect(session.currentEntry == e3)

        _ = session.removeEntry(id: "a.png")
        _ = session.removeEntry(id: "c.png")
        #expect(session.entries.isEmpty)
        #expect(session.currentIndex == nil)
        #expect(session.currentEntry == nil)
    }

    @Test("AppSettings loads legacy JSON without confirmBeforeTrash as true")
    func legacySettingsDefaultConfirmBeforeTrashTrue() throws {
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "locale": "ko",
          "maxPixelMegapixels": 150,
          "slideshowIntervalSeconds": 3.0
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        #expect(decoded.confirmBeforeTrash == true)
    }

    @Test("AppSettings round-trips confirmBeforeTrash false cleanly")
    func settingsRoundTripConfirmFalse() throws {
        var settings = AppSettings.default
        settings.confirmBeforeTrash = false
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decoded.confirmBeforeTrash == false)
    }
}
