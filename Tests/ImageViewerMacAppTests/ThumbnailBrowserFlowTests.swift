import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("013 Thumbnail Browser Flow & Layout Bounds Tests")
struct ThumbnailBrowserFlowTests {
    @MainActor
    @Test("ThumbnailBrowserView fits cleanly on 1280 pt and 640 pt widths in grid and waterfall modes")
    func browserLayoutBoundsAndLocalization() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("browser-ui-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let model = MacViewerModel(settingsStore: store)
        model.session = ViewerSession(
            accessMode: .folder(rootURL: dir, bookmarkState: .active),
            entries: (1...6).map {
                ImageEntry(id: "\($0).png", url: dir.appendingPathComponent("\($0).png"), detectedFormat: nil, fileSizeBytes: 10)
            },
            currentIndex: 0
        )

        for style in BrowserLayoutStyle.allCases {
            model.updateSettings(maxPixelMegapixels: 150, slideshowIntervalSeconds: 3.0, locale: .en, browserLayoutStyle: style)
            let landHost = NSHostingView(
                rootView: ThumbnailBrowserView(model: model, coordinator: model.thumbnailCoordinator)
                    .frame(width: 1280, height: 720)
            )
            landHost.layoutSubtreeIfNeeded()
            #expect(landHost.fittingSize.width <= 1280)

            let portHost = NSHostingView(
                rootView: ThumbnailBrowserView(model: model, coordinator: model.thumbnailCoordinator)
                    .frame(width: 640, height: 960)
            )
            portHost.layoutSubtreeIfNeeded()
            #expect(portHost.fittingSize.width <= 640)
        }

        for key in [
            "menu.browserMode", "menu.prevFolder", "menu.nextFolder",
            "settings.browserLayoutStyle", "browser.grid", "browser.waterfall",
            "settings.recursiveSubfolders", "error.folderJumpNeedsParent",
        ] {
            #expect(model.localized(key) != key)
        }
    }

    @MainActor
    @Test("Browser toggle, single-click open, and R1 sibling-folder guard without parent grant")
    func browserToggleAndFolderJumpGuard() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("browser-flow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: dir.appendingPathComponent("1.png"))
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: dir.appendingPathComponent("2.png"))
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let model = MacViewerModel(settingsStore: store)
        model.openFolder(url: dir, persistBookmark: false)

        #expect(model.viewMode == .singleImage)
        model.toggleBrowserMode()
        #expect(model.viewMode == .browser)
        model.openEntryFromBrowser(at: 1)
        #expect(model.viewMode == .singleImage)
        #expect(model.session.currentIndex == 1)

        // No authorized parent above `dir` -> must fail safely with guidance (`R1`).
        model.navigateSiblingFolder(direction: .next)
        #expect(model.diagnosticMessage == model.localized("error.folderJumpNeedsParent"))
    }
}
