import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("018 Show Info, folder prompt, and progress layout bounds (T059, T068)")
@MainActor
struct SelectionInfoLayoutBoundsTests {
    private func fits<V: View>(_ view: V, width: CGFloat) -> Bool {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: width, height: 600)
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        return size.width > 0 && size.height > 0 && size.width <= width && size.height <= 600
    }

    @Test("The popover, the prompt, and the confirmation fit at 640 and 1280 pt")
    func bounds() throws {
        let dir = try GalleryFixtureBuilder.makeTempRoot("iv-018-bounds")
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: dir.appendingPathComponent("s.json")))
        var summary = SelectionInfoSummary(items: [
            .init(name: String(repeating: "very-long-file-name-", count: 8) + ".png", kind: .image, fileSize: 12_345_678),
            .init(name: "sub", kind: .folder, fileSize: nil),
        ], isInsideArchive: false)
        summary.updateFolderBytes(.calculating(partial: 0))
        model.newFolderPrompt = NewFolderPromptState(name: "New Folder", error: "Invalid name", itemIDs: ["a", "b"])
        let confirmation = BatchTrashConfirmation(itemIDs: ["a", "b", "c", "d"], sampleNames: ["a.png", "b.png", "c.png"])
        for width in [CGFloat(640), 1280] {
            #expect(fits(SelectionInfoPopover(summary: summary, localize: model.localized), width: width))
            #expect(fits(NewFolderPromptOverlay(model: model), width: width))
            #expect(fits(BatchTrashConfirmationOverlay(model: model, state: confirmation), width: width))
            #expect(fits(BatchProgressOverlay(runner: model.batchRunner, localize: model.localized).frame(minWidth: 1, minHeight: 1), width: width))
        }
    }

    @Test("Mouse settings keep their full height in a short window, in both languages (T078)", arguments: [AppLocale.ko, .en])
    func mouseSettingsWrap(locale: AppLocale) throws {
        let dir = try GalleryFixtureBuilder.makeTempRoot("iv-018-mouse")
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: dir.appendingPathComponent("s.json")))
        model.settings.locale = locale
        let controller = NSHostingController(rootView: MouseSettingsSection(hub: model.context.settings))
        let full = controller.sizeThatFits(in: CGSize(width: 380, height: 10_000)).height
        let squeezed = controller.sizeThatFits(in: CGSize(width: 380, height: 10)).height
        #expect(full > 0)
        #expect(squeezed == full, "\(squeezed) of \(full)")
    }
}
