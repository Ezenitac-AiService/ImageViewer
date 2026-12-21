import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("012 Archive Viewer Flow & Password Overlay Tests")
struct ArchiveViewerFlowTests {
    @MainActor
    @Test("ArchivePasswordOverlay fits cleanly on 1280 pt and 640 pt widths and keys are localized")
    func passwordOverlayLayoutAndLocalization() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("arch-ui-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let model = MacViewerModel(settingsStore: store)

        let landscapeHost = NSHostingView(
            rootView: ArchivePasswordOverlay(model: model, archiveDisplayName: "secret.cbz", errorMessage: nil)
                .frame(width: 1280, height: 720)
        )
        landscapeHost.layoutSubtreeIfNeeded()
        #expect(landscapeHost.fittingSize.width <= 1280)
        #expect(landscapeHost.fittingSize.height <= 720)

        let portraitHost = NSHostingView(
            rootView: ArchivePasswordOverlay(model: model, archiveDisplayName: "secret.cbz", errorMessage: model.localized("error.archiveWrongPassword"))
                .frame(width: 640, height: 960)
        )
        portraitHost.layoutSubtreeIfNeeded()
        #expect(portraitHost.fittingSize.width <= 640)
        #expect(portraitHost.fittingSize.height <= 960)

        for key in [
            "settings.naturalSortMode", "sort.windowsCompatible", "sort.finderStandard",
            "archive.password.title", "archive.password.message", "archive.password.placeholder",
            "archive.password.cancel", "archive.password.unlock",
            "error.archiveEmpty", "error.archiveWrongPassword", "error.archiveCorrupt", "error.archiveReadOnly",
        ] {
            #expect(model.localized(key) != key)
        }
    }

    @MainActor
    @Test("Trash deletion is strictly disabled in archive mode (Z3) and sort mode persists")
    func archiveTrashGuardAndSortModePersistence() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("arch-guard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let model = MacViewerModel(settingsStore: store)
        let archiveURL = dir.appendingPathComponent("manga.cbz")
        let desc = ArchiveEntryDescriptor(
            id: "001.jpg",
            displayName: "001.jpg",
            localHeaderOffset: 0,
            compressedSize: 10,
            uncompressedSize: 10,
            compressionMethod: 0,
            generalPurposeFlags: 0,
            crc32: 0
        )
        model.session = ViewerSession(
            accessMode: .archive(archiveURL: archiveURL, entryCount: 1),
            entries: [ImageEntry(id: "001.jpg", url: archiveURL, detectedFormat: nil, fileSizeBytes: 10, archiveDescriptor: desc)],
            currentIndex: 0
        )

        #expect(model.isArchiveSession == true)
        model.requestMoveToTrash()
        #expect(model.trashConfirmation == nil)
        #expect(model.diagnosticMessage == model.localized("error.archiveReadOnly"))

        model.updateSettings(maxPixelMegapixels: 150, slideshowIntervalSeconds: 3.0, locale: .en, naturalSortMode: .finderStandard)
        #expect(store.load().settings.naturalSortMode == .finderStandard)
    }
}
