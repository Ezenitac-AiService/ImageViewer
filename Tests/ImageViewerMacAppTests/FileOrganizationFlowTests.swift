import AppKit
import CoreGraphics
import Foundation
import ImageViewerCore
import SwiftUI
import Testing
@testable import ImageViewerMacApp

private final class RecordingClipboardPresenter: ClipboardAndFinderPresenting {
    var revealedURLs: [URL] = []
    var copiedFiles: [URL] = []
    var copiedImageCount: Int = 0
    var chosenDestination: URL?

    func revealInFinder(url: URL) {
        revealedURLs.append(url)
    }

    func copyFileReference(url: URL) -> Bool {
        copiedFiles.append(url)
        return true
    }

    func copyFileReferences(urls: [URL]) -> Bool {
        copiedFiles.append(contentsOf: urls)
        return true
    }

    func copyImage(_ image: CGImage) -> Bool {
        copiedImageCount += 1
        return true
    }

    func chooseDestinationFolder(suggestedURL: URL?) -> URL? {
        chosenDestination
    }
}

private final class InMemoryFinderTagOperator: FinderTagging, @unchecked Sendable {
    var store: [URL: [String]] = [:]

    func readTagNames(at url: URL) throws -> [String] {
        store[url] ?? []
    }

    func writeTagNames(_ tagNames: [String], at url: URL) throws {
        store[url] = tagNames
    }
}

@Suite("015 Finder Reveal, Clipboard, Organize, Unified Undo & Tags Flow Tests")
struct FileOrganizationFlowTests {
    private static func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-org-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.resolvingSymlinksInPath()
    }

    private static func makeSettingsStore(in dir: URL) -> SettingsStore {
        SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
    }

    @MainActor
    @Test("US1: Reveal in Finder, Copy File, Copy Image, and archive read-only guards (Q3: A)")
    func revealAndClipboardRespectArchiveMode() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let imgURL = dir.appendingPathComponent("a.jpg")
        try Data("img".utf8).write(to: imgURL)

        let presenter = RecordingClipboardPresenter()
        let model = MacViewerModel(
            settingsStore: Self.makeSettingsStore(in: dir),
            clipboardPresenter: presenter
        )
        model.openFolder(url: dir, persistBookmark: false)
        let resolvedImg = try #require(model.session.currentEntry?.url)

        model.revealCurrentInFinder()
        model.copyCurrentFile()
        #expect(presenter.revealedURLs == [resolvedImg])
        #expect(presenter.copiedFiles == [resolvedImg])

        // Archive session: Reveal targets parent archive; mutating actions rejected cleanly
        let archiveURL = dir.appendingPathComponent("comic.cbz")
        try Data("zip".utf8).write(to: archiveURL)
        model.session = ViewerSession(
            accessMode: .archive(archiveURL: archiveURL, entryCount: 1),
            entries: [ImageEntry(id: "01.jpg", url: archiveURL, detectedFormat: nil, fileSizeBytes: 10)],
            currentIndex: 0
        )
        presenter.revealedURLs.removeAll()
        model.revealCurrentInFinder()
        #expect(presenter.revealedURLs == [archiveURL])

        model.copyCurrentFile()
        #expect(model.diagnosticMessage != nil)
        model.requestRename()
        #expect(!model.isRenamePresented)
    }

    @MainActor
    @Test("US2: Rename preserves extension (Q6: A) and unified single-slot Cmd+Z Undo works (Q4: A)")
    func renameAndMoveWithUnifiedUndo() throws {
        let dir = try Self.makeTempDir()
        let dest = try Self.makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: dest)
        }

        let orig = dir.appendingPathComponent("one.jpg")
        try Data("img".utf8).write(to: orig)

        let model = MacViewerModel(settingsStore: Self.makeSettingsStore(in: dir))
        model.openFolder(url: dir, persistBookmark: false)

        model.requestRename()
        #expect(model.isRenamePresented)
        model.renameBaseNameInput = "renamed_one"
        model.confirmRename()

        let renamed = dir.appendingPathComponent("renamed_one.jpg")
        #expect(!model.isRenamePresented)
        #expect(FileManager.default.fileExists(atPath: renamed.path))
        #expect(model.session.currentEntry?.url.lastPathComponent == "renamed_one.jpg")

        // Undo rename
        model.undoLastAction()
        #expect(FileManager.default.fileExists(atPath: orig.path))
        #expect(model.session.currentEntry?.url.lastPathComponent == "one.jpg")

        // Move to folder on same temp volume & Undo move
        model.moveCurrentToFolder(destinationFolderURL: dest)
        let moved = dest.appendingPathComponent("one.jpg")
        #expect(FileManager.default.fileExists(atPath: moved.path))
        #expect(model.session.entries.isEmpty)

        model.undoLastAction()
        #expect(FileManager.default.fileExists(atPath: orig.path))
        #expect(model.session.entries.count == 1)
    }

    @MainActor
    @Test("US3: Color tag toggle preserves custom tags (Q7: A, F1) and 1,000-entry OR filter finishes under 100 ms (SC-003, F5)")
    func tagToggleAndPerformanceFilter() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let imgURL = dir.appendingPathComponent("pic.jpg")
        try Data("img".utf8).write(to: imgURL)

        let tagOp = InMemoryFinderTagOperator()
        tagOp.store[imgURL] = ["여행", "빨간색"]

        let model = MacViewerModel(
            settingsStore: Self.makeSettingsStore(in: dir),
            finderTagOperator: tagOp
        )
        model.openFolder(url: dir, persistBookmark: false)
        let resolvedImg = try #require(model.session.currentEntry?.url)
        tagOp.store[resolvedImg] = ["여행", "빨간색"]

        // Toggle red off -> custom tag preserved
        model.toggleColorTag(.red)
        #expect(tagOp.store[resolvedImg] == ["여행"])
        #expect(model.entryTags["pic.jpg"]?.isEmpty == true)

        // Toggle blue on -> custom tag preserved
        model.toggleColorTag(.blue)
        #expect(tagOp.store[resolvedImg]?.contains("여행") == true)
        #expect(model.entryTags["pic.jpg"]?.contains(.blue) == true)

        // 1,000-entry OR filtering timing check (`SC-003`, `F5`)
        var entries: [ImageEntry] = []
        for i in 0..<1_000 {
            let id = "img_\(i).jpg"
            entries.append(ImageEntry(id: id, url: dir.appendingPathComponent(id), detectedFormat: nil, fileSizeBytes: 1))
            if i % 3 == 0 {
                model.entryTags[id] = [.red]
            } else if i % 5 == 0 {
                model.entryTags[id] = [.yellow]
            }
        }
        model.session = ViewerSession(
            accessMode: .folder(rootURL: dir, bookmarkState: .none),
            entries: entries,
            currentIndex: 0
        )
        model.toggleTagFilter(.red)
        model.toggleTagFilter(.yellow)

        let clock = ContinuousClock()
        var count = 0
        let elapsed = clock.measure {
            count = model.filteredEntries.count
        }
        #expect(count > 0)
        #expect(elapsed < PerfBudget.scaled(.milliseconds(100)), "OR filter: \(elapsed)")
    }

    @MainActor
    @Test("RenameOverlay NSHostingView layout bounds fit cleanly without zero/negative size")
    func renameOverlayLayoutBounds() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = MacViewerModel(settingsStore: Self.makeSettingsStore(in: dir))
        let view = RenameOverlay(model: model, originalExtension: "jpg")
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 420)
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width > 0)
        #expect(host.fittingSize.height > 0)

        // InfoHUDView with active Finder tags renders cleanly (`T017`).
        let sampleURL = dir.appendingPathComponent("tagged.jpg")
        model.session = ViewerSession(
            accessMode: .folder(rootURL: dir, bookmarkState: .none),
            entries: [ImageEntry(id: "tagged.jpg", url: sampleURL, detectedFormat: .jpeg, fileSizeBytes: 100)],
            currentIndex: 0
        )
        model.entryTags["tagged.jpg"] = [.red, .blue]
        let hudInfo = ImageInfoSnapshot(
            url: sampleURL,
            metadata: ImageMetadata(format: .jpeg, pixelWidth: 800, pixelHeight: 600, frameCount: 1, fileSizeBytes: 100),
            zoomScale: 1.0
        )
        let hudHost = NSHostingView(rootView: InfoHUDView(model: model, info: hudInfo))
        hudHost.frame = NSRect(x: 0, y: 0, width: 400, height: 240)
        hudHost.layoutSubtreeIfNeeded()
        #expect(hudHost.fittingSize.width > 0)
        #expect(hudHost.fittingSize.height > 0)
    }
}
