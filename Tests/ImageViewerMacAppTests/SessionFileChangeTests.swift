import AppKit
import Foundation
import os
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T018 (contract C4, FR-004, FR-005, SC-010).
@Suite("019 File changes across windows (T018)", .serialized)
@MainActor
struct SessionFileChangeTests {
    private func onDisk(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".png") }.sorted()
    }

    // MARK: Lists

    @Test("Trash, Rename, Move, Copy, and Undo reach the other window; its image and zoom stay")
    func listsFollow() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        two.selectEntry(at: 3)
        two.zoomBy(factor: 2)
        let zoom = two.session.transform

        await one.requestBatchTrash(one.items("img001.png", "img002.png"))
        await one.confirmBatchTrash()
        #expect(two.entryNames == ["img003.png", "img004.png", "img005.png", "img006.png"])
        #expect(two.session.currentEntry?.id == "img004.png")
        #expect(two.session.transform == zoom)
        await one.undoAndWait()
        #expect(await waitUntil { two.entryNames == SessionFixture.names })
        #expect(two.session.currentEntry?.id == "img004.png")
        #expect(two.session.transform == zoom)

        one.selectEntry(at: 3)
        one.requestRename()
        one.renameBaseNameInput = "renamed"
        one.confirmRename()
        #expect(two.session.currentEntry?.id == "renamed.png")
        #expect(two.session.transform == zoom)
        await one.undoAndWait()
        #expect(two.session.currentEntry?.id == "img004.png")

        one.viewMode = .singleImage
        one.moveCurrentToFolder(destinationFolderURL: f.nested)
        #expect(!two.entryNames.contains("img004.png"))
        #expect(two.session.currentEntry?.id == "img005.png")
        await one.undoAndWait()
        #expect(await waitUntil { two.entryNames == SessionFixture.names })

        let three = await f.session(showing: f.nested)
        one.copyCurrentToFolder(destinationFolderURL: f.nested)
        #expect(await waitUntil { three.entryNames.count == 2 })
        #expect(try three.entryNames == onDisk(f.nested))
    }

    @Test("A new or trashed folder changes the other window's cards; tags follow too")
    func cardsFollow() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        one.requestNewFolderFromSelection(one.items("img001.png", "img002.png"))
        one.newFolderPrompt?.name = "group"
        #expect(await one.confirmNewFolder() != nil)
        #expect(await waitUntil { two.browserItems.contains { $0.name == "group" } })
        #expect(two.entryNames == ["img003.png", "img004.png", "img005.png", "img006.png"])
        let revision = two.folderTreeRevision
        await one.requestBatchTrash(one.items("nested"))
        await one.confirmBatchTrash()
        #expect(await waitUntil { !two.browserItems.contains { $0.name == "nested" } })
        #expect(two.folderTreeRevision > revision)
        one.toggleColorTag(.red, forItems: one.items("img003.png", "img004.png"))
        #expect(await waitUntil { two.entryTags["img003.png"]?.contains(.red) == true })
        #expect(await waitUntil { one.fileCommandBlockedReason == nil && one.context.fileLock.owner == nil })
        one.toggleColorTag(.red, forItems: one.items("group", "book.cbz"))
        #expect(await waitUntil { two.items("group", "book.cbz").allSatisfy { $0.tags.contains(.red) } })
    }

    @Test("⌘Z undoes only the last operation of its own window")
    func undoIsPerWindow() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        let three = await f.session(showing: f.a)
        await one.requestBatchTrash(one.items("img001.png"))
        await one.confirmBatchTrash()
        two.selectEntry(at: 2)
        two.requestRename()
        two.renameBaseNameInput = "two"
        two.confirmRename()
        #expect(!three.canPerform(.undo))
        three.undoLastAction()
        await one.undoAndWait()
        #expect(await waitUntil { one.entryNames.contains("img001.png") })
        #expect(try onDisk(f.a).contains("two.png"))
        #expect(two.canPerform(.undo) && !one.canPerform(.undo))
    }

    @Test("Other windows cannot change files during an operation, but can browse")
    func blockedElsewhere() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let organizer = BlockingOrganizer()
        let one = await f.session(showing: f.a, organizer: organizer)
        let two = await f.session(showing: f.b)
        two.browserSelection.toggle("img002.png")
        #expect(two.canPerform(.trash) && two.fileCommandBlockedReason == nil)
        let copy = Task { await one.copyItems(one.items("img001.png"), to: dest) }
        #expect(await waitUntil { organizer.hasStarted })
        for command in [FileCommand.trash, .undo, .rename, .move, .copy, .tags] { #expect(!two.canPerform(command)) }
        #expect(two.canPerform(.reveal) && two.canPerform(.copyFile))
        #expect(two.fileCommandBlockedReason == two.localized("batch.busyElsewhere"))
        #expect(one.fileCommandBlockedReason == nil)
        await two.moveItems(two.items("img002.png"), to: dest)
        two.requestNewFolderFromSelection(two.items("img002.png"))
        #expect(two.newFolderPrompt == nil)
        #expect(try onDisk(f.b) == SessionFixture.names)
        two.selectEntry(at: 4)
        #expect(two.session.currentEntry?.id == "img005.png")
        organizer.release.signal()
        await copy.value
        #expect(two.canPerform(.trash) && two.fileCommandBlockedReason == nil)
    }

    @Test("A failure at any item leaves both lists equal to the disk", arguments: SessionFixture.names, [false, true])
    func injectedFailure(name: String, rollbackFails: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let organizer = FailingFileOrganizer(failingNames: [name], failRollbackNames: rollbackFails ? ["img001.png"] : [])
        let one = await f.session(showing: f.a, organizer: organizer)
        let two = await f.session(showing: f.a)
        await one.moveItems(one.browserItems.filter { $0.entry != nil }, to: dest)
        let left = try onDisk(f.a)
        #expect(await waitUntil { two.entryNames.sorted() == left })
        #expect(one.entryNames.sorted() == left)
        #expect(try (left + onDisk(dest)).sorted() == SessionFixture.names)
    }

    // MARK: Trash confirmation

    @Test("Items that changed behind a confirmation lead to a new question, or close it")
    func confirmationChecksAgain() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        await one.requestBatchTrash(one.items("img001.png", "img002.png", "img003.png"))
        await two.requestBatchTrash(two.items("img002.png"))
        await two.confirmBatchTrash()
        await one.confirmBatchTrash()
        #expect(one.batchTrashConfirmation?.itemIDs == ["img001.png", "img003.png"])
        #expect(f.trash.trashedNames == ["img002.png"])
        await one.confirmBatchTrash()
        #expect(f.trash.trashedNames == ["img002.png", "img001.png", "img003.png"])

        one.viewMode = .singleImage
        one.requestMoveToTrash()
        let target = try #require(one.trashConfirmation?.url.lastPathComponent)
        await two.requestBatchTrash(two.items(target))
        await two.confirmBatchTrash()
        one.confirmMoveToTrash()
        #expect(one.trashConfirmation == nil)
        #expect(f.trash.trashedNames.filter { $0 == target }.count == 1)
        #expect(one.fileActionMessage != nil)
    }

    // MARK: Prompts that belong to a file (T084, T091)

    enum Elsewhere: CaseIterable, Sendable { case trashed, moved, renamed }

    @Test("A Rename prompt stays with its file when another window changes it (T084)",
          arguments: Elsewhere.allCases, [true, false])
    func renamePromptKeepsItsFile(change: Elsewhere, fromCard: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        if fromCard {
            two.requestRename(try #require(two.items("img003.png").first?.entry))
        } else {
            two.viewMode = .singleImage
            two.selectEntry(at: 2)
            two.requestRename()
        }
        #expect(two.isRenamePresented && two.renameBaseNameInput == "img003")
        two.renameBaseNameInput = "typed"
        let others = SessionFixture.names.filter { $0 != "img003.png" }

        switch change {
        case .trashed:
            await one.requestBatchTrash(one.items("img003.png"))
            await one.confirmBatchTrash()
        case .moved:
            await one.moveItems(one.items("img003.png"), to: dest)
        case .renamed:
            one.requestRename(try #require(one.items("img003.png").first?.entry))
            one.renameBaseNameInput = "elsewhere"
            one.confirmRename()
            #expect(two.isRenamePresented && two.renameBaseNameInput == "typed")
            #expect(two.renameTarget?.url.lastPathComponent == "elsewhere.png")
            two.confirmRename()
            #expect(!two.isRenamePresented)
            #expect(try onDisk(f.a) == (others + ["typed.png"]).sorted())
            #expect(two.entryNames.sorted() == (others + ["typed.png"]).sorted())
            return
        }
        #expect(!two.isRenamePresented)
        #expect(two.diagnosticMessage == two.localized("error.trashMissing"))
        two.confirmRename()
        #expect(try onDisk(f.a) == others)
        #expect(two.entryNames == others)
    }

    enum FilePrompt: CaseIterable, Sendable { case trashOne, trashSeveral, newFolder, rename }
    enum Opening: CaseIterable, Sendable { case folder, archive, archiveInReading, damagedArchive, image, video, sameFolder, missingFolder }

    /// Opens a prompt about `img001.png` (and `img002.png`).
    private func ask(_ prompt: FilePrompt, in model: MacViewerModel) async throws {
        switch prompt {
        case .trashOne:
            model.selectEntry(at: try #require(model.entryNames.firstIndex(of: "img001.png")))
            model.requestMoveToTrash()
            #expect(model.trashConfirmation != nil)
        case .trashSeveral:
            await model.requestBatchTrash(model.items("img001.png", "img002.png"))
            #expect(model.batchTrashConfirmation != nil)
        case .newFolder:
            model.requestNewFolderFromSelection(model.items("img001.png", "img002.png"))
            #expect(model.newFolderPrompt != nil)
            model.newFolderPrompt?.name = "group"
        case .rename:
            model.requestRename(try #require(model.items("img001.png").first?.entry))
            model.renameBaseNameInput = "typed"
            #expect(model.isRenamePresented)
        }
    }

    private func confirm(_ prompt: FilePrompt, in model: MacViewerModel) async {
        switch prompt {
        case .trashOne: model.confirmMoveToTrash()
        case .trashSeveral: await model.confirmBatchTrash()
        case .newFolder: await model.confirmNewFolder()
        case .rename: model.confirmRename()
        }
    }

    private func hasPrompt(_ model: MacViewerModel) -> Bool {
        model.isTrashConfirmationPresented || model.newFolderPrompt != nil || model.isRenamePresented
    }

    @Test("Opening anything closes the prompt, and no file of either folder changes (T092)",
          arguments: FilePrompt.allCases, Opening.allCases)
    func openingClosesPrompts(prompt: FilePrompt, opening: Opening) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let clip = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: f.b)
        let damaged = f.b.appendingPathComponent("damaged.zip")
        try Data("not an archive".utf8).write(to: damaged)
        let model = await f.session(showing: f.a)
        try await ask(prompt, in: model)
        switch opening {
        case .folder: #expect(model.handleDroppedURLs([f.b]))
        case .archive:
            await model.loadArchive(url: f.archive, acquireSecurityScope: false, authorizedRoot: nil)
            #expect(model.isArchiveSession)
        case .archiveInReading: #expect(model.handleDroppedURLs([f.archive]))
        case .damagedArchive:
            await model.loadArchive(url: damaged, acquireSecurityScope: false, authorizedRoot: nil)
            #expect(!model.isArchiveSession)
        case .image: #expect(model.handleDroppedURLs([f.b.appendingPathComponent("img001.png")]))
        case .video: #expect(model.handleDroppedURLs([clip]))
        case .sameFolder: model.openSelectedURL(f.a, acquireSecurityScope: false)
        case .missingFolder: model.openFolder(url: f.root.appendingPathComponent("none"), persistBookmark: false)
        }
        #expect(!hasPrompt(model))
        await confirm(prompt, in: model)
        #expect(try onDisk(f.a) == SessionFixture.names && onDisk(f.b) == SessionFixture.names)
        #expect(f.trash.trashedNames.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: f.b.appendingPathComponent("group").path))
        if opening == .archiveInReading { #expect(await waitUntil { model.isArchiveSession }) }
    }

    @Test("A prompt opened while an archive is read closes when the archive appears (T092)", arguments: FilePrompt.allCases)
    func promptDuringReading(prompt: FilePrompt) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        let reading = Task { await model.loadArchive(url: f.archive, acquireSecurityScope: false, authorizedRoot: nil) }
        await Task.yield()
        if !model.isArchiveSession { try await ask(prompt, in: model) }
        await reading.value
        #expect(model.isArchiveSession && !hasPrompt(model))
        #expect(try onDisk(f.a) == SessionFixture.names)
    }

    @Test("Opening a video discards the Undo step, as opening anything else does (T093)")
    func videoDiscardsUndo() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let clip = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: f.b)
        let model = await f.session(showing: f.a)
        await model.requestBatchTrash(model.items("img001.png"))
        await model.confirmBatchTrash()
        #expect(model.canPerform(.undo))
        model.openSelectedURL(clip, acquireSecurityScope: false)
        #expect(!model.canPerform(.undo))
        await model.undoAndWait()
        #expect(model.entryNames == ["clip.mp4"])
        #expect(!(try onDisk(f.a).contains("img001.png")))
    }

    @Test("Confirming Trash for a file that went away elsewhere says that it is missing (T095)", arguments: Elsewhere.allCases)
    func confirmedFileIsMissing(change: Elsewhere) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        try await ask(.trashOne, in: one)
        try await changeElsewhere(change, "img001.png", in: two, to: GalleryFixtureBuilder.makeFolder("dest", in: f.root))
        let before = f.trash.trashedNames
        one.confirmMoveToTrash()
        #expect(one.diagnosticMessage == one.localized("error.trashMissing"))
        #expect(f.trash.trashedNames == before)
    }

    @Test("A symlink and a file outside the folder keep their own message (T095)", arguments: [true, false])
    func confirmedFileIsOutside(symlink: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        try await ask(.trashOne, in: model)
        let url = f.a.appendingPathComponent("img001.png")
        if symlink {
            try FileManager.default.moveItem(at: url, to: f.root.appendingPathComponent("kept.png"))
            try FileManager.default.createSymbolicLink(at: url, withDestinationURL: f.root.appendingPathComponent("none.png"))
        } else {
            let outside = f.b.appendingPathComponent("img001.png")
            model.promptFiles = WatchedFiles([outside])
            model.trashConfirmation = TrashConfirmationState(entryID: "img001.png", url: outside)
        }
        model.confirmMoveToTrash()
        #expect(model.diagnosticMessage == model.localized("error.trashOutsideRoot"))
        #expect(f.trash.trashedNames.isEmpty)
    }

    /// Trashes, moves, or renames (to `elsewhere`) one file of the folder that `model` shows.
    private func changeElsewhere(_ change: Elsewhere, _ name: String, in model: MacViewerModel, to dest: URL) async throws {
        let items = model.browserItems.filter { $0.name == name }
        #expect(items.count == 1)
        switch change {
        case .trashed:
            await model.requestBatchTrash(items)
            await model.confirmBatchTrash()
        case .moved: await model.moveItems(items, to: dest)
        case .renamed: try rename(name, to: "elsewhere", in: model)
        }
    }

    private func rename(_ name: String, to base: String, in model: MacViewerModel) throws {
        model.requestRename(try #require(model.browserItems.first { $0.name == name }?.entry))
        model.renameBaseNameInput = base
        model.confirmRename()
        #expect(!model.isRenamePresented, "\(model.renameError ?? "")")
    }

    @Test("The password prompt closes with its archive and asks again after Undo (T091)", arguments: [true, false])
    func passwordPromptFollowsArchive(alone: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let locked = try GalleryFixtureBuilder.writeArchive("locked.cbz", in: f.a, data: GalleryFixtureBuilder.imageZip(encrypted: true))
        let one = await f.session(showing: f.a)
        let two: MacViewerModel
        if alone {
            two = f.session()
            two.openSelectedURL(locked, acquireSecurityScope: false)
        } else {
            two = await f.session(showing: f.a)
            await two.openContainer(try #require(ContainerLocation.archive(locked, authorizedRoot: f.a)), origin: .user)
        }
        #expect(await waitUntil { two.isArchivePasswordPresented })
        two.archivePasswordInput = "typed"
        await one.requestBatchTrash(one.items("locked.cbz"))
        await one.confirmBatchTrash()
        #expect(two.missingLocation?.name == "locked.cbz")
        #expect(!two.isArchivePasswordPresented && two.archivePasswordInput.isEmpty)
        await one.undoAndWait()
        #expect(await waitUntil { two.missingLocation == nil && two.isArchivePasswordPresented })

        two.submitArchivePassword("secret")
        #expect(two.activeArchivePassword != nil)
        await one.requestBatchTrash(one.items("locked.cbz"))
        await one.confirmBatchTrash()
        #expect(two.missingLocation != nil && two.activeArchivePassword == nil)
    }

    // MARK: Another file with the same name (T099, T100)

    /// Folder `A` with a different content in every image.
    private func distinctFiles() throws -> SessionFixture {
        let f = try SessionFixture.build()
        for name in SessionFixture.names {
            let url = f.a.appendingPathComponent(name)
            try (Data(contentsOf: url) + Data(name.utf8)).write(to: url)
        }
        return f
    }

    private func data(_ name: String, in folder: URL) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(name)) }

    @Test("A confirmation never acts on a file that took the name of its file (T099)",
          arguments: [FilePrompt.trashOne, .trashSeveral, .newFolder], Elsewhere.allCases)
    func confirmationKeepsItsFiles(prompt: FilePrompt, change: Elsewhere) async throws {
        let f = try distinctFiles()
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        let stranger = try data("img003.png", in: f.a)
        #expect(try stranger != data("img001.png", in: f.a))
        try await ask(prompt, in: one)
        try await changeElsewhere(change, "img001.png", in: two, to: dest)
        try rename("img003.png", to: "img001", in: two)
        #expect(one.entryNames.contains("img001.png"))
        await confirm(prompt, in: one)
        #expect(try data("img001.png", in: f.a) == stranger)
        #expect(try onDisk(f.a).contains("img002.png"))
        if prompt == .trashSeveral {
            #expect(one.batchTrashConfirmation?.itemIDs == ["img002.png"])
        } else {
            #expect(!hasPrompt(one))
            #expect(one.diagnosticMessage == one.localized("error.trashMissing"))
        }
    }

    @Test("A file that Undo brought back is the same file for the prompt (T099)",
          arguments: [FilePrompt.trashOne, .trashSeveral, .newFolder], Elsewhere.allCases)
    func confirmationAfterUndo(prompt: FilePrompt, change: Elsewhere) async throws {
        let f = try distinctFiles()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        try await ask(prompt, in: one)
        try await changeElsewhere(change, "img001.png", in: two, to: GalleryFixtureBuilder.makeFolder("dest", in: f.root))
        await two.undoAndWait()
        #expect(await waitUntil { one.entryNames.contains("img001.png") })
        await confirm(prompt, in: one)
        #expect(!hasPrompt(one))
        #expect(try !onDisk(f.a).contains("img001.png"))
        #expect(try onDisk(f.a).contains("img002.png") == (prompt == .trashOne))
    }

    @Test("Undo in a third window can put a different file there; the prompt leaves it alone (T099)",
          arguments: [FilePrompt.trashOne, .trashSeveral, .newFolder])
    func confirmationAndThirdWindow(prompt: FilePrompt) async throws {
        let f = try distinctFiles()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        let three = await f.session(showing: f.a)
        let first = try data("img001.png", in: f.a)
        try await changeElsewhere(.trashed, "img001.png", in: three, to: f.b)
        try rename("img003.png", to: "img001", in: two)
        try await ask(prompt, in: one)
        try await changeElsewhere(.trashed, "img001.png", in: two, to: f.b)
        await three.undoAndWait()
        #expect(await waitUntil { one.entryNames.contains("img001.png") })
        await confirm(prompt, in: one)
        #expect(try data("img001.png", in: f.a) == first)
        #expect(try onDisk(f.a).contains("img002.png"))
    }

    @Test("A file displaced by a failed rollback elsewhere is gone for the prompt (T099)",
          arguments: [FilePrompt.trashOne, .trashSeveral, .newFolder])
    func confirmationAndFailedRollback(prompt: FilePrompt) async throws {
        let f = try distinctFiles()
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a, organizer: FailingFileOrganizer(failingNames: ["img004.png"], failRollbackNames: ["img001.png"]))
        let stranger = try data("img003.png", in: f.a)
        try await ask(prompt, in: one)
        await two.moveItems(two.items("img001.png", "img004.png"), to: dest)
        #expect(try onDisk(dest) == ["img001.png"])
        try rename("img003.png", to: "img001", in: two)
        await confirm(prompt, in: one)
        #expect(try data("img001.png", in: f.a) == stranger)
        #expect(try onDisk(f.a).contains("img002.png"))
    }

    @Test("A confirmation kept by mistake after another folder opened moves nothing (T092)")
    func staleConfirmation() async throws {
        let f = try distinctFiles()
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        try await ask(.trashSeveral, in: model)
        let stale = model.batchTrashConfirmation
        model.openFolder(url: f.b, persistBookmark: false)
        model.batchTrashConfirmation = stale
        await model.confirmBatchTrash()
        #expect(try onDisk(f.b) == SessionFixture.names && onDisk(f.a) == SessionFixture.names)
    }

    enum Step: CaseIterable, Sendable { case rename, moveOne, moveSeveral, newFolder }

    /// Runs an operation on `img001.png` (and `img002.png`); returns the folder and name of the first file now.
    private func perform(_ step: Step, in model: MacViewerModel, _ f: SessionFixture) async throws -> (folder: URL, name: String) {
        switch step {
        case .rename:
            try rename("img001.png", to: "typed", in: model)
            return (f.a, "typed.png")
        case .moveOne:
            await model.moveItems(model.items("img001.png"), to: f.nested)
            return (f.nested, "img001.png")
        case .moveSeveral:
            await model.moveItems(model.items("img001.png", "img002.png"), to: f.nested)
            return (f.nested, "img001.png")
        case .newFolder:
            model.requestNewFolderFromSelection(model.items("img001.png", "img002.png"))
            model.newFolderPrompt?.name = "group"
            return (try #require(await model.confirmNewFolder()), "img001.png")
        }
    }

    @Test("⌘Z leaves a file alone that took the name of its file, and restores the others (T100)", arguments: Step.allCases, Elsewhere.allCases)
    func undoKeepsItsFiles(step: Step, change: Elsewhere) async throws {
        let f = try distinctFiles()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let place = try await perform(step, in: one, f)
        let extra = try GalleryFixtureBuilder.writeImage("extra.png", in: place.folder)
        let stranger = Data("another file".utf8) + (try Data(contentsOf: extra))
        try stranger.write(to: extra)
        let two = await f.session(showing: place.folder)
        try await changeElsewhere(change, place.name, in: two, to: GalleryFixtureBuilder.makeFolder("dest", in: f.root))
        try rename("extra.png", to: String(place.name.dropLast(4)), in: two)
        await one.undoAndWait()
        #expect(try data(place.name, in: place.folder) == stranger)
        #expect(try !onDisk(f.a).contains("img001.png"))
        #expect(try onDisk(f.a).contains("img002.png"))
        #expect(one.diagnosticMessage != nil)
        let isSingle = step == .rename || step == .moveOne
        #expect(one.canPerform(.undo) == isSingle)
        if isSingle { #expect(one.diagnosticMessage == one.localized("error.trashMissing")) }
        else { #expect(one.diagnosticMessage?.contains("img001.png") == true) }
    }

    @Test("⌘Z works again after its file came back (T100)", arguments: Step.allCases, Elsewhere.allCases)
    func undoAfterReturn(step: Step, change: Elsewhere) async throws {
        let f = try distinctFiles()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let place = try await perform(step, in: one, f)
        let two = await f.session(showing: place.folder)
        try await changeElsewhere(change, place.name, in: two, to: GalleryFixtureBuilder.makeFolder("dest", in: f.root))
        if step == .rename {
            await one.undoAndWait()
            #expect(one.canPerform(.undo) && one.diagnosticMessage == one.localized("error.trashMissing"))
        }
        await two.undoAndWait()
        await one.undoAndWait()
        #expect(try onDisk(f.a) == SessionFixture.names)
        #expect(!one.canPerform(.undo))
    }

    @Test("⌘Z leaves a different file alone that Undo in a third window put there (T100)")
    func undoAndThirdWindow() async throws {
        let f = try distinctFiles()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        let three = await f.session(showing: f.a)
        let first = try data("img001.png", in: f.a)
        try await changeElsewhere(.trashed, "img001.png", in: three, to: f.b)
        try rename("img002.png", to: "img001", in: one)
        try await changeElsewhere(.trashed, "img001.png", in: two, to: f.b)
        await three.undoAndWait()
        await one.undoAndWait()
        #expect(try data("img001.png", in: f.a) == first)
        #expect(try !onDisk(f.a).contains("img002.png"))
        #expect(one.diagnosticMessage == one.localized("error.trashMissing"))
    }

    @Test("⌘Z of New Folder leaves another empty folder with that name alone (T100)", arguments: [Elsewhere.trashed, .moved])
    func undoAndAnotherFolder(change: Elsewhere) async throws {
        let f = try distinctFiles()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        _ = try await perform(.newFolder, in: one, f)
        #expect(await waitUntil { two.items("group").count == 1 })
        try await changeElsewhere(change, "group", in: two, to: GalleryFixtureBuilder.makeFolder("dest", in: f.root))
        try GalleryFixtureBuilder.makeFolder("group", in: f.a)
        await one.undoAndWait()
        #expect(FileManager.default.fileExists(atPath: f.a.appendingPathComponent("group").path))
        #expect(f.trash.trashedNames == (change == .trashed ? ["group"] : []))
        #expect(one.diagnosticMessage != nil)
    }

    @Test("A failed rollback of the window itself takes the file from its earlier Undo step (T100)", arguments: [true, false])
    func undoAfterOwnFailedRollback(onlyWindow: Bool) async throws {
        let f = try distinctFiles()
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let one = await f.session(showing: f.a, organizer: FailingFileOrganizer(failingNames: ["img004.png"], failRollbackNames: ["typed.png"]))
        let two = onlyWindow ? nil : await f.session(showing: f.a)
        try rename("img001.png", to: "typed", in: one)
        await one.moveItems(one.items("typed.png", "img004.png"), to: dest)
        #expect(try onDisk(dest) == ["typed.png"])
        let stranger = try data("img003.png", in: f.a)
        if let two {
            try rename("img003.png", to: "typed", in: two)
        } else {
            try stranger.write(to: f.a.appendingPathComponent("typed.png"))
        }
        await one.undoAndWait()
        #expect(try data("typed.png", in: f.a) == stranger)
        #expect(try !onDisk(f.a).contains("img001.png"))
        #expect(one.diagnosticMessage == one.localized("error.trashMissing") && one.canPerform(.undo))
    }

    @Test("Nothing else opens between a batch and its result, so its Undo step is never of another folder (T100)")
    func opensNothingWhileFinishing() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        model.isFinishingOperation = true
        model.openFolder(url: f.b, persistBookmark: false)
        await model.loadArchive(url: f.archive, acquireSecurityScope: false, authorizedRoot: nil)
        #expect(model.currentFolderURL?.path == f.a.path && model.diagnosticMessage == model.localized("batch.busy"))
        _ = await model.prepareChange(removed: [f.nested], added: [], changesContainers: false)
        #expect(!model.isFinishingOperation)
        model.openFolder(url: f.b, persistBookmark: false)
        #expect(model.currentFolderURL?.path == f.b.path)
    }

    // MARK: Selection (T103)

    @Test("A folder or archive card that went away elsewhere leaves the selection for good (T103)",
          arguments: ["nested", "book.cbz"], [(Elsewhere.trashed, true), (.trashed, false), (.moved, true), (.moved, false)])
    func containerLeavesSelection(name: String, how: (change: Elsewhere, withImages: Bool)) async throws {
        let (change, withImages) = how
        let f = try SessionFixture.build(count: withImages ? 6 : 0)
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        one.browserSelection.toggle(name)
        one.browserSelectedID = name
        #expect(one.browserSelectionLabel != nil && one.browserHighlightedID == name)
        try await changeElsewhere(change, name, in: two, to: GalleryFixtureBuilder.makeFolder("dest", in: f.root))
        #expect(one.browserSelectionLabel == nil && one.browserSelection.isEmpty)
        #expect(one.browserSelectedID == nil)
        // A different item gets the name.
        let other = f.root.appendingPathComponent(name)
        if name == "nested" { try GalleryFixtureBuilder.makeFolder(name, in: f.root) } else { try GalleryFixtureBuilder.writeArchive(name, in: f.root, data: GalleryFixtureBuilder.imageZip()) }
        let three = await f.session(showing: f.root)
        #expect(await waitUntil { one.items(name).isEmpty })
        await three.copyItems(three.items(name), to: f.a)
        #expect(FileManager.default.fileExists(atPath: other.path))
        #expect(await waitUntil { one.items(name).count == 1 })
        #expect(one.selectedBrowserItems.isEmpty && one.browserSelectionLabel == nil)
    }

    @Test("Images: a renamed one stays selected, a trashed one leaves, others stay (T103)")
    func imagesInSelection() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        for name in ["img001.png", "img002.png", "nested"] { one.browserSelection.toggle(name) }
        try rename("img001.png", to: "typed", in: two)
        #expect(one.browserSelection.ids == ["typed.png", "img002.png", "nested"])
        try await changeElsewhere(.trashed, "img002.png", in: two, to: f.b)
        try rename("img003.png", to: "img002", in: two)
        #expect(one.browserSelection.ids == ["typed.png", "nested"])
        #expect(one.selectedBrowserItems.map(\.name).sorted() == ["nested", "typed.png"])
    }

    @Test("Files lost in a failed rollback of New Folder leave the selection, with one window (T103)")
    func failedRollbackLeavesSelection() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a, organizer: FailingFileOrganizer(failingNames: ["img002.png"], failRollbackNames: ["img001.png"]))
        for name in ["img001.png", "img002.png"] { model.browserSelection.toggle(name) }
        model.requestNewFolderFromSelection(model.selectedBrowserItems)
        model.newFolderPrompt?.name = "group"
        #expect(await model.confirmNewFolder() == nil)
        #expect(try !onDisk(f.a).contains("img001.png"))
        #expect(model.browserSelection.ids == ["img002.png"])
        try GalleryFixtureBuilder.writeImage("img001.png", in: f.a)
        await model.refreshBrowserAfterFileChange()
        #expect(model.browserSelection.ids == ["img002.png"])
    }

    // MARK: Listing again (T101, T097)

    enum OwnChange: CaseIterable, Sendable { case trash, trashOne, rename, undo, rolledBack }

    @Test("A listing read before the window's own operation never replaces the newer list (T101)", arguments: OwnChange.allCases)
    func ownChangeDuringListing(change: OwnChange) async throws {
        let tree = try SelectionFixtureBuilder.buildFlat(count: 1_500)
        defer { tree.cleanUp() }
        let context = ViewerAppContext(settingsStore: SettingsStore(fileURL: tree.root.appendingPathComponent("s.json")))
        let client = IsolatedDecoderClient(transportFactory: { InProcessArchiveTransport() })
        let trash = FolderTrashOperator(trash: try GalleryFixtureBuilder.makeFolder("FakeTrash", in: tree.root))
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
        let names = tree.images.map(\.lastPathComponent)
        let organizer = FailingFileOrganizer(failingNames: [names[1_400]])
        let model = MacViewerModel(context: context, isolatedDecoderClient: client, trashOperator: trash, fileOrganizer: organizer)
        let other = MacViewerModel(context: context, isolatedDecoderClient: client)
        model.openFolder(url: tree.folder, persistBookmark: false)
        model.viewMode = .browser
        func item(_ name: String) throws -> BrowserItem { try #require(model.browserItems.first { $0.name == name }) }
        // The operation falls into another part of the listing each time.
        for step in 0..<8 {
            let name = names[step * 3]
            if change == .undo { await model.runBatchTrash([try item(name), try item(names[step * 3 + 1])]) }
            other.publishChange(directories: [tree.folder])
            try await Task.sleep(for: .milliseconds(step * 6))
            switch change {
            case .trash: await model.runBatchTrash([try item(name), try item(names[step * 3 + 1])])
            case .trashOne: await model.runBatchTrash([try item(name)])
            case .rename: try rename(name, to: "renamed\(step)", in: model)
            case .undo: await model.undoAndWait()
            case .rolledBack: await model.moveItems([try item(name), try item(names[1_400])], to: dest)
            }
            #expect(await waitUntil { model.relistTask == nil })
            #expect(try model.entryNames.sorted() == onDisk(tree.folder), "step \(step)")
        }
    }

    private func setSubfolders(_ on: Bool, _ f: SessionFixture) { f.context.settings.update { $0.recursiveSubfoldersEnabled = on } }
    private func lists(_ model: MacViewerModel, inner: Bool) -> Bool {
        model.relistTask == nil && model.entryNames.contains("inner.png") == inner
    }

    @Test("Turning subfolders on and off keeps the item, zoom, selection, and Undo step of every window (T097)", arguments: [false, true])
    func subfolderOptionKeepsState(duringOperation: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let organizer = BlockingOrganizer()
        let one = await f.session(showing: f.a, organizer: organizer)
        let two = await f.session(showing: f.a)
        for model in [one, two] {
            model.selectEntry(at: 3)
            model.zoomBy(factor: 2)
            model.browserSelection.toggle("img005.png")
            model.browserSelection.toggle("nested")
        }
        await one.runBatchTrash(one.items("img001.png"))
        one.selectEntry(at: 2)
        one.zoomBy(factor: 2)
        let transform = one.session.transform
        let copy = duringOperation ? Task { await one.copyItems(one.items("img002.png"), to: dest) } : nil
        if duringOperation { #expect(await waitUntil { organizer.hasStarted }) }
        setSubfolders(true, f)
        if let copy {
            #expect(!one.entryNames.contains("inner.png"))
            organizer.release.signal()
            await copy.value
        }
        #expect(await waitUntil { lists(one, inner: true) && lists(two, inner: true) })
        for model in [one, two] {
            #expect(model.session.currentEntry?.id == "img004.png")
            #expect(model.browserSelection.ids == ["img005.png"])
        }
        #expect(one.session.transform == transform && one.canPerform(.undo) && !two.canPerform(.undo))
        setSubfolders(false, f)
        #expect(await waitUntil { lists(one, inner: false) && lists(two, inner: false) })
        for model in [one, two] {
            #expect(model.session.currentEntry?.id == "img004.png")
            #expect(model.browserSelection.ids == ["img005.png"])
        }
        #expect(one.session.transform == transform)
        await one.undoAndWait()
        #expect(await waitUntil { one.entryNames == SessionFixture.names && two.entryNames == SessionFixture.names })
    }

    @Test("A current item that is no longer listed gives way to the item at its place, or the last one (T097)", arguments: [("aaa", "img001.png"), ("zzz", "img006.png")])
    func currentItemLeavesList(folder: String, expected: String) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        try GalleryFixtureBuilder.writeImage("inner.png", in: GalleryFixtureBuilder.makeFolder(folder, in: f.a))
        setSubfolders(true, f)
        let model = await f.session(showing: f.a)
        model.selectEntry(at: try #require(model.session.entries.firstIndex { $0.id == "\(folder)/inner.png" }))
        setSubfolders(false, f)
        #expect(await waitUntil { lists(model, inner: false) })
        #expect(model.session.currentEntry?.id == expected)
    }

    @Test("Undo restores a file that the list no longer covers without showing it (T097)", arguments: [1, 2])
    func undoOfUnlistedFile(count: Int) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        setSubfolders(true, f)
        let model = await f.session(showing: f.a)
        await model.runBatchTrash(count == 1 ? model.items("nested/inner.png") : model.items("nested/inner.png", "img002.png"))
        #expect(try onDisk(f.nested).isEmpty)
        setSubfolders(false, f)
        #expect(await waitUntil { model.relistTask == nil })
        model.selectEntry(at: 2)
        let current = model.session.currentEntry?.id
        await model.undoAndWait()
        #expect(try onDisk(f.nested) == ["inner.png"])
        #expect(await waitUntil { model.relistTask == nil && model.entryNames == SessionFixture.names })
        #expect(model.session.currentEntry?.id == (count == 1 ? current : "img002.png"))
    }

    @Test("A prompt never acts on a file that is no longer listed, and says so (T097)", arguments: FilePrompt.allCases)
    func promptAndUnlistedFile(prompt: FilePrompt) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        try GalleryFixtureBuilder.writeImage("second.png", in: f.nested)
        setSubfolders(true, f)
        let model = await f.session(showing: f.a)
        let inner = model.browserItems.filter { $0.id.hasPrefix("nested/") }
        #expect(inner.count == 2)
        switch prompt {
        case .trashOne:
            model.selectEntry(at: try #require(model.session.entries.firstIndex { $0.id == inner[0].id }))
            model.requestMoveToTrash()
        case .trashSeveral: await model.requestBatchTrash(inner)
        case .newFolder: model.requestNewFolderFromSelection(inner)
        case .rename: model.requestRename(inner[0].entry)
        }
        #expect(hasPrompt(model))
        setSubfolders(false, f)
        #expect(await waitUntil { lists(model, inner: false) })
        #expect(hasPrompt(model) == (prompt != .rename))
        if prompt != .rename { await confirm(prompt, in: model) }
        #expect(!hasPrompt(model))
        #expect(model.diagnosticMessage == model.localized("error.notListed"))
        #expect(try onDisk(f.nested) == ["inner.png", "second.png"] && onDisk(f.a) == SessionFixture.names)
        #expect(f.trash.trashedNames.isEmpty)
    }

    @Test("A filename sort order clears the selection of its window, or of all when changed in Settings (T097)", arguments: [true, false])
    func sortOrderAndSelection(inSettings: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        for name in ["same b.png", "same.png"] {  // the two orders differ
            try GalleryFixtureBuilder.writeImage(name, in: f.a)
        }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        for model in [one, two] { model.browserSelection.toggle("img002.png") }
        let before = two.entryNames
        let mode: NaturalSortMode = try #require(NaturalSortMode.allCases.first { $0 != one.settings.naturalSortMode })
        if inSettings { f.context.settings.update { $0.naturalSortMode = mode } } else { one.setNameSortMode(mode) }
        #expect(await waitUntil { two.relistTask == nil && two.entryNames != before && one.entryNames == two.entryNames })
        #expect(one.browserSelection.isEmpty)
        #expect(two.browserSelection.ids == (inSettings ? [] : ["img002.png"]))
    }

    // MARK: Return (T098)

    enum Place: CaseIterable, Sendable { case folder, archive, image, video }

    /// A session at `place` inside `A` with a state of its own, and the name of the place in `A`'s parent or in `A`.
    private func visit(_ place: Place, _ f: SessionFixture) async throws -> (model: MacViewerModel, parent: MacViewerModel, name: String) {
        switch place {
        case .folder:
            let model = await f.session(showing: f.a)
            await model.runBatchTrash(model.items("img001.png", "img002.png"))
            model.selectEntry(at: 2)
            #expect(model.session.currentEntry?.id == "img005.png")
            return (model, await f.session(showing: f.root), "A")
        case .archive:
            let model = f.session()
            await model.loadArchive(url: f.archive, acquireSecurityScope: false, authorizedRoot: nil)
            model.selectEntry(at: model.session.entries.count - 1)
            #expect(model.session.currentIndex != 0)
            return (model, await f.session(showing: f.a), "book.cbz")
        case .image, .video:
            let url = place == .image ? f.a.appendingPathComponent("img003.png") : try await GalleryFixtureBuilder.writeClip("clip.mp4", in: f.a)
            let model = f.session()
            model.openSelectedURL(url, acquireSecurityScope: false)
            model.requestRename()
            model.renameBaseNameInput = "typed"
            model.confirmRename()
            return (model, await f.session(showing: f.a), "typed." + url.pathExtension)
        }
    }

    @Test("A window comes back at its item with its Undo step; Undo is off meanwhile (T098)", arguments: Place.allCases, [Elsewhere.trashed, .moved])
    func returnsAsItWas(place: Place, change: Elsewhere) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let (model, parent, name) = try await visit(place, f)
        let current = model.session.currentEntry?.id
        let hadUndo = model.canPerform(.undo)
        #expect(hadUndo == (place != .archive))
        try await changeElsewhere(change, name, in: parent, to: GalleryFixtureBuilder.makeFolder("dest", in: f.root))
        #expect(model.missingLocation?.name == name && model.missingLocation?.currentItemID == current)
        #expect(!model.canPerform(.undo))
        await model.undoAndWait()
        #expect(model.missingLocation != nil)
        await parent.undoAndWait()
        #expect(await waitUntil { model.missingLocation == nil })
        #expect(model.session.currentEntry?.id == current)
        #expect(model.session.currentEntry?.mediaKind == (place == .video ? .video : .image))
        #expect(model.canPerform(.undo) == hadUndo)
        guard hadUndo else { return }
        await model.undoAndWait()
        #expect(try place == .video ? FileManager.default.fileExists(atPath: f.a.appendingPathComponent("clip.mp4").path) : onDisk(f.a) == SessionFixture.names)
    }

    @Test("When the item is gone, the first one is shown (T098)")
    func returnsAtFirstItem() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let (model, parent, name) = try await visit(.folder, f)
        try await changeElsewhere(.moved, name, in: parent, to: dest)
        let moved = dest.appendingPathComponent("A/img005.png")
        try FileManager.default.moveItem(at: moved, to: f.root.appendingPathComponent("kept.png"))
        await parent.undoAndWait()
        #expect(await waitUntil { model.missingLocation == nil })
        #expect(model.session.currentEntry?.id == "img003.png")
    }

    @Test("A different item with the same name does not count as the return (T098)", arguments: [Place.folder, .image], [true, false])
    func anotherItemIsNotTheReturn(place: Place, throughUndo: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let work = try GalleryFixtureBuilder.makeFolder("work", in: f.root)
        let name = place == .folder ? "place" : "place.png"
        let kept = try GalleryFixtureBuilder.makeFolder("kept", in: f.root)
        func make(in folder: URL) throws {
            if place == .folder { try GalleryFixtureBuilder.writeImage("x.png", in: GalleryFixtureBuilder.makeFolder(name, in: folder)) }
            else { try GalleryFixtureBuilder.writeImage(name, in: folder) }
        }
        try make(in: work)
        let two = await f.session(showing: work)
        if throughUndo {  // Another item was here first; its Undo puts it back later.
            try await changeElsewhere(.trashed, name, in: two, to: kept)
            try make(in: work)
        } else {
            try make(in: kept)
        }
        let one = f.session()
        one.openSelectedURL(work.appendingPathComponent(name), acquireSecurityScope: false)
        let three = await f.session(showing: work)
        try await changeElsewhere(.trashed, name, in: three, to: kept)
        #expect(one.missingLocation != nil)
        if throughUndo {
            await two.undoAndWait()
        } else {
            let source = await f.session(showing: kept)
            await source.copyItems(source.items(name), to: work)
        }
        #expect(FileManager.default.fileExists(atPath: work.appendingPathComponent(name).path))
        #expect(await waitUntil { three.items(name).count == 1 })
        #expect(one.missingLocation?.name == name && one.session.entries.isEmpty)
    }

    // MARK: Media

    @Test("A single image or video returns with its kind and access (T085)", arguments: [false, true], [false, true])
    func singleFileReturns(video: Bool, renamedFirst: Bool) async throws {
        let log = OSAllocatedUnfairLock(initialState: [String]())
        let f = try SessionFixture.build(access: FolderAccessRegistry(
            start: { url in log.withLock { $0.append("start \(url.lastPathComponent)") }; return true },
            stop: { url in log.withLock { $0.append("stop \(url.lastPathComponent)") } }
        ))
        defer { f.cleanUp() }
        let clip = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: f.a)
        var file = video ? clip : f.a.appendingPathComponent("img002.png")
        let access = ["start \(file.lastPathComponent)"]
        let one = await f.session(showing: f.a)
        let two = f.session()
        two.openSelectedURL(file)
        #expect(log.withLock { $0 } == access)
        if renamedFirst {
            one.requestRename(try #require(one.items(file.lastPathComponent).first?.entry))
            one.renameBaseNameInput = "renamed"
            one.confirmRename()
            file = f.a.appendingPathComponent("renamed").appendingPathExtension(file.pathExtension)
        }
        await one.requestBatchTrash(one.items(file.lastPathComponent))
        await one.confirmBatchTrash()
        #expect(two.missingLocation != nil && two.videoController.player == nil)
        await one.undoAndWait()
        #expect(await waitUntil { two.missingLocation == nil })
        #expect(two.entryNames == [file.lastPathComponent])
        #expect(two.session.currentEntry?.mediaKind == (video ? .video : .image))
        #expect(two.videoController.activeURL?.lastPathComponent == (video ? file.lastPathComponent : nil))
        #expect(two.activeSecurityScopedURL != nil)
        #expect(log.withLock { $0 } == access)
    }

    @Test("A video stops when another window trashes it, the last item of the folder (T086)")
    func lastVideoStops() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let clips = try GalleryFixtureBuilder.makeFolder("clips", in: f.root)
        try await GalleryFixtureBuilder.writeClip("clip.mp4", in: clips)
        let one = await f.session(showing: clips)
        let two = await f.session(showing: clips)
        two.viewMode = .singleImage
        #expect(two.videoController.player != nil)
        await one.requestBatchTrash(one.items("clip.mp4"))
        await one.confirmBatchTrash()
        #expect(two.session.entries.isEmpty)
        #expect(two.videoController.player == nil && two.videoController.activeURL == nil)
    }

    // MARK: Missing folder

    @Test("Undo of New Folder tells a window that shows the folder, only when it is gone (T090)", arguments: [true, false])
    func undoneGroupFolder(becomesEmpty: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        one.requestNewFolderFromSelection(one.items("img001.png", "img002.png"))
        one.newFolderPrompt?.name = "group"
        let group = try #require(await one.confirmNewFolder())
        await two.openContainer(try #require(ContainerLocation.folder(group, authorizedRoot: f.a)), origin: .user)
        #expect(two.entryNames == ["img001.png", "img002.png"])
        if !becomesEmpty { try GalleryFixtureBuilder.writeImage("extra.png", in: group) }
        await one.undoAndWait()
        #expect(try onDisk(f.a) == SessionFixture.names)
        #expect(FileManager.default.fileExists(atPath: group.path) == !becomesEmpty)
        #expect(two.missingLocation?.name == (becomesEmpty ? "group" : nil))
        #expect(!two.entryNames.contains("img001.png"))
    }

    @Test("A folder moved elsewhere, and an archive or a single file trashed elsewhere, are missing (T088)")
    func otherLocationsGoMissing() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let one = await f.session(showing: f.a)
        let folder = await f.session(showing: f.nested)
        let archive = f.session()
        await archive.loadArchive(url: f.archive, acquireSecurityScope: false, authorizedRoot: nil)
        let single = f.session()
        single.openSelectedURL(f.a.appendingPathComponent("img004.png"), acquireSecurityScope: false)
        await one.moveItems(one.items("nested"), to: dest)
        #expect(folder.missingLocation?.name == "nested")
        #expect(archive.missingLocation == nil && single.missingLocation == nil)
        await one.requestBatchTrash(one.items("book.cbz", "img004.png"))
        await one.confirmBatchTrash()
        #expect(archive.missingLocation?.name == "book.cbz")
        #expect(single.missingLocation?.name == "img004.png")
        for model in [folder, archive, single] { #expect(model.session.entries.isEmpty && !model.canPerform(.trash)) }
    }

    @Test("A single file renamed elsewhere stays open under its new name (T088)")
    func singleFileFollowsRename() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = f.session()
        two.openSelectedURL(f.a.appendingPathComponent("img002.png"), acquireSecurityScope: false)
        one.requestRename(try #require(one.items("img002.png").first?.entry))
        one.renameBaseNameInput = "renamed"
        one.confirmRename()
        #expect(two.missingLocation == nil && two.entryNames == ["renamed.png"])
        #expect(two.session.accessMode == .singleFile(url: f.a.appendingPathComponent("renamed.png")))
    }

    @Test("New Folder from Selection moves nothing when one of its files went away (T088)")
    func newFolderChecksAgain() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        one.requestNewFolderFromSelection(one.items("img001.png", "img002.png", "img003.png"))
        one.newFolderPrompt?.name = "group"
        await two.requestBatchTrash(two.items("img002.png"))
        await two.confirmBatchTrash()
        #expect(await one.confirmNewFolder() == nil)
        #expect(one.newFolderPrompt == nil)
        #expect(one.diagnosticMessage == one.localized("error.trashMissing"))
        #expect(try onDisk(f.a) == SessionFixture.names.filter { $0 != "img002.png" })
        #expect(!FileManager.default.fileExists(atPath: f.a.appendingPathComponent("group").path))
    }

    @Test("A window whose folder is trashed elsewhere says so, offers the parent, and returns after Undo")
    func missingFolder() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        let location = try #require(ContainerLocation.folder(f.nested, authorizedRoot: f.a))
        await two.openContainer(location, origin: .user)
        #expect(two.missingLocation == nil)
        await one.requestBatchTrash(one.items("nested"))
        await one.confirmBatchTrash()
        let missing = try #require(two.missingLocation)
        #expect(missing.name == "nested")
        #expect(missing.nearestParent.map { ContainerLocation.canonicalize($0).path } == ContainerLocation.canonicalize(f.a).path)
        #expect(two.session.entries.isEmpty && !two.canPerform(.trash))
        for size in [CGSize(width: 640, height: 420), CGSize(width: 1200, height: 800)] {
            let host = NSHostingView(rootView: MissingLocationView(model: two, location: missing))
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.width <= size.width && host.fittingSize.height <= size.height)
        }
        await one.undoAndWait()
        #expect(await waitUntil { two.missingLocation == nil && two.entryNames == ["inner.png"] })
        #expect(await waitUntil { one.items("nested").count == 1 })

        await one.requestBatchTrash(one.items("nested"))
        await one.confirmBatchTrash()
        await two.openNearestParent()
        #expect(two.missingLocation == nil)
        #expect(two.entryNames == SessionFixture.names)
    }

    @Test("The missing-folder text fits in both languages", arguments: ["ko", "en"])
    func missingFolderText(language: String) throws {
        let path = try #require(Bundle.module(forLocalization: language))
        for key in ["missing.message", "missing.openParent", "batch.busyElsewhere"] {
            let text = path.localizedString(forKey: key, value: "?", table: nil)
            #expect(text != "?")
            let host = NSHostingView(rootView: Text(text).fixedSize(horizontal: false, vertical: true).frame(width: 420))
            #expect(host.fittingSize.height < 80, "\(key)")
        }
    }
}

extension Bundle {
    /// The app target's strings of one language.
    static func module(forLocalization language: String) -> Bundle? {
        let strings = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ImageViewerMacApp/Resources/\(language).lproj")
        return Bundle(url: strings)
    }
}
