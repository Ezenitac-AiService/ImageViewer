import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("018 Batch actions flow (T045, contract C7)", .serialized)
@MainActor
struct BatchActionFlowTests {
    private func select(_ model: MacViewerModel, _ names: [String]) -> [BrowserItem] {
        model.browserSelection.clear()
        for item in model.browserItems where names.contains(item.name) { model.browserSelection.toggle(item.id) }
        return model.selectedBrowserItems
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    @Test("Batch Trash: one confirmation with the count and three names; one ⌘Z restores all")
    func batchTrash() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let trash = FolderTrashOperator(trash: tree.trash)
        let model = await SelectionTestModel.make(tree: tree, trash: trash)
        let items = select(model, ["img001.png", "img002.png", "img003.png", "img004.png"])
        await model.requestBatchTrash(items)
        let confirmation = try #require(model.batchTrashConfirmation)
        #expect(confirmation.count == 4)
        #expect(confirmation.sampleNames.count == 3)
        #expect(model.shortcutContext.hasBlockingFocus)
        await model.confirmBatchTrash()
        #expect(trash.trashedNames.count == 4)
        for url in tree.images.prefix(4) { #expect(!exists(url)) }
        #expect(model.session.entries.count == 2)
        guard case .batch(let records)? = model.lastUndoableAction else {
            Issue.record("expected a batch record")
            return
        }
        #expect(records.count == 4)
        await model.undoAndWait()
        for url in tree.images { #expect(exists(url)) }
        #expect(model.session.entries.count == 6)
        #expect(model.session.entries.map(\.id) == tree.images.map(\.lastPathComponent))
        #expect(model.lastUndoableAction == nil)
    }

    @Test("Confirmation rule: n ≥ 2 always confirms; n = 1 follows confirmBeforeTrash")
    func confirmationRule() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let trash = FolderTrashOperator(trash: tree.trash)
        let model = await SelectionTestModel.make(tree: tree, trash: trash)
        model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels,
                             slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds,
                             locale: model.settings.locale, confirmBeforeTrash: false)
        await model.requestBatchTrash(select(model, ["img001.png", "img002.png"]))
        #expect(model.batchTrashConfirmation != nil)
        model.cancelBatchTrash()
        #expect(trash.trashedNames.isEmpty)
        await model.requestBatchTrash(select(model, ["img005.png"]))
        #expect(model.batchTrashConfirmation == nil)
        #expect(trash.trashedNames == ["img005.png"])
        if case .trash? = model.lastUndoableAction {} else { Issue.record("single item keeps the 015 record") }
    }

    @Test("Single-file mode: Move to Trash from the card follows the 015 single-file rules (T087)")
    func singleFileTrash() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let trash = FolderTrashOperator(trash: tree.trash)
        let model = await SelectionTestModel.make(tree: tree, trash: trash)
        model.openSingleFile(url: tree.images[0], acquireSecurityScope: false)
        model.viewMode = .browser
        let card = try #require(model.browserItems.first)
        await model.requestBatchTrash([card])
        #expect(model.trashConfirmation?.url.lastPathComponent == "img001.png")
        #expect(model.diagnosticMessage != model.localized("error.archiveReadOnly"))
        await model.confirmMoveToTrashAsync()
        #expect(trash.trashedNames == ["img001.png"])
        #expect(!exists(tree.images[0]))
        #expect(model.lastTrashedRecord?.isSingleFileMode == true)
    }

    @Test("Batch Move is one Undo step; batch Copy is not undoable")
    func moveAndCopy() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let destination = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        await model.moveItems(select(model, ["img001.png", "img002.png"]), to: destination)
        #expect(exists(destination.appendingPathComponent("img001.png")))
        #expect(!exists(tree.images[0]))
        await model.undoAndWait()
        #expect(exists(tree.images[0]))
        #expect(exists(tree.images[1]))
        #expect(!exists(destination.appendingPathComponent("img001.png")))

        await model.copyItems(select(model, ["img003.png", "img004.png"]), to: destination)
        #expect(exists(destination.appendingPathComponent("img003.png")))
        #expect(exists(tree.images[2]))
        #expect(model.lastUndoableAction == nil)
    }

    @Test("Color tags apply to every selected item")
    func tags() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        let items = select(model, ["img001.png", "img002.png"])
        await model.tagAndWait(.green, items)
        for item in items { #expect(model.entryTags[item.id]?.contains(.green) == true) }
        #expect(model.lastUndoableAction == nil)
    }

    @Test("Inside a .cbz every mutating action is disabled; Show Info stays available")
    func archiveReadOnly() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let trash = FolderTrashOperator(trash: tree.trash)
        let model = await SelectionTestModel.make(tree: tree, trash: trash)
        let book = try #require(model.browserItems.first { $0.name == "book.cbz" })
        await model.openBrowserItem(book)
        #expect(model.isArchiveSession)
        model.viewMode = .browser
        let pages = model.browserItems
        #expect(!pages.isEmpty)
        #expect(!model.isSelectionMutable)
        await model.requestBatchTrash(pages)
        #expect(model.batchTrashConfirmation == nil)
        #expect(trash.trashedNames.isEmpty)
        #expect(model.groupValidation(for: pages) == .disabled(.insideArchive))
        model.showInfo(for: pages)
        #expect(model.selectionInfo?.archiveCompressedBytes != nil)
        model.closeSelectionInfo()
    }

    @Test("No permanent-delete command exists in menus or key bindings (FR-018)")
    func noPermanentDelete() throws {
        let appDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ImageViewerMacApp")
        let enumerator = try #require(FileManager.default.enumerator(at: appDir, includingPropertiesForKeys: nil))
        for case let url as URL in enumerator where ["swift", "strings"].contains(url.pathExtension) {
            let text = try String(contentsOf: url, encoding: .utf8).lowercased()
            #expect(!text.contains("deleteimmediately"), "\(url.lastPathComponent)")
            #expect(!text.contains("permanentdelete"), "\(url.lastPathComponent)")
            #expect(!text.contains("delete immediately"), "\(url.lastPathComponent)")
            #expect(!text.contains("[.shift, .command]) // delete"), "\(url.lastPathComponent)")
        }
        let app = try String(contentsOf: appDir.appendingPathComponent("App/ViewerCommands.swift"), encoding: .utf8)
        #expect(!app.contains(".keyboardShortcut(.delete, modifiers: [.shift"))
        #expect(!app.contains(".keyboardShortcut(.delete, modifiers: [.command, .option"))
    }

    @Test("Selection clears on filter and container changes; ⌘A respects the filter")
    func selectionLifecycle() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        #expect(model.selectAllBrowserItems())
        #expect(model.browserSelection.count == model.browserItems.count)
        #expect(model.browserSelectionLabel != nil)
        model.filterText = "img00"
        #expect(model.browserSelection.isEmpty)
        #expect(model.selectAllBrowserItems())
        #expect(model.browserSelection.count == 6)
        model.isTextInputFocused = true
        model.browserSelection.clear()
        #expect(!model.selectAllBrowserItems())
        model.isTextInputFocused = false
        let first = try #require(model.browserItems.first)
        await model.browserClick(first, command: true, shift: false)
        let fourth = model.browserItems[3]
        await model.browserClick(fourth, command: false, shift: true)
        #expect(model.browserSelection.count == 4)
        #expect(model.clearBrowserSelection())
        #expect(model.browserSelection.isEmpty)
        #expect(model.selectAllBrowserItems())
        model.setBrowserSort(key: .name, ascending: false)
        #expect(model.browserSelection.isEmpty)
    }
}
