import AppKit
import Foundation
import SwiftUI
import Testing
import os
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// File operations run off the main actor (T070), so test hooks hop to it.
private func onMain(_ body: @MainActor @Sendable () -> Void) {
    if Thread.isMainThread { MainActor.assumeIsolated(body) } else { DispatchQueue.main.sync { MainActor.assumeIsolated(body) } }
}

/// Lock-protected values recorded by `@Sendable` closures.
private final class Recorder<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Value] = []
    func append(_ value: Value) { lock.lock(); storage.append(value); lock.unlock() }
    var values: [Value] { lock.lock(); defer { lock.unlock() }; return storage }
}

/// A Trash operator that cancels the model's batch while trashing a chosen file.
private final class CancellingTrash: TrashFileOperator, @unchecked Sendable {
    let inner: FolderTrashOperator
    let cancelOn: String
    weak var model: MacViewerModel?

    init(inner: FolderTrashOperator, cancelOn: String) {
        self.inner = inner
        self.cancelOn = cancelOn
    }

    func moveToTrash(at url: URL) throws -> URL {
        let result = try inner.moveToTrash(at: url)
        if url.lastPathComponent == cancelOn { onMain { [self] in model?.batchRunner.cancel() } }
        return result
    }

    func restoreFromTrash(at trashedURL: URL, to originalURL: URL) throws {
        try inner.restoreFromTrash(at: trashedURL, to: originalURL)
    }
}

/// An organizer that cancels the model's batch while moving or copying a chosen file.
private final class CancellingOrganizer: FileOrganizing, @unchecked Sendable {
    let base = SystemFileOrganizer()
    let cancelOn: String
    weak var model: MacViewerModel?

    init(cancelOn: String) { self.cancelOn = cancelOn }

    private func hook(_ url: URL) {
        if url.lastPathComponent == cancelOn { onMain { [self] in model?.batchRunner.cancel() } }
    }

    func renameItem(at sourceURL: URL, to destinationURL: URL) throws { try base.renameItem(at: sourceURL, to: destinationURL) }
    func moveItem(at sourceURL: URL, to destinationURL: URL) throws {
        try base.moveItem(at: sourceURL, to: destinationURL)
        hook(sourceURL)
    }
    func copyItem(at sourceURL: URL, to destinationURL: URL) throws {
        try base.copyItem(at: sourceURL, to: destinationURL)
        hook(sourceURL)
    }
}

@Suite("018 BatchOperationRunner (T066, FR-015a)", .serialized)
@MainActor
struct BatchOperationRunnerFlowTests {
    private func select(_ model: MacViewerModel, _ names: [String]) -> [BrowserItem] {
        model.browserSelection.clear()
        for item in model.browserItems where names.contains(item.name) { model.browserSelection.toggle(item.id) }
        return model.selectedBrowserItems
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private let four = ["img001.png", "img002.png", "img003.png", "img004.png"]

    @Test("Progress is published only after 1 s")
    func progressDelay() async {
        let clock = ManualClock()
        let runner = BatchOperationRunner(clock: clock)
        let visibility = Recorder<Bool>()
        let outcome = await runner.run(
            kind: .copy, items: Array(0..<5), name: { "\($0)" },
            perform: { i -> Int in
                onMain { visibility.append(runner.isProgressVisible) }
                clock.advance(by: .milliseconds(400))
                return i
            },
            rollback: { _ in }
        )
        // Each item takes 0.4 s on the clock: 0.4, 0.8, 1.2 (> 1 s) after the third item.
        #expect(visibility.values == [false, false, false, true, true])
        if case .completed(let done) = outcome { #expect(done == [0, 1, 2, 3, 4]) } else { Issue.record("not completed") }
        #expect(!runner.isProgressVisible)
        #expect(runner.state == .completed)
    }

    @Test("One slow item: progress and Cancel work while it is still running (T070)")
    func slowItem() async {
        let runner = BatchOperationRunner(progressDelay: .milliseconds(50))
        let release = DispatchSemaphore(value: 0)
        let rolledBack = Recorder<Int>()
        let batch = Task {
            await runner.run(
                kind: .copy, items: [0, 1], name: { "\($0)" },
                perform: { i -> Int in
                    release.wait()
                    return i
                },
                rollback: { rolledBack.append($0) }
            )
        }
        #expect(await waitUntil { runner.isProgressVisible })
        #expect(runner.progress?.done == 0)
        #expect(runner.progress?.total == 2)
        runner.cancel()
        #expect(runner.state == .cancelling)
        release.signal()
        if case .rolledBack(let name, _) = await batch.value { #expect(name == nil) } else { Issue.record("not rolled back") }
        #expect(rolledBack.values == [0])
        #expect(!runner.isProgressVisible)
    }

    @Test("A rollback step that fails stops and reports both errors")
    func rollbackFailureStops() async {
        let runner = BatchOperationRunner(clock: ManualClock())
        let rolledBack = Recorder<Int>()
        let outcome = await runner.run(
            kind: .move, items: Array(0..<5), name: { "item\($0)" },
            perform: { i -> Int in
                if i == 3 { throw FileOrganizationError.permissionDenied }
                return i
            },
            rollback: { i in
                if i == 1 { throw FileOrganizationError.nameCollision }
                rolledBack.append(i)
            }
        )
        guard case .rollbackFailed(let errors) = outcome else {
            Issue.record("expected rollbackFailed")
            return
        }
        #expect(errors.count == 2)
        #expect(errors[0] == BatchFailure(itemName: "item3", error: FileOrganizationError.permissionDenied))
        #expect(errors[1] == BatchFailure(itemName: "item1", error: FileOrganizationError.nameCollision))
        #expect(rolledBack.values == [2])
    }

    @Test("Cancel at item k rolls back batch Trash; no Undo record is stored")
    func cancelTrash() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let trash = CancellingTrash(inner: FolderTrashOperator(trash: tree.trash), cancelOn: "img003.png")
        let model = await SelectionTestModel.make(tree: tree, trash: trash)
        trash.model = model
        await model.requestBatchTrash(select(model, four))
        await model.confirmBatchTrash()
        for url in tree.images { #expect(exists(url)) }
        #expect(model.lastUndoableAction == nil)
        #expect(model.session.entries.count == 6)
        #expect(model.batchRunner.state == .rolledBack)
    }

    @Test("Cancel at item k rolls back batch Move and batch Copy")
    func cancelMoveAndCopy() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let destination = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
        let trash = FolderTrashOperator(trash: tree.trash)
        let organizer = CancellingOrganizer(cancelOn: "img002.png")
        let model = await SelectionTestModel.make(tree: tree, organizer: organizer, trash: trash)
        organizer.model = model
        await model.moveItems(select(model, four), to: destination)
        for url in tree.images { #expect(exists(url)) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        #expect(model.lastUndoableAction == nil)

        await model.copyItems(select(model, four), to: destination)
        for url in tree.images { #expect(exists(url)) }
        // The copies already created went to the (fake) Trash; nothing was deleted.
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        #expect(Set(trash.trashedNames) == ["img001.png", "img002.png"])
        #expect(model.lastUndoableAction == nil)
    }

    @Test("Cancel at item k rolls back New Folder from Selection")
    func cancelGroup() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let trash = FolderTrashOperator(trash: tree.trash)
        let organizer = CancellingOrganizer(cancelOn: "img003.png")
        let model = await SelectionTestModel.make(tree: tree, organizer: organizer, trash: trash)
        organizer.model = model
        model.requestNewFolderFromSelection(select(model, four))
        model.newFolderPrompt?.name = "Grouped"
        #expect(await model.confirmNewFolder() == nil)
        for url in tree.images { #expect(exists(url)) }
        #expect(!exists(tree.folder.appendingPathComponent("Grouped")))
        #expect(trash.trashedNames == ["Grouped"])
        #expect(model.lastUndoableAction == nil)
    }

    @Test("A failing group rollback stops, reports both errors, and deletes nothing")
    func groupRollbackFailure() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let trash = FolderTrashOperator(trash: tree.trash)
        let organizer = FailingFileOrganizer(failingNames: ["img003.png"], failRollbackNames: ["img002.png"])
        let model = await SelectionTestModel.make(tree: tree, organizer: organizer, trash: trash)
        model.requestNewFolderFromSelection(select(model, four))
        model.newFolderPrompt?.name = "Grouped"
        #expect(await model.confirmNewFolder() == nil)
        let folder = tree.folder.appendingPathComponent("Grouped")
        #expect(exists(folder.appendingPathComponent("img001.png")))
        #expect(exists(folder.appendingPathComponent("img002.png")))
        #expect(exists(tree.images[2]))
        #expect(trash.trashedNames.isEmpty)
        if case .rollbackFailed(let errors) = model.batchRunner.state { #expect(errors.map(\.itemName) == ["img003.png", "img002.png"]) }
        else { Issue.record("expected rollbackFailed state") }
        try expectLocalizedFailure(model, names: ["img003.png", "img002.png"])
    }

    @Test("Partial Undo restores the rest, names the failures, and clears the slot")
    func partialUndo() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let trash = FolderTrashOperator(trash: tree.trash)
        let model = await SelectionTestModel.make(tree: tree, trash: trash)
        await model.requestBatchTrash(select(model, ["img001.png", "img002.png", "img003.png"]))
        await model.confirmBatchTrash()
        // "Empty part of the Trash": the fake Trash item for img002 disappears.
        let trashed = try FileManager.default.contentsOfDirectory(at: tree.trash, includingPropertiesForKeys: nil)
        let gone = try #require(trashed.first { $0.lastPathComponent.hasSuffix("img002.png") })
        try FileManager.default.removeItem(at: gone)
        await model.undoAndWait()
        #expect(exists(tree.images[0]))
        #expect(!exists(tree.images[1]))
        #expect(exists(tree.images[2]))
        #expect(model.lastUndoableAction == nil)
        let message = try #require(model.diagnosticMessage)
        #expect(message.contains("1"))
        #expect(message.contains("img002.png"))
        #expect(model.session.entries.count == 5)
    }

    // MARK: T084, T096 — real file errors midway (Constitution VII)

    @Test("Batch Trash that fails midway restores every file and names the failing one")
    func trashFailsMidway() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let before = try snapshot(tree.folder)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: tree.images[2].path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: tree.images[2].path) }
        let trash = FolderTrashOperator(trash: tree.trash)
        let model = await SelectionTestModel.make(tree: tree, trash: trash)
        await model.requestBatchTrash(select(model, four))
        await model.confirmBatchTrash()
        #expect(trash.trashedNames == ["img001.png", "img002.png"])
        #expect(try snapshot(tree.folder) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: tree.trash.path).isEmpty)
        #expect(model.session.entries.count == 6)
        #expect(model.lastUndoableAction == nil)
        #expect(model.diagnosticMessage?.contains("img003.png") == true)
    }

    @Test("Batch Move that fails midway moves every file back and names the failing one")
    func moveFailsMidway() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let destination = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
        let before = try snapshot(tree.folder)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: tree.images[2].path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: tree.images[2].path) }
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        await model.moveItems(select(model, four), to: destination)
        #expect(try snapshot(tree.folder) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        #expect(model.session.entries.count == 6)
        #expect(model.lastUndoableAction == nil)
        #expect(model.diagnosticMessage?.contains("img003.png") == true)
    }

    /// `img001.png` copies, then `nested` fails on a file that cannot be read.
    private func failingCopy(trashFails: Bool) async throws -> (SelectionFixtureBuilder.Tree, URL, FolderTrashOperator, MacViewerModel) {
        let tree = try SelectionFixtureBuilder.build()
        let destination = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
        let secret = tree.nested.appendingPathComponent("deep/b.bin")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: secret.path)
        let trash = FolderTrashOperator(trash: tree.trash)
        if trashFails { trash.failOn("nested") }
        let model = await SelectionTestModel.make(tree: tree, trash: trash)
        // Folders come first in the visible order, so pass the order this test needs.
        let items = ["img001.png", "nested"].compactMap { name in model.browserItems.first { $0.name == name } }
        await model.copyItems(items, to: destination)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: secret.path)
        return (tree, destination, trash, model)
    }

    @Test("A folder copy that fails midway leaves nothing behind, and a retry works")
    func copyFailsMidway() async throws {
        let (tree, destination, trash, model) = try await failingCopy(trashFails: false)
        defer { tree.cleanUp() }
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        #expect(Set(trash.trashedNames) == ["img001.png", "nested"])
        #expect(exists(tree.nested.appendingPathComponent("deep/c.bin")))
        #expect(model.diagnosticMessage?.contains("nested") == true)
        await model.copyItems(select(model, ["nested"]), to: destination)
        #expect(exists(destination.appendingPathComponent("nested/deep/b.bin")))
    }

    @Test("When the partial copy cannot be cleaned up, the batch stops and reports both errors")
    func copyCleanupFails() async throws {
        let (tree, destination, trash, model) = try await failingCopy(trashFails: true)
        defer { tree.cleanUp() }
        #expect(exists(destination.appendingPathComponent("nested")))
        #expect(!trash.trashedNames.contains("nested"))
        if case .rollbackFailed(let errors) = model.batchRunner.state { #expect(errors.count == 2) }
        else { Issue.record("expected rollbackFailed, got \(model.batchRunner.state)") }
        try expectLocalizedFailure(model, names: ["nested"])
    }

    @Test("A name already taken at the destination is never treated as a partial copy")
    func copyCollisionKeepsExisting() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let destination = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
        let existing = destination.appendingPathComponent("img001.png")
        try Data("mine".utf8).write(to: existing)
        let trash = FolderTrashOperator(trash: tree.trash)
        let model = await SelectionTestModel.make(tree: tree, trash: trash)
        await model.copyItems(select(model, ["img001.png"]), to: destination)
        #expect(try Data(contentsOf: existing) == Data("mine".utf8))
        #expect(trash.trashedNames.isEmpty)
    }

    /// Relative path → bytes of every regular file under `folder`.
    private func snapshot(_ folder: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
            if let data = try? Data(contentsOf: folder.appendingPathComponent(path)) { result[path] = data }
        }
        return result
    }

    // MARK: T102 (FR-021)

    /// The message names every item and explains it in the user's language, without Swift case names.
    private func expectLocalizedFailure(_ model: MacViewerModel, names: [String]) throws {
        let message = try #require(model.diagnosticMessage)
        for name in names { #expect(message.contains(name), "\(message)") }
        let reason = model.localized("error.trashPermissionDenied").trimmingCharacters(in: CharacterSet(charactersIn: "."))
        #expect(message.contains(reason), "\(message)")
        for raw in ["permissionDenied", "nameCollision", "undoCollision", "failed;"] { #expect(!message.contains(raw), "\(message)") }
    }

    @Test("Copying the current file: a failed cleanup is explained in the user's language too", arguments: [AppLocale.ko, .en])
    func singleCopyCleanupMessage(locale: AppLocale) async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let destination = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
        let trash = FolderTrashOperator(trash: tree.trash)
        trash.failOn("img001.png")
        let model = await SelectionTestModel.make(tree: tree, organizer: PartialCopyOrganizer(), trash: trash)
        model.updateGallerySettings { $0.locale = locale }
        await model.copyCurrentToFolderAsync(destinationFolderURL: destination)
        try expectLocalizedFailure(model, names: ["img001.png"])
    }

    // MARK: T101 — rollback progress

    @Test("A rollback shows its own progress after 1 s, without Cancel", arguments: [true, false])
    func rollbackProgress(cancelled: Bool) async {
        let clock = ManualClock()
        let runner = BatchOperationRunner(clock: clock)
        let seen = Recorder<String>()
        let heights = Recorder<CGFloat>()
        let outcome = await runner.run(
            kind: .move, items: Array(0..<4), name: { "item\($0)" },
            perform: { i -> Int in
                if i == 3 {
                    clock.advance(by: .seconds(2))
                    if cancelled { onMain { runner.cancel() } } else { throw FileOrganizationError.permissionDenied }
                }
                return i
            },
            rollback: { _ in
                onMain {
                    let progress = runner.rollbackProgress
                    seen.append("\(runner.isProgressVisible) \(progress?.done ?? -1)/\(progress?.total ?? -1) \(runner.canCancel)")
                    let overlay = NSHostingView(rootView: BatchProgressOverlay(runner: runner, localize: { $0 }))
                    overlay.layoutSubtreeIfNeeded()
                    heights.append(overlay.fittingSize.height)
                }
            }
        )
        guard case .rolledBack = outcome else { Issue.record("not rolled back"); return }
        let total = cancelled ? 4 : 3
        #expect(seen.values == (0..<total).map { "true \($0)/\(total) false" })
        #expect(heights.values.allSatisfy { $0 > 50 }, "\(heights.values)")
        #expect(runner.rollbackProgress == nil)
        #expect(!runner.isProgressVisible)
    }

    // MARK: T099 — quitting during an operation

    @Test("Quitting mid-batch rolls everything back before the app quits")
    func quitRollsBack() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let destination = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
        let organizer = BlockingOrganizer()
        let model = await SelectionTestModel.make(tree: tree, organizer: organizer, trash: FolderTrashOperator(trash: tree.trash))
        let delegate = ImageViewerAppDelegate()
        delegate.sessions = { [model] }
        var replies: [Bool] = []
        delegate.replyToTerminate = { replies.append($0) }
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateNow)

        let batch = Task { await model.copyItems(select(model, four), to: destination) }
        #expect(await waitUntil { model.batchRunner.isRunning })
        organizer.release.signal()
        #expect(await waitUntil { model.batchRunner.progress?.done == 1 })
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
        #expect(replies.isEmpty)
        organizer.release.signal()
        #expect(await waitUntil { !replies.isEmpty })
        #expect(replies == [true])
        await batch.value
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        for url in tree.images { #expect(exists(url)) }
    }

    @Test("Quitting during Undo lets it finish first")
    func quitWaitsForUndo() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let trash = SlowRestoreTrash(inner: FolderTrashOperator(trash: tree.trash))
        let model = await SelectionTestModel.make(tree: tree, trash: trash)
        await model.requestBatchTrash(select(model, ["img001.png", "img002.png"]))
        await model.confirmBatchTrash()
        model.undoLastAction()
        let delegate = ImageViewerAppDelegate()
        delegate.sessions = { [model] }
        var replies: [Bool] = []
        delegate.replyToTerminate = { replies.append($0) }
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
        trash.release.signal()
        trash.release.signal()
        #expect(await waitUntil { !replies.isEmpty })
        #expect(replies == [true])
        for url in tree.images { #expect(exists(url)) }
    }

    @Test("When the rollback fails, the app stays open and shows the message")
    func quitStaysOpenAfterFailedRollback() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let destination = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
        let organizer = BlockingOrganizer()
        let trash = FolderTrashOperator(trash: tree.trash)
        trash.failOn("img001.png")
        let model = await SelectionTestModel.make(tree: tree, organizer: organizer, trash: trash)
        let delegate = ImageViewerAppDelegate()
        delegate.sessions = { [model] }
        var replies: [Bool] = []
        delegate.replyToTerminate = { replies.append($0) }
        let batch = Task { await model.copyItems(select(model, four), to: destination) }
        // Before the first file starts there is nothing to roll back, and quitting is right.
        #expect(await waitUntil { organizer.hasStarted })
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
        organizer.release.signal()
        #expect(await waitUntil { !replies.isEmpty })
        await batch.value
        #expect(replies == [false])
        #expect(model.diagnosticMessage?.contains("img001.png") == true)
    }

    // MARK: T105 — a setting changed mid-batch

    @Test("A recursive-subfolders change during a batch reaches the list when the batch ends")
    func recursiveChangeIsDeferred() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        try GalleryFixtureBuilder.writeImage("inner.png", in: tree.nested)
        let destination = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
        let organizer = BlockingOrganizer(blocksMoves: true)
        let model = await SelectionTestModel.make(tree: tree, organizer: organizer, trash: FolderTrashOperator(trash: tree.trash))
        let batch = Task { await model.moveItems(select(model, ["img001.png"]), to: destination) }
        #expect(await waitUntil { model.batchRunner.isRunning })
        func setRecursive(_ value: Bool) {
            model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels,
                                 slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds,
                                 locale: model.settings.locale, recursiveSubfoldersEnabled: value)
        }
        setRecursive(true)
        #expect(model.settings.recursiveSubfoldersEnabled)
        #expect(!model.isRecursiveEffective)
        #expect(model.browserItems.contains { $0.name == "nested" })
        organizer.release.signal()
        await batch.value
        #expect(model.isRecursiveEffective)
        #expect(await waitUntil { model.session.entries.contains { $0.url.lastPathComponent == "inner.png" } })
        // The finished batch keeps its Undo.
        organizer.release.signal()  // Undo moves the file back through the same organizer.
        await model.undoAndWait()
        #expect(exists(tree.images[0]))
        #expect(model.session.entries.contains { $0.url.lastPathComponent == "img001.png" })
    }

    // MARK: T081 (FR-015b)

    @Test("Undo shows progress after 1 s without Cancel, and blocks other file actions until it is done")
    func undoProgress() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let trash = SlowRestoreTrash(inner: FolderTrashOperator(trash: tree.trash))
        let model = await SelectionTestModel.make(tree: tree, trash: trash)
        await model.requestBatchTrash(select(model, ["img001.png", "img002.png"]))
        await model.confirmBatchTrash()
        model.undoLastAction()
        #expect(model.batchRunner.isRunning)
        #expect(!model.batchRunner.isProgressVisible)
        #expect(await waitUntil { model.batchRunner.isProgressVisible })
        #expect(model.batchRunner.kind == .undo)
        #expect(!model.batchRunner.canCancel)
        model.batchRunner.cancel()
        #expect(model.batchRunner.progress?.total == 2)
        // A second Undo, a tag, and a move are refused.
        model.undoLastAction()
        model.toggleColorTag(.red, forItems: model.browserItems)
        await model.moveItems(model.browserItems, to: tree.root)
        #expect(model.batchRunner.kind == .undo)
        #expect(exists(tree.images[2]))
        trash.release.signal()
        trash.release.signal()
        #expect(await waitUntil { !model.batchRunner.isRunning })
        for url in tree.images { #expect(exists(url)) }
        #expect(model.lastUndoableAction == nil)
        #expect(!model.batchRunner.isProgressVisible)
        #expect(model.entryTags.isEmpty)
    }

    @Test("Tagging keeps going past a file it cannot tag and reports it")
    func tagFailureContinues() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        let items = select(model, ["img001.png", "img002.png", "img003.png"])
        try FileManager.default.moveItem(at: tree.images[1], to: tree.root.appendingPathComponent("gone.png"))
        await model.tagAndWait(.blue, items)
        #expect(model.entryTags["img001.png"] == [.blue])
        #expect(model.entryTags["img002.png"] == nil)
        #expect(model.entryTags["img003.png"] == [.blue])
        #expect(model.diagnosticMessage == model.localized("error.tagFailed"))
    }

    // MARK: 028 T014 (FR-006, FR-007, FR-008)

    @Test("028 T014: Batch timeout ends with timedOutUnverified, clears Undo slot, and never deletes files")
    func batchTimeoutUnverifiedClearsUndo() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let executor = FileCommandExecutor(timeout: .milliseconds(80))
        let runner = BatchOperationRunner(fileCommandExecutor: executor)
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        model.setUndoableAction(.rename(entryID: "img001.png", originalURL: tree.images[0], renamedURL: tree.images[0]))
        let outcome = await runner.run(
            kind: .move,
            items: [tree.images[0]],
            volumeKey: VolumeLockKey(mountPath: "/Volumes/Silent", fsID: nil),
            name: { $0.lastPathComponent },
            perform: { _ in gate.wait() },
            rollback: { _ in }
        )
        guard case .timedOutUnverified = outcome else {
            Issue.record("Expected timedOutUnverified, got \(outcome)")
            return
        }
        #expect(runner.state == .timedOutUnverified)
        #expect(exists(tree.images[0]))  // never unlinked on timeout
        model.reportBatch(outcome)
        #expect(model.diagnosticMessage == model.localized("fileCommand.timedOutUnverified"))
    }

    @Test("028 T014: Rollback timeout ends with rollbackUnverified and reports honest warning")
    func rollbackTimeoutUnverified() async throws {
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let executor = FileCommandExecutor(timeout: .milliseconds(80))
        let runner = BatchOperationRunner(fileCommandExecutor: executor)
        let callCount = OSAllocatedUnfairLock(initialState: 0)
        let outcome = await runner.run(
            kind: .move,
            items: ["a.png", "b.png"],
            volumeKey: VolumeLockKey(mountPath: "/Volumes/Silent", fsID: nil),
            name: { $0 },
            perform: { item in
                let idx = callCount.withLock { n -> Int in n += 1; return n }
                if idx == 2 { throw FileOrganizationError.failed }
                return item
            },
            rollback: { (_: String) in gate.wait() }
        )
        guard case .rollbackUnverified = outcome else {
            Issue.record("Expected rollbackUnverified, got \(outcome)")
            return
        }
        #expect(runner.state == .rollbackUnverified)
    }

    @Test("028 T014: Single-item timeout clears Undo slot and never touches the original file")
    func singleItemTimeoutClearsUndo() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let executor = FileCommandExecutor(timeout: .milliseconds(80))
        let settingsURL = tree.root.appendingPathComponent("settings.json")
        let context = ViewerAppContext(
            settingsStore: SettingsStore(fileURL: settingsURL),
            locationAccess: .direct,
            fileCommandExecutor: executor
        )
        let model = MacViewerModel(
            context: context,
            trashOperator: FolderTrashOperator(trash: tree.trash),
            fileOrganizer: BlockingFileOrganizer(gate: gate)
        )
        #expect(await model.openFolderAndWait(url: tree.images[0].deletingLastPathComponent(), persistBookmark: false))
        let entry = try #require(model.session.entries.first)
        model.setUndoableAction(.rename(entryID: entry.id, originalURL: entry.url, renamedURL: entry.url))
        model.requestRename(entry)
        model.renameBaseNameInput = "renamed"
        await model.confirmRenameAsync()
        #expect(model.lastUndoableAction == nil)
        #expect(model.diagnosticMessage == model.localized("fileCommand.timedOutUnverified"))
        #expect(exists(entry.url))
    }

    @Test("028 T014: Negative mount-table cases (nil/disconnected) fail closed to unknownFallback")
    func negativeMountCasesFailClosed() {
        let nilTable = MountedVolumes(provider: { nil })
        #expect(VolumeLockKey.resolve(for: URL(fileURLWithPath: "/Volumes/Missing/a.png"), in: nilTable) == .unknownFallback)
        let mounted = MountedVolume(mountPath: "/Volumes/Ext", fsID: VolumeFSID(val0: 7, val1: 9), isLocal: false)
        let disconnected = MountedVolumes(provider: { [mounted] })
        disconnected.refresh()
        #expect(VolumeLockKey.resolve(for: URL(fileURLWithPath: "/Volumes/Ext/a.png"), in: nilTable) == .unknownFallback)
    }
}

private final class BlockingFileOrganizer: FileOrganizing, @unchecked Sendable {
    let gate: DispatchSemaphore
    init(gate: DispatchSemaphore) { self.gate = gate }
    func renameItem(at sourceURL: URL, to destinationURL: URL) throws { gate.wait() }
    func moveItem(at sourceURL: URL, to destinationURL: URL) throws { gate.wait() }
    func copyItem(at sourceURL: URL, to destinationURL: URL) throws { gate.wait() }
}

/// A copy that leaves a partial file behind and then fails.
struct PartialCopyOrganizer: FileOrganizing {
    func renameItem(at sourceURL: URL, to destinationURL: URL) throws {}
    func moveItem(at sourceURL: URL, to destinationURL: URL) throws {}
    func copyItem(at sourceURL: URL, to destinationURL: URL) throws {
        try Data([1]).write(to: destinationURL)
        throw FileOrganizationError.permissionDenied
    }
}

/// Restores wait until `release` is signalled (a slow Undo).
private final class SlowRestoreTrash: TrashFileOperator, @unchecked Sendable {
    let inner: FolderTrashOperator
    let release = DispatchSemaphore(value: 0)
    init(inner: FolderTrashOperator) { self.inner = inner }
    func moveToTrash(at url: URL) throws -> URL { try inner.moveToTrash(at: url) }
    func restoreFromTrash(at trashedURL: URL, to originalURL: URL) throws {
        release.wait()
        try inner.restoreFromTrash(at: trashedURL, to: originalURL)
    }
}
