import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("018 New Folder from Selection flow (T044, contract C8)", .serialized)
@MainActor
struct GroupIntoFolderFlowTests {
    private func select(_ model: MacViewerModel, _ names: [String]) -> [BrowserItem] {
        let items = model.browserItems.filter { names.contains($0.name) }
        for item in items { model.browserSelection.toggle(item.id) }
        return model.selectedBrowserItems
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    @Test("Success moves N files; ⌘Z restores them and trashes the empty folder")
    func successAndUndo() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let trash = FolderTrashOperator(trash: tree.trash)
        let model = await SelectionTestModel.make(tree: tree, trash: trash)
        let items = select(model, ["img001.png", "img002.png", "img003.png"])
        #expect(items.count == 3)
        #expect(model.groupValidation(for: items) == .ok)
        model.requestNewFolderFromSelection(items)
        #expect(model.newFolderPrompt?.name == model.localized("group.defaultName"))
        #expect(model.shortcutContext.isNewFolderPromptOverlay)
        model.newFolderPrompt?.name = "Trip"
        let folder = try #require(await model.confirmNewFolder())
        #expect(folder.lastPathComponent == "Trip")
        for i in 1...3 {
            #expect(exists(folder.appendingPathComponent(String(format: "img%03d.png", i))))
            #expect(!exists(tree.images[i - 1]))
        }
        guard case .groupIntoFolder(_, let moves)? = model.lastUndoableAction else {
            Issue.record("expected a groupIntoFolder record")
            return
        }
        #expect(moves.count == 3)
        #expect(model.session.entries.count == 3)

        await model.undoAndWait()
        for url in tree.images.prefix(3) { #expect(exists(url)) }
        #expect(!exists(folder))
        #expect(trash.trashedNames == ["Trip"])
        #expect(model.lastUndoableAction == nil)
        #expect(model.session.entries.map(\.id) == tree.images.map(\.lastPathComponent))
    }

    @Test("A failure at item k rolls back to zero displaced files and trashes the folder")
    func failureRollsBack() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let trash = FolderTrashOperator(trash: tree.trash)
        let organizer = FailingFileOrganizer(failingNames: ["img003.png"])
        let model = await SelectionTestModel.make(tree: tree, organizer: organizer, trash: trash)
        model.requestNewFolderFromSelection(select(model, ["img001.png", "img002.png", "img003.png", "img004.png"]))
        model.newFolderPrompt?.name = "Broken"
        let result = await model.confirmNewFolder()
        #expect(result == nil)
        for url in tree.images { #expect(exists(url)) }
        #expect(!exists(tree.folder.appendingPathComponent("Broken")))
        #expect(trash.trashedNames == ["Broken"])
        #expect(model.lastUndoableAction == nil)
        #expect(model.diagnosticMessage?.contains("img003.png") == true)
    }

    @Test("Undo never trashes a folder that is no longer empty, and never overwrites")
    func nonEmptyFolderStays() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let trash = FolderTrashOperator(trash: tree.trash)
        let model = await SelectionTestModel.make(tree: tree, trash: trash)
        model.requestNewFolderFromSelection(select(model, ["img001.png", "img002.png"]))
        model.newFolderPrompt?.name = "Keep"
        let folder = try #require(await model.confirmNewFolder())
        try GalleryFixtureBuilder.writeImage("extra.png", in: folder)
        // Someone re-created img002.png at its original path: Undo must not overwrite it.
        try Data("new".utf8).write(to: tree.images[1])
        await model.undoAndWait()
        #expect(exists(folder))
        #expect(exists(folder.appendingPathComponent("extra.png")))
        #expect(exists(folder.appendingPathComponent("img002.png")))
        #expect(try Data(contentsOf: tree.images[1]) == Data("new".utf8))
        #expect(exists(tree.images[0]))
        #expect(trash.trashedNames.isEmpty)
        #expect(model.lastUndoableAction == nil)
        #expect(model.diagnosticMessage?.contains("img002.png") == true)
    }

    @Test("A colliding folder name is refused without touching any file")
    func collisionRefused() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        model.requestNewFolderFromSelection(select(model, ["img001.png"]))
        model.newFolderPrompt?.name = "nested"
        #expect(await model.confirmNewFolder() == nil)
        #expect(model.newFolderPrompt?.error != nil)
        #expect(exists(tree.images[0]))
        model.newFolderPrompt?.name = "../escape"
        #expect(await model.confirmNewFolder() == nil)
        #expect(model.newFolderPrompt?.error != nil)
    }

    @Test("Disabled for folders, symlinks, archives, and read-only locations")
    func disabledReasons() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        let folderItem = try #require(model.browserItems.first { $0.name == "nested" })
        let image = try #require(model.browserItems.first { $0.name == "img001.png" })
        #expect(model.groupValidation(for: [image, folderItem]) == .disabled(.containsFolderOrArchive))
        #expect(model.groupValidation(for: []) == .disabled(.empty))
        // A listed file replaced by a symlink is caught before anything moves (checked off the main actor).
        model.requestNewFolderFromSelection([image])
        try FileManager.default.moveItem(at: tree.images[0], to: tree.root.appendingPathComponent("away.png"))
        try FileManager.default.createSymbolicLink(at: tree.images[0], withDestinationURL: tree.images[1])
        #expect(await model.confirmNewFolder() == nil)
        #expect(model.newFolderPrompt?.error == model.groupDisabledReasonText(.symlink))
        #expect(!exists(tree.folder.appendingPathComponent(model.localized("group.defaultName"))))
    }

    @Test("No source path permanently deletes user content (Constitution VII)")
    func noRemoveItem() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let enumerator = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            for line in text.split(separator: "\n") {
                let code = line.split(separator: "//", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
                if code.contains("removeItem(") || code.contains("unlink(") {
                    offenders.append("\(url.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))")
                }
            }
        }
        #expect(offenders.isEmpty, "\(offenders)")
    }
}
