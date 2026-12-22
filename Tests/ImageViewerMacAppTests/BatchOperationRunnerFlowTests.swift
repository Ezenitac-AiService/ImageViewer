import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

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
        if url.lastPathComponent == cancelOn { MainActor.assumeIsolated { model?.batchRunner.cancel() } }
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
        if url.lastPathComponent == cancelOn { MainActor.assumeIsolated { model?.batchRunner.cancel() } }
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
        clock.stepPerRead = .milliseconds(400)
        let runner = BatchOperationRunner(clock: clock)
        var visibility: [Bool] = []
        let outcome = await runner.run(
            kind: .copy, items: Array(0..<5), name: { "\($0)" },
            perform: { i -> Int in
                visibility.append(runner.isProgressVisible)
                return i
            },
            rollback: { _ in }
        )
        // Reads advance 0.4 s each from the start read: 0.4, 0.8, 1.2 (> 1 s) after the third item.
        #expect(visibility == [false, false, false, true, true])
        if case .completed(let done) = outcome { #expect(done == [0, 1, 2, 3, 4]) } else { Issue.record("not completed") }
        #expect(!runner.isProgressVisible)
        #expect(runner.state == .completed)
    }

    @Test("A rollback step that fails stops and reports both errors")
    func rollbackFailureStops() async {
        let runner = BatchOperationRunner(clock: ManualClock())
        var rolledBack: [Int] = []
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
        #expect(errors[0].contains("item3"))
        #expect(rolledBack == [2])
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
        if case .rollbackFailed(let errors) = model.batchRunner.state { #expect(errors.count == 2) }
        else { Issue.record("expected rollbackFailed state") }
        #expect(model.diagnosticMessage?.contains("img003.png") == true)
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
        model.undoLastAction()
        #expect(exists(tree.images[0]))
        #expect(!exists(tree.images[1]))
        #expect(exists(tree.images[2]))
        #expect(model.lastUndoableAction == nil)
        let message = try #require(model.diagnosticMessage)
        #expect(message.contains("1"))
        #expect(message.contains("img002.png"))
        #expect(model.session.entries.count == 5)
    }
}
