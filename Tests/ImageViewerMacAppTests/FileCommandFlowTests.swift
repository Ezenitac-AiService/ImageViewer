import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("018 Menu-bar file commands (T082, T083, contract C7)", .serialized)
@MainActor
struct FileCommandFlowTests {
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private struct Setup {
        let tree: SelectionFixtureBuilder.Tree
        let trash: FolderTrashOperator
        let finder: RevealRecorder
        let model: MacViewerModel
    }

    /// The current entry is `img001.png`; nothing is selected.
    private func setUp() async throws -> Setup {
        let tree = try SelectionFixtureBuilder.build()
        let trash = FolderTrashOperator(trash: tree.trash)
        let finder = RevealRecorder()
        finder.destination = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
        let model = await SelectionTestModel.make(tree: tree, trash: trash, clipboard: finder)
        try #require(model.session.currentEntry?.id == "img001.png")
        return Setup(tree: tree, trash: trash, finder: finder, model: model)
    }

    private func select(_ model: MacViewerModel, _ names: [String]) {
        model.browserSelection.clear()
        for item in model.browserItems where names.contains(item.name) { model.browserSelection.toggle(item.id) }
    }

    // MARK: T082 — commands act on the selection, never on an unselected current entry

    @Test("Move to Trash acts on the selected cards after one confirmation")
    func trash() async throws {
        let s = try await setUp()
        defer { s.tree.cleanUp() }
        select(s.model, ["img003.png", "img004.png", "img005.png"])
        await s.model.perform(.trash)
        #expect(s.model.trashConfirmation == nil)
        #expect(s.model.batchTrashConfirmation?.count == 3)
        await s.model.confirmBatchTrash()
        #expect(Set(s.trash.trashedNames) == ["img003.png", "img004.png", "img005.png"])
        #expect(exists(s.tree.images[0]))
    }

    @Test("Reveal and Copy File pass every selected file")
    func revealAndCopyFile() async throws {
        let s = try await setUp()
        defer { s.tree.cleanUp() }
        select(s.model, ["img003.png", "img004.png"])
        await s.model.perform(.reveal)
        await s.model.perform(.copyFile)
        #expect(s.finder.reveals.map { $0.map(\.lastPathComponent) } == [["img003.png", "img004.png"]])
        #expect(s.finder.copiedFiles.map(\.lastPathComponent) == ["img003.png", "img004.png"])
        #expect(!s.model.canPerform(.copyImage))
    }

    @Test("Move to… and Copy to… act on the selected cards")
    func moveAndCopy() async throws {
        let s = try await setUp()
        defer { s.tree.cleanUp() }
        let destination = try #require(s.finder.destination)
        select(s.model, ["img002.png"])
        await s.model.perform(.copy)
        select(s.model, ["img003.png", "img004.png"])
        await s.model.perform(.move)
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: destination.path)) == ["img002.png", "img003.png", "img004.png"])
        #expect(exists(s.tree.images[0]) && exists(s.tree.images[1]) && !exists(s.tree.images[2]))
    }

    @Test("Tags act on the selected cards")
    func tags() async throws {
        let s = try await setUp()
        defer { s.tree.cleanUp() }
        select(s.model, ["img003.png", "img004.png"])
        s.model.performTag(.red)
        #expect(await waitUntil { !s.model.batchRunner.isRunning })
        #expect(s.model.entryTags["img003.png"] == [.red] && s.model.entryTags["img004.png"] == [.red])
        #expect(s.model.entryTags["img001.png"] ?? [] == [])
    }

    @Test("Rename acts on the one selected image, keeps the open image, and ⌘Z restores the name")
    func rename() async throws {
        let s = try await setUp()
        defer { s.tree.cleanUp() }
        select(s.model, ["img003.png"])
        let original = try #require(s.model.session.entries.first { $0.id == "img003.png" })
        await s.model.perform(.rename)
        #expect(s.model.isRenamePresented)
        #expect(s.model.renameBaseNameInput == "img003")
        s.model.renameBaseNameInput = "renamed"
        await s.model.confirmRenameAsync()
        #expect(s.model.renameTarget == nil)
        #expect(exists(s.tree.folder.appendingPathComponent("renamed.png")))
        #expect(exists(s.tree.images[0]) && !exists(s.tree.images[2]))
        #expect(s.model.session.currentEntry?.id == "img001.png")
        #expect(s.model.browserSelection.ids == ["renamed.png"])
        await s.model.undoAndWait()
        #expect(exists(s.tree.images[2]))
        #expect(s.model.session.entries.first { $0.id == "img003.png" } == original)
        #expect(s.model.session.currentEntry?.id == "img001.png")
    }

    @Test("Rename is disabled with a reason for two or more items, a folder, or an archive")
    func renameDisabled() async throws {
        let s = try await setUp()
        defer { s.tree.cleanUp() }
        for (names, key) in [
            (["img002.png", "img003.png"], "menu.rename.disabled.multiple"),
            (["nested"], "menu.rename.disabled.container"),
            ([s.tree.cbz.lastPathComponent], "menu.rename.disabled.container"),
        ] {
            select(s.model, names)
            #expect(!s.model.canPerform(.rename))
            #expect(s.model.renameDisabledReason == s.model.localized(key))
            #expect(s.model.localized(key) != key)
            await s.model.perform(.rename)
            #expect(!s.model.isRenamePresented)
        }
        select(s.model, ["img002.png"])
        #expect(s.model.canPerform(.rename) && s.model.renameDisabledReason == nil)
    }

    @Test("Without a selection the highlighted card is the target; a filtered-out image never is")
    func highlightedCard() async throws {
        let s = try await setUp()
        defer { s.tree.cleanUp() }
        #expect(s.model.fileCommandTarget == .current)
        s.model.browserSelectedID = "img004.png"
        await s.model.perform(.trash)
        #expect(s.model.batchTrashConfirmation?.sampleNames == ["img004.png"])
        s.model.cancelBatchTrash()
        s.model.browserSelectedID = nil
        s.model.toggleTagFilter(.purple)
        #expect(!s.model.browserItems.contains { $0.id == "img001.png" })
        #expect(s.model.fileCommandTarget == .nothing)
        for command in FileCommand.allCases where command != .copyImage { #expect(!s.model.canPerform(command), "\(command)") }
    }

    @Test("In the single view the open image is the target, whatever is selected in the browser")
    func singleView() async throws {
        let s = try await setUp()
        defer { s.tree.cleanUp() }
        select(s.model, ["img003.png", "img004.png"])
        s.model.viewMode = .singleImage
        #expect(s.model.fileCommandTarget == .current)
        #expect(s.model.canPerform(.rename) && s.model.renameDisabledReason == nil)
        await s.model.perform(.trash)
        #expect(s.model.trashConfirmation?.url.lastPathComponent == "img001.png")
    }

    @Test("A renamed video stays a video, and a recursive entry keeps its folder in the ID")
    func relocatedEntry() {
        let entry = ImageEntry(id: "sub/a.mp4", url: URL(fileURLWithPath: "/r/sub/a.mp4"), detectedFormat: nil, fileSizeBytes: 7, mediaKind: .video)
        let renamed = entry.relocated(to: URL(fileURLWithPath: "/r/sub/b.mp4"))
        #expect(renamed.id == "sub/b.mp4")
        #expect(renamed.mediaKind == .video && renamed.fileSizeBytes == 7)
    }

    // MARK: T083 — nothing starts while an overlay is open

    enum Overlay: CaseIterable { case trash, batchTrash, password, rename, newFolder, batchProgress }

    private func open(_ overlay: Overlay, _ model: MacViewerModel) async {
        switch overlay {
        case .trash:
            model.requestMoveToTrash()
        case .batchTrash:
            await model.requestBatchTrash(Array(model.browserItems.suffix(2)))
        case .password:
            model.pendingEncryptedArchiveURL = URL(fileURLWithPath: "/tmp/locked.cbz")
        case .rename:
            model.requestRename()
        case .newFolder:
            model.requestNewFolderFromSelection(model.selectedBrowserItems)
        case .batchProgress:
            #expect(model.batchRunner.begin(.tag, total: 1))
        }
        #expect(model.isBrowserInputBlocked)
    }

    @Test("Every file command and its model method is refused while an overlay is open", arguments: Overlay.allCases)
    func blocked(by overlay: Overlay) async throws {
        let s = try await setUp()
        defer { s.tree.cleanUp() }
        let model = s.model
        // Something to undo, and a selection.
        await model.requestBatchTrash(model.browserItems.filter { $0.name == "img006.png" })
        await model.confirmBatchTrash()
        select(model, ["img002.png", "img003.png"])
        let items = model.selectedBrowserItems
        await open(overlay, model)

        let state = (model.trashConfirmation, model.batchTrashConfirmation, model.isRenamePresented, model.newFolderPrompt)
        for command in FileCommand.allCases {
            #expect(!model.canPerform(command), "\(command)")
            await model.perform(command)
        }
        #expect(!model.handleDeleteKey())
        model.performTag(.red)
        model.requestMoveToTrash()
        await model.requestBatchTrash(items)
        await model.undoLastActionAsync()
        model.requestRename()
        await model.moveCurrentToFolderAsync()
        await model.copyCurrentToFolderAsync()
        await model.moveItems(items)
        await model.copyItems(items)
        await model.toggleColorTagAsync(.red)
        model.toggleColorTag(.red, forItems: items)
        model.requestNewFolderFromSelection(items)

        #expect(state.0 == model.trashConfirmation)
        #expect(state.1 == model.batchTrashConfirmation)
        #expect(state.2 == model.isRenamePresented)
        #expect(state.3 == model.newFolderPrompt)
        #expect(s.trash.trashedNames == ["img006.png"])
        #expect(model.lastUndoableAction != nil)
        for url in s.tree.images.prefix(5) {
            #expect(exists(url))
            #expect(try SystemFinderTagOperator().readTagNames(at: url).isEmpty)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: #require(s.finder.destination).path).isEmpty)
    }

    @Test("⌘Z in a text field undoes typing there and never reaches the file Undo (T098)")
    func textFieldUndo() throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 60), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 60))
        view.allowsUndo = true
        window.contentView = view
        window.makeFirstResponder(view)
        view.insertText("abc", replacementRange: NSRange(location: 0, length: 0))
        func key(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                          context: nil, characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6))
        }
        #expect(try !TextFieldUndo.handle(key([]), firstResponder: view))
        #expect(try !TextFieldUndo.handle(key([.command, .shift]), firstResponder: view))
        #expect(try !TextFieldUndo.handle(key(.command), firstResponder: window))
        #expect(view.string == "abc")
        #expect(try TextFieldUndo.handle(key(.command), firstResponder: view))
        #expect(view.string.isEmpty)
        #expect(try TextFieldUndo.handle(key(.command), firstResponder: view))
    }

    @Test("With only text focus, ⌘⌫, Delete, and ⌘Z belong to the field; the other commands stay available")
    func textFocus() async throws {
        let s = try await setUp()
        defer { s.tree.cleanUp() }
        await s.model.requestBatchTrash(s.model.browserItems.filter { $0.name == "img006.png" })
        await s.model.confirmBatchTrash()
        select(s.model, ["img002.png"])
        s.model.isTextInputFocused = true
        #expect(!s.model.canPerform(.trash) && !s.model.canPerform(.undo) && !s.model.handleDeleteKey())
        for command in [FileCommand.reveal, .copyFile, .rename, .move, .copy, .tags] { #expect(s.model.canPerform(command), "\(command)") }
        s.model.isTextInputFocused = false
        #expect(s.model.canPerform(.trash) && s.model.canPerform(.undo))
    }

    @Test("View-mutating actions are blocked while any prompt is open (T151 F3)")
    func promptBlocksDropAndViewActions() async throws {
        let s = try await setUp()
        defer { s.tree.cleanUp() }
        let model = s.model
        let zoom = model.session.zoomScale
        let transform = model.session.transform
        let hud = model.session.isInfoHUDVisible
        let sidebar = model.session.isSidebarVisible
        let strip = model.settings.thumbnailStripMode
        let hdr = model.settings.hdrDisplayEnabled
        let untagged = model.tagFilter.includeUntagged
        model.tagFilter.selectedColors.insert(.red)
        let selectedColors = model.tagFilter.selectedColors

        model.pendingEncryptedArchiveURL = URL(fileURLWithPath: "/tmp/locked.cbz")
        #expect(model.hasOpenPrompt)

        model.zoomBy(factor: 2.0)
        #expect(model.session.zoomScale == zoom)
        model.actualSize()
        #expect(model.session.zoomScale == zoom)
        model.fitToWindow()
        #expect(model.session.zoomScale == zoom)
        model.rotateClockwise()
        model.rotateCounterClockwise()
        #expect(model.session.transform == transform)
        model.toggleInfoHUD()
        #expect(model.session.isInfoHUDVisible == hud)
        model.toggleSidebar()
        #expect(model.session.isSidebarVisible == sidebar)
        model.cycleThumbnailStripMode()
        #expect(model.settings.thumbnailStripMode == strip)
        model.toggleHDRDisplay()
        #expect(model.settings.hdrDisplayEnabled == hdr)
        model.toggleUntaggedFilter()
        #expect(model.tagFilter.includeUntagged == untagged)
        model.clearTagFilter()
        #expect(model.tagFilter.selectedColors == selectedColors)
        let prevDiagnostic = model.diagnosticMessage
        model.navigateSiblingFolder(direction: .next)
        #expect(model.diagnosticMessage == prevDiagnostic)
    }

    @Test("ArchivePasswordOverlay truncates multi-byte UTF-8 on a valid character boundary (T151 F5)")
    func archivePasswordTruncationPreservesUTF8() {
        let emoji = "🔑"  // 4 UTF-8 bytes
        let input = String(repeating: emoji, count: (ZipArchiveReader.maxPasswordBytes / 4) + 5)
        let truncated = ArchivePasswordOverlay.truncatedPassword(input)
        #expect(!truncated.isEmpty)
        #expect(truncated.utf8.count <= ZipArchiveReader.maxPasswordBytes)
        #expect(truncated.allSatisfy { $0 == "🔑" })

        let boundary = "a" + String(repeating: "가", count: 10)  // 1 + 30 = 31 bytes
        let cut = ArchivePasswordOverlay.truncatedPassword(boundary, maxUTF8Bytes: 5)
        #expect(cut == "a가")
        #expect(cut.utf8.count == 4)
    }
}

@Suite("018 Stale URL values (T097)")
struct StaleURLValueTests {
    @Test("Tags written after the folder was listed are not overwritten")
    func staleTags() throws {
        let root = try GalleryFixtureBuilder.makeTempRoot("iv-018-stale")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("a.png")
        try Data(count: 4).write(to: file)
        let listed = try #require(try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.tagNamesKey, .isSymbolicLinkKey]).first)
        _ = try listed.resourceValues(forKeys: [.tagNamesKey, .isSymbolicLinkKey])
        try SystemFinderTagOperator().writeTagNames(["Mine"], at: URL(fileURLWithPath: file.path))
        #expect(try SystemFinderTagOperator().readTagNames(at: listed) == ["Mine"])

        try FileManager.default.moveItem(at: file, to: root.appendingPathComponent("b.png"))
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: root.appendingPathComponent("b.png"))
        #expect(throws: ViewerError.symlinkRejected) { try PathGuard.rejectSymlink(at: listed) }
    }
}
