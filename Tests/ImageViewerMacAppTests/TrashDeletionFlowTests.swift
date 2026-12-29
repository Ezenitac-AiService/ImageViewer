import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

private final class StubTrashOperator: TrashFileOperator, @unchecked Sendable {
    var trashResult: Result<URL, TrashDeletionError>
    var restoreError: TrashDeletionError?
    private(set) var trashedURLs: [URL] = []
    private(set) var restoreCalls: [(URL, URL)] = []

    init(trashResult: Result<URL, TrashDeletionError>) {
        self.trashResult = trashResult
    }

    func moveToTrash(at url: URL) throws -> URL {
        switch trashResult {
        case .success(let dest):
            trashedURLs.append(url)
            return dest
        case .failure(let err):
            throw err
        }
    }

    func restoreFromTrash(at trashedURL: URL, to originalURL: URL) throws {
        restoreCalls.append((trashedURL, originalURL))
        if let err = restoreError {
            throw err
        }
    }
}

private func makeTempFolderWithImages(_ names: [String]) throws -> (URL, [URL]) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("trash-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var urls: [URL] = []
    let pngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    for name in names {
        let u = dir.appendingPathComponent(name)
        try pngHeader.write(to: u)
        urls.append(u)
    }
    return (dir, urls)
}

@Suite("011 Trash Deletion Flow & Overlay Layout Tests")
struct TrashDeletionFlowTests {
    @MainActor
    @Test("Default Cancel focus, Remember-my-choice ignored on Cancel, persisted on Move to Trash, and C1/E1 guards")
    func trashConfirmationFlowAndGuards() async throws {
        let (dir, _) = try makeTempFolderWithImages(["a.png", "b.png"])
        defer { try? FileManager.default.removeItem(at: dir) }

        let settingsURL = dir.appendingPathComponent("settings.json")
        let store = SettingsStore(fileURL: settingsURL)
        let trashedDest = dir.appendingPathComponent(".trashed-a.png")
        let op = StubTrashOperator(trashResult: .success(trashedDest))
        let model = MacViewerModel(context: ViewerAppContext(settingsStore: store, locationAccess: .direct), trashOperator: op)
        await model.openFolderAndWait(url: dir, persistBookmark: false)
        #expect(model.session.entries.count == 2)

        // Start slideshow, then request Move to Trash -> slideshow must stop immediately (`E1`).
        model.toggleSlideshow()
        #expect(model.session.isSlideshowActive == true)
        model.requestMoveToTrash()
        #expect(model.session.isSlideshowActive == false)
        #expect(model.trashConfirmation?.focusedButton == .cancel)
        let firstID = model.session.entries[0].id
        #expect(model.trashConfirmation?.entryID == firstID)

        // Conflicting navigation must be blocked while modal is open (`C1`).
        model.nextImage()
        #expect(model.session.currentIndex == 0)

        // Checking Remember my choice and clicking Cancel must NOT suppress confirmation (`FR-002`).
        model.setTrashRememberChoice(true)
        model.cancelTrashConfirmation()
        #expect(model.settings.confirmBeforeTrash == true)
        #expect(model.trashConfirmation == nil)
        #expect(op.trashedURLs.isEmpty)

        // Toggle focus -> moveToTrash, check Remember, confirm -> moves & persists `confirmBeforeTrash = false`.
        model.requestMoveToTrash()
        model.toggleTrashFocusedButton()
        #expect(model.trashConfirmation?.focusedButton == .moveToTrash)
        model.setTrashRememberChoice(true)
        await model.confirmMoveToTrashAsync()

        #expect(model.settings.confirmBeforeTrash == false)
        #expect(store.load().settings.confirmBeforeTrash == false)
        #expect(model.session.entries.count == 1)
        #expect(model.lastTrashedRecord != nil)

        // Undo restores the removed entry back into the session (`Q3: A`).
        await model.undoLastActionAsync()
        #expect(model.session.entries.count == 2)
        #expect(model.lastTrashedRecord == nil)
        #expect(op.restoreCalls.count == 1)
    }

    @MainActor
    @Test("Unsupported volume (R1), Undo collision (R2), and singleFile Undo guidance (S3) fail closed")
    func trashNegativeAndFailurePaths() async throws {
        let (dir, urls) = try makeTempFolderWithImages(["one.png", "two.png"])
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let op = StubTrashOperator(trashResult: .failure(.trashUnsupportedOnVolume))
        let model = MacViewerModel(context: ViewerAppContext(settingsStore: store, locationAccess: .direct), trashOperator: op)
        await model.openFolderAndWait(url: dir, persistBookmark: false)
        model.updateSettings(maxPixelMegapixels: 150, slideshowIntervalSeconds: 3.0, locale: .en, confirmBeforeTrash: false)

        model.requestMoveToTrash()
        await model.waitForActiveFileCommand()
        #expect(model.session.entries.count == 2)
        #expect(model.diagnosticMessage == model.localized("error.trashUnsupported"))

        // Undo collision leaves record intact and shows collision message.
        op.trashResult = .success(dir.appendingPathComponent(".trashed-one.png"))
        model.requestMoveToTrash()
        await model.waitForActiveFileCommand()
        #expect(model.session.entries.count == 1)
        op.restoreError = .undoCollision
        await model.undoLastActionAsync()
        #expect(model.session.entries.count == 1)
        #expect(model.diagnosticMessage == model.localized("error.trashUndoCollision"))

        // singleFile mode Undo directs user to Finder Trash (`S3`).
        model.openSingleFile(url: urls[0])
        model.requestMoveToTrash()
        await model.waitForActiveFileCommand()
        #expect(model.session.entries.isEmpty)
        await model.undoLastActionAsync()
        #expect(model.diagnosticMessage == model.localized("error.trashUndoFinder"))
    }

    @MainActor
    @Test("TrashConfirmationOverlay fits cleanly on 1280 pt and 640 pt widths and keys are localized")
    func overlayLayoutBoundsAndLocalization() throws {
        let (dir, urls) = try makeTempFolderWithImages(["sample.png"])
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let model = MacViewerModel(settingsStore: store)
        model.openSingleFile(url: urls[0])
        model.requestMoveToTrash()
        guard let state = model.trashConfirmation else {
            Issue.record("Expected trashConfirmation state")
            return
        }

        let landscapeHost = NSHostingView(
            rootView: TrashConfirmationOverlay(model: model, state: state).frame(width: 1280, height: 720)
        )
        landscapeHost.layoutSubtreeIfNeeded()
        #expect(landscapeHost.fittingSize.width <= 1280)
        #expect(landscapeHost.fittingSize.height <= 720)

        let portraitHost = NSHostingView(
            rootView: TrashConfirmationOverlay(model: model, state: state).frame(width: 640, height: 960)
        )
        portraitHost.layoutSubtreeIfNeeded()
        #expect(portraitHost.fittingSize.width <= 640)
        #expect(portraitHost.fittingSize.height <= 960)

        for key in [
            "menu.moveToTrash", "menu.undoTrash", "settings.confirmBeforeTrash",
            "trash.confirm.title", "trash.confirm.message", "trash.confirm.remember",
            "trash.confirm.cancel", "trash.confirm.move",
            "error.trashOutsideRoot", "error.trashUnsupported", "error.trashPermissionDenied",
            "error.trashMissing", "error.trashFailed", "error.trashUndoCollision", "error.trashUndoFinder",
        ] {
            #expect(model.localized(key) != key)
        }
    }

    @MainActor
    @Test("Failed move to Trash re-requests purged thumbnail instead of leaving spinner state (O3)")
    func failedTrashMoveRecoversThumbnailState() async throws {
        let (dir, _) = try makeTempFolderWithImages(["one.png", "two.png"])
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let op = StubTrashOperator(trashResult: .failure(.permissionDenied))
        let model = MacViewerModel(context: ViewerAppContext(settingsStore: store, locationAccess: .direct), trashOperator: op)
        await model.openFolderAndWait(url: dir, persistBookmark: false)
        model.updateSettings(maxPixelMegapixels: 150, slideshowIntervalSeconds: 3.0, locale: .en, confirmBeforeTrash: false)

        let entry = try #require(model.session.currentEntry)
        model.thumbnailCoordinator.requestThumbnail(for: entry)
        #expect(model.thumbnailCoordinator.states[entry.id] == .loading)

        model.requestMoveToTrash()
        await model.waitForActiveFileCommand()
        #expect(model.session.entries.count == 2)
        #expect(model.diagnosticMessage == model.localized("error.trashPermissionDenied"))
        // After failure the thumbnail must be re-requested (not left nil/purged showing a stuck spinner).
        let stateAfterFailure = model.thumbnailCoordinator.states[entry.id]
        #expect(stateAfterFailure != nil)
        model.thumbnailCoordinator.cancelAll()
    }
}
