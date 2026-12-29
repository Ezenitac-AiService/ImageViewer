import AppKit
import Foundation
import SwiftUI
import Testing
import os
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
        await one.confirmRenameAsync()
        #expect(two.session.currentEntry?.id == "renamed.png")
        #expect(two.session.transform == zoom)
        await one.undoAndWait()
        #expect(two.session.currentEntry?.id == "img004.png")

        one.viewMode = .singleImage
        await one.moveCurrentToFolderAsync(destinationFolderURL: f.nested)
        #expect(!two.entryNames.contains("img004.png"))
        #expect(two.session.currentEntry?.id == "img005.png")
        await one.undoAndWait()
        #expect(await waitUntil { two.entryNames == SessionFixture.names })

        let three = await f.session(showing: f.nested)
        await one.copyCurrentToFolderAsync(destinationFolderURL: f.nested)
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
        await two.confirmRenameAsync()
        #expect(!three.canPerform(.undo))
        await three.undoLastActionAsync()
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
        await one.confirmMoveToTrashAsync()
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
            await one.confirmRenameAsync()
            #expect(two.isRenamePresented && two.renameBaseNameInput == "typed")
            #expect(two.renameTarget?.url.lastPathComponent == "elsewhere.png")
            await two.confirmRenameAsync()
            #expect(!two.isRenamePresented)
            #expect(try onDisk(f.a) == (others + ["typed.png"]).sorted())
            #expect(two.entryNames.sorted() == (others + ["typed.png"]).sorted())
            return
        }
        #expect(!two.isRenamePresented)
        #expect(two.diagnosticMessage == two.localized("error.trashMissing"))
        await two.confirmRenameAsync()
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
        case .trashOne: await model.confirmMoveToTrashAsync()
        case .trashSeveral: await model.confirmBatchTrash()
        case .newFolder: await model.confirmNewFolder()
        case .rename: await model.confirmRenameAsync()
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
        case .folder:
            #expect(model.handleDroppedURLs([f.b]))
            #expect(await waitUntil { model.currentFolderURL?.path == f.b.path })
        case .archive:
            await model.loadArchive(url: f.archive, acquireSecurityScope: false, authorizedRoot: nil)
            #expect(model.isArchiveSession)
        case .archiveInReading:
            #expect(model.handleDroppedURLs([f.archive]))
            #expect(await waitUntil { !hasPrompt(model) })
        case .damagedArchive:
            await model.loadArchive(url: damaged, acquireSecurityScope: false, authorizedRoot: nil)
            #expect(!model.isArchiveSession)
        case .image:
            #expect(model.handleDroppedURLs([f.b.appendingPathComponent("img001.png")]))
            #expect(await waitUntil { model.entryNames == ["img001.png"] })
        case .video:
            #expect(model.handleDroppedURLs([clip]))
            #expect(await waitUntil { model.entryNames == ["clip.mp4"] })
        case .sameFolder:
            model.openSelectedURL(f.a, acquireSecurityScope: false)
            #expect(await waitUntil { !hasPrompt(model) })
        case .missingFolder: _ = await model.openFolderAndWait(url: f.root.appendingPathComponent("none"), persistBookmark: false)
        }
        #expect(!hasPrompt(model))
        await confirm(prompt, in: model)
        #expect(try onDisk(f.a) == SessionFixture.names && onDisk(f.b) == SessionFixture.names)
        #expect(f.trash.trashedNames.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: f.b.appendingPathComponent("group").path))
        if opening == .archiveInReading { #expect(await waitUntil { model.isArchiveSession }) }
    }

    @Test("A prompt opened while an archive is read ends the reading, says so, and works (T170)", arguments: FilePrompt.allCases)
    func promptDuringReading(prompt: FilePrompt) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let gate = ArchiveGate()
        let model = await gated(f, gate)
        let reading = Task { await model.loadArchive(url: f.archive, acquireSecurityScope: false, authorizedRoot: nil) }
        #expect(await waitUntil { gate.waitingCount == 1 && model.isOpeningArchive })
        await model.decodeTask?.value
        try await ask(prompt, in: model)
        #expect(!model.isOpeningArchive && model.diagnosticMessage == String(format: model.localized("archive.opening.givenUp"), "book.cbz"))
        gate.open()
        #expect(await reading.value == .givenUp)
        #expect(!model.isArchiveSession && hasPrompt(model) && model.currentFolderURL?.path == f.a.path)
        await confirm(prompt, in: model)
        #expect(try !hasPrompt(model) && !onDisk(f.a).contains("img001.png"))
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
        #expect(await waitUntil { model.entryNames == ["clip.mp4"] })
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
        await one.confirmMoveToTrashAsync()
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
        await model.confirmMoveToTrashAsync()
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
        case .renamed: try await rename(name, to: "elsewhere", in: model)
        }
    }

    private func rename(_ name: String, to base: String, in model: MacViewerModel) async throws {
        model.requestRename(try #require(model.browserItems.first { $0.name == name }?.entry))
        model.renameBaseNameInput = base
        await model.confirmRenameAsync()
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
        try await rename("img003.png", to: "img001", in: two)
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
        try await rename("img003.png", to: "img001", in: two)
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
        try await rename("img003.png", to: "img001", in: two)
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
        _ = await model.openFolderAndWait(url: f.b, persistBookmark: false)
        model.batchTrashConfirmation = stale
        await model.confirmBatchTrash()
        #expect(try onDisk(f.b) == SessionFixture.names && onDisk(f.a) == SessionFixture.names)
    }

    enum Step: CaseIterable, Sendable { case rename, moveOne, moveSeveral, newFolder }

    /// Runs an operation on `img001.png` (and `img002.png`); returns the folder and name of the first file now.
    private func perform(_ step: Step, in model: MacViewerModel, _ f: SessionFixture) async throws -> (folder: URL, name: String) {
        switch step {
        case .rename:
            try await rename("img001.png", to: "typed", in: model)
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
        try await rename("extra.png", to: String(place.name.dropLast(4)), in: two)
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
        try await rename("img002.png", to: "img001", in: one)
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
        #expect(one.fileActionMessage != nil)
    }

    @Test("A failed rollback of the window itself takes the file from its earlier Undo step (T100)", arguments: [true, false])
    func undoAfterOwnFailedRollback(onlyWindow: Bool) async throws {
        let f = try distinctFiles()
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let one = await f.session(showing: f.a, organizer: FailingFileOrganizer(failingNames: ["img004.png"], failRollbackNames: ["typed.png"]))
        let two = onlyWindow ? nil : await f.session(showing: f.a)
        try await rename("img001.png", to: "typed", in: one)
        await one.moveItems(one.items("typed.png", "img004.png"), to: dest)
        #expect(try onDisk(dest) == ["typed.png"])
        let stranger = try data("img003.png", in: f.a)
        if let two {
            try await rename("img003.png", to: "typed", in: two)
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
        _ = await model.openFolderAndWait(url: f.b, persistBookmark: false)
        await model.loadArchive(url: f.archive, acquireSecurityScope: false, authorizedRoot: nil)
        #expect(model.currentFolderURL?.path == f.a.path && model.diagnosticMessage == model.localized("batch.busy"))
        _ = await model.prepareChange(removed: [f.nested], added: [], changesContainers: false)
        #expect(!model.isFinishingOperation)
        _ = await model.openFolderAndWait(url: f.b, persistBookmark: false)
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
        try await rename("img001.png", to: "typed", in: two)
        #expect(one.browserSelection.ids == ["typed.png", "img002.png", "nested"])
        try await changeElsewhere(.trashed, "img002.png", in: two, to: f.b)
        try await rename("img003.png", to: "img002", in: two)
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
        let context = ViewerAppContext(settingsStore: SettingsStore(fileURL: tree.root.appendingPathComponent("s.json")), locationAccess: .direct)
        let client = IsolatedDecoderClient(transportFactory: { InProcessArchiveTransport() })
        let trash = FolderTrashOperator(trash: try GalleryFixtureBuilder.makeFolder("FakeTrash", in: tree.root))
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
        let names = tree.images.map(\.lastPathComponent)
        let organizer = FailingFileOrganizer(failingNames: [names[1_400]])
        let model = MacViewerModel(context: context, isolatedDecoderClient: client, trashOperator: trash, fileOrganizer: organizer)
        let other = MacViewerModel(context: context, isolatedDecoderClient: client)
        _ = await model.openFolderAndWait(url: tree.folder, persistBookmark: false)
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
            case .rename: try await rename(name, to: "renamed\(step)", in: model)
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
            #expect(await waitUntil { model.entryNames == [url.lastPathComponent] })
            model.requestRename()
            model.renameBaseNameInput = "typed"
            await model.confirmRenameAsync()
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
        #expect(await waitUntil { one.entryNames.count == 1 })
        _ = await one.folderOpeningTask?.value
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
        #expect(await waitUntil { two.entryNames == [file.lastPathComponent] })
        #expect(await waitUntil { log.withLock { $0 } == access })
        if renamedFirst {
            one.requestRename(try #require(one.items(file.lastPathComponent).first?.entry))
            one.renameBaseNameInput = "renamed"
            await one.confirmRenameAsync()
            file = f.a.appendingPathComponent("renamed").appendingPathExtension(file.pathExtension)
        }
        await one.requestBatchTrash(one.items(file.lastPathComponent))
        await one.confirmBatchTrash()
        #expect(two.missingLocation != nil && two.videoController.player == nil)
        await one.undoAndWait()
        #expect(await waitUntil { two.missingLocation == nil })
        #expect(two.entryNames == [file.lastPathComponent])
        #expect(two.session.currentEntry?.mediaKind == (video ? .video : .image))
        if video { #expect(await two.waitForVideoPlayer()) }
        #expect(two.videoController.activeURL?.lastPathComponent == (video ? file.lastPathComponent : nil))
        #expect(two.activeSecurityScopedURL != nil)
        #expect(await waitUntil { log.withLock { $0 } == access })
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
        #expect(await two.waitForVideoPlayer())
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
        #expect(await waitUntil { single.entryNames == ["img004.png"] })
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
        #expect(await waitUntil { two.entryNames == ["img002.png"] })
        one.requestRename(try #require(one.items("img002.png").first?.entry))
        one.renameBaseNameInput = "renamed"
        await one.confirmRenameAsync()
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
        for key in ["missing.message", "missing.notFound", "missing.unreadable", "missing.noAnswer", "missing.openParent", "batch.busyElsewhere"] {
            let text = path.localizedString(forKey: key, value: "?", table: nil)
            #expect(text != "?")
            let host = NSHostingView(rootView: Text(text).fixedSize(horizontal: false, vertical: true).frame(width: 420))
            #expect(host.fittingSize.height < 80, "\(key)")
        }
    }

    // MARK: The window's own removals (T104)

    @Test("An item that the window itself trashed or moved leaves its selection and highlight (T104)", arguments: [true, false], [true, false])
    func ownRemovalLeavesSelection(trashes: Bool, selected: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        one.context.settings.update { $0.confirmBeforeTrash = false }
        if selected { one.browserSelection.toggle("img001.png") } else { one.browserSelectedID = "img001.png" }
        one.toggleBrowserMode()
        if trashes { await one.perform(.trash) } else { await one.moveCurrentToFolderAsync(destinationFolderURL: dest) }
        #expect(try !onDisk(f.a).contains("img001.png"))
        #expect(one.browserSelection.isEmpty && one.browserSelectionLabel == nil && one.browserSelectedID == nil)

        try await rename("img003.png", to: "img001", in: two)
        one.viewMode = .browser
        #expect(one.selectedBrowserItems.isEmpty && one.browserHighlightedID == "img002.png")
        await one.perform(.trash)
        #expect(try onDisk(f.a) == ["img001.png", "img004.png", "img005.png", "img006.png"])
        #expect(f.trash.trashedNames.last == "img002.png")
    }

    @Test("A single opened file that the window trashed leaves the selection (T104)")
    func ownSingleFileLeavesSelection() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = f.session()
        model.openSingleFile(url: f.a.appendingPathComponent("img001.png"))
        model.viewMode = .browser
        model.browserSelection.toggle("img001.png")
        model.browserSelectedID = "img001.png"
        await model.perform(.trash)
        await model.confirmMoveToTrashAsync()
        #expect(f.trash.trashedNames == ["img001.png"])
        #expect(model.browserSelection.isEmpty && model.browserSelectedID == nil)
    }

    @Test("A batch takes the highlighted card away, and a renamed card keeps it (T104)")
    func ownBatchAndHighlight() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        model.browserSelectedID = "img002.png"
        await model.runBatchTrash(model.items("img001.png", "img002.png"))
        #expect(model.browserSelectedID == nil)
        try await rename("img004.png", to: "img002", in: model)
        #expect(model.browserSelectedID == nil && model.browserSelection.isEmpty)
        model.browserSelectedID = "img005.png"
        model.browserSelection.toggle("img005.png")
        try await rename("img005.png", to: "typed", in: model)
        #expect(model.browserSelectedID == "typed.png" && model.browserSelection.ids == ["typed.png"])
        await model.undoAndWait()
        #expect(model.browserSelectedID == "img005.png" && model.browserSelection.ids == ["img005.png"])
    }

    @Test("A new folder is highlighted, and its Undo takes it out of selection and highlight (T104, 018 C8)", arguments: [true, false])
    func newFolderHighlight(selected: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        func group(_ model: MacViewerModel, _ names: String...) async {
            model.requestNewFolderFromSelection(model.browserItems.filter { names.contains($0.name) })
            model.newFolderPrompt?.name = "group"
            #expect(await model.confirmNewFolder() != nil)
        }
        await group(one, "img001.png", "img002.png")
        let card = try #require(one.items("group").first)
        #expect(one.browserHighlightedID == card.id && one.fileCommandTarget == .items([card]))
        if selected { one.browserSelection.toggle(card.id) }
        await one.undoAndWait()
        #expect(await waitUntil { one.items("group").isEmpty })
        #expect(one.browserSelection.isEmpty && one.browserSelectedID == nil)
        await group(two, "img003.png", "img004.png")
        #expect(await waitUntil { one.items("group").count == 1 })
        #expect(one.selectedBrowserItems.isEmpty && one.browserHighlightedID != "group")
    }

    // MARK: The window's own operation in its own list (T106)

    enum IntoSubfolder: CaseIterable, Sendable { case move, copy, newFolder }

    @Test("With subfolders listed, the window's own list shows what it moved, and Undo leaves nothing behind (T106)",
          arguments: IntoSubfolder.allCases, [1, 2])
    func ownOperationInSubfolder(operation: IntoSubfolder, count: Int) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        setSubfolders(true, f)
        let model = await f.session(showing: f.a)
        let before = model.session.entries.map(\.id)
        let items = Array(model.browserItems.filter { $0.name.hasPrefix("img") }.prefix(count))
        let folder: String
        switch operation {
        case .move where count == 1: await model.moveCurrentToFolderAsync(destinationFolderURL: f.nested); folder = "nested"
        case .move: await model.moveItems(items, to: f.nested); folder = "nested"
        case .copy where count == 1: await model.copyCurrentToFolderAsync(destinationFolderURL: f.nested); folder = "nested"
        case .copy: await model.copyItems(items, to: f.nested); folder = "nested"
        case .newFolder:
            model.requestNewFolderFromSelection(items)
            model.newFolderPrompt?.name = "group"
            #expect(await model.confirmNewFolder() != nil)
            #expect(model.fileCommandTarget != .nothing)
            folder = "group"
        }
        let moved = items.map { "\(folder)/\($0.name)" }
        #expect(await waitUntil { Set(moved).isSubset(of: model.session.entries.map(\.id)) })
        func listsTheDisk() -> Bool {
            let ids = model.session.entries.map(\.id)
            return Set(ids).count == ids.count && model.session.entries.allSatisfy { FileManager.default.fileExists(atPath: $0.url.path) }
        }
        #expect(listsTheDisk())
        guard operation != .copy else { return }
        #expect(model.canPerform(.undo))
        await model.undoAndWait()
        #expect(listsTheDisk())
        #expect(await waitUntil { model.relistTask == nil && model.session.entries.map(\.id) == before })
    }

    @Test("Without subfolders a move into one only takes the item out of the list (T106)")
    func ownOperationWithoutSubfolders() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        await model.moveItems(model.items("img001.png", "img002.png"), to: f.nested)
        #expect(await waitUntil { model.relistTask == nil })
        #expect(model.entryNames == Array(SessionFixture.names.dropFirst(2)))
        await model.undoAndWait()
        #expect(await waitUntil { model.relistTask == nil && model.entryNames == SessionFixture.names })
    }

    // MARK: Opening an archive takes time (T105)

    /// A session showing `A` whose archives are read only when `gate` is opened.
    private func gated(_ f: SessionFixture, _ gate: ArchiveGate, pictures: ArchiveGate = ArchiveGate(), showing folder: URL? = nil, clipboard: RevealRecorder? = nil) async -> MacViewerModel {
        let model = MacViewerModel(
            context: f.context,
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { GatedArchiveTransport(pictures: pictures) }),
            backgroundDecoderClient: IsolatedDecoderClient(transportFactory: { GatedArchiveTransport(pictures: pictures) }),
            archiveDecoderClient: IsolatedDecoderClient(transportFactory: { GatedArchiveTransport(gate: gate, pictures: pictures) }),
            trashOperator: f.trash,
            clipboardPresenter: clipboard ?? RevealRecorder()
        )
        _ = await model.openFolderAndWait(url: folder ?? f.a, persistBookmark: false, acquireSecurityScope: true)
        await model.scanCoordinator.waitUntilIdle()
        model.viewMode = .browser
        gate.close()
        return model
    }

    private func second(_ f: SessionFixture, _ name: String = "second.cbz", encrypted: Bool = false) throws -> URL {
        try GalleryFixtureBuilder.writeArchive(name, in: f.b, data: GalleryFixtureBuilder.imageZip(encrypted: encrypted))
    }

    @Test("While an archive is read, file operations of the window are refused, and nothing reaches the archive (T105)", arguments: [true, false])
    func operationsWhileReading(fails: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let damaged = f.b.appendingPathComponent("damaged.zip")
        try Data("not an archive".utf8).write(to: damaged)
        let (gate, clipboard) = (ArchiveGate(), RevealRecorder())
        clipboard.destination = f.nested
        let model = await gated(f, gate, clipboard: clipboard)
        await model.runBatchTrash(model.items("img006.png"))
        let names = Array(SessionFixture.names.dropLast())
        model.openSelectedURL(fails ? damaged : f.archive)
        #expect(await waitUntil { model.isOpeningArchive && gate.waitingCount == 1 })
        #expect(model.entryNames == names && !model.isArchiveSession)
        model.selectEntry(at: 2)
        #expect(model.session.currentEntry?.id == "img003.png")

        let wait = model.localized("archive.opening.wait")
        #expect(wait != "archive.opening.wait" && wait != model.localized("batch.busy"))
        let several = model.items("img001.png", "img002.png")
        func isRefused(_ operation: @MainActor () async -> Void) async -> Bool {
            // The message of the shown picture can come at any time, so its answer comes first (T154).
            await model.decodeTask?.value
            model.diagnosticMessage = nil
            await operation()
            return model.diagnosticMessage == wait
        }
        #expect(await isRefused { await model.moveCurrentToFolderAsync() })
        #expect(await isRefused { await model.copyCurrentToFolderAsync() })
        #expect(await isRefused { await model.moveItems(several) })
        #expect(await isRefused { await model.copyItems(several) })
        #expect(await isRefused { await model.undoAndWait() })
        #expect(await isRefused { model.toggleColorTag(.red, forItems: several) })
        #expect(clipboard.folderQuestions == 0 && model.context.fileLock.owner == nil)
        #expect(try onDisk(f.a) == names && onDisk(f.nested) == ["inner.png"])

        await model.decodeTask?.value  // its message would replace the one of the archive
        gate.open()
        if fails {
            #expect(await waitUntil { model.diagnosticMessage == model.localized("error.archiveCorrupt") })
            #expect(!model.isArchiveSession)
            await model.undoAndWait()
            #expect(try onDisk(f.a) == SessionFixture.names)
        } else {
            #expect(await waitUntil { model.isArchiveSession })
            #expect(!model.canPerform(.undo) && model.session.entries.allSatisfy { $0.archiveDescriptor != nil })
        }
    }

    enum Later: CaseIterable, Sendable { case folder, image, video, archive, lockedArchive }

    @Test("The last opening wins, and the archive read before it changes nothing (T105)", arguments: Later.allCases, [false, true])
    func laterOpeningWins(later: Later, firstIsLocked: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let clip = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: f.b)
        let other = try second(f, encrypted: later == .lockedArchive)
        let first = try firstIsLocked ? second(f, "locked.cbz", encrypted: true) : f.archive
        let gate = ArchiveGate()
        let model = await gated(f, gate)
        let history = model.gallery.history
        model.openSelectedURL(first)
        #expect(await waitUntil { model.isOpeningArchive })
        switch later {
        case .folder: _ = await model.openFolderAndWait(url: f.b, persistBookmark: false, acquireSecurityScope: true)
        case .image: model.openSelectedURL(f.b.appendingPathComponent("img002.png"))
        case .video: model.openSelectedURL(clip)
        case .archive, .lockedArchive: model.openSelectedURL(other)
        }
        gate.open()
        func shows() -> Bool {
            switch (later, model.session.accessMode) {
            case (.folder, .folder(let url, _)): url.path == f.b.path
            case (.image, .singleFile(let url)): url.lastPathComponent == "img002.png"
            case (.video, .singleFile(let url)): url.lastPathComponent == "clip.mp4"
            case (.archive, .archive(let url, _)), (.lockedArchive, .archive(let url, _)): url.lastPathComponent == "second.cbz"
            default: false
            }
        }
        #expect(await waitUntil { shows() })
        try await Task.sleep(for: .milliseconds(80))
        #expect(shows() && model.isArchivePasswordPresented == (later == .lockedArchive))
        #expect(model.gallery.history == history && model.gallery.pendingRestore == nil)
        #expect(!model.refuseWhileOpeningArchive())
    }

    @Test("Back while an archive is read keeps the history that belongs to the shown folder (T105)")
    func historyAndReading() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let gate = ArchiveGate()
        let model = await gated(f, gate)
        let (archive, nested) = (try #require(ContainerLocation.archive(f.archive, authorizedRoot: f.a)), try #require(ContainerLocation.folder(f.nested, authorizedRoot: f.a)))
        let reading = Task { await model.openContainer(archive, origin: .user) }
        #expect(await waitUntil { gate.waitingCount == 1 })
        model.filterText = "img"
        await model.openContainer(nested, origin: .user)
        let history = model.gallery.history
        #expect(history.entries.map(\.location.url.lastPathComponent) == ["A", "nested"])
        gate.open()
        await reading.value
        #expect(model.gallery.history == history && model.currentContainer == nested)

        // A damaged archive changes neither the filter nor the history.
        try Data("broken".utf8).write(to: f.nested.appendingPathComponent("bad.zip"))
        model.filterText = "inner"
        await model.openContainer(try #require(ContainerLocation.archive(f.nested.appendingPathComponent("bad.zip"), authorizedRoot: f.a)), origin: .user)
        #expect(model.gallery.history == history && model.currentContainer == nested && model.filterText == "inner")
    }

    @Test("An archive that went away while it was read is missing, not shown (T105)", arguments: [Elsewhere.trashed, .moved], [false, true])
    func archiveGoneWhileReading(change: Elsewhere, returning: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let gate = ArchiveGate()
        let one = await f.session(showing: f.a)
        let two = await gated(f, gate, showing: f.b)
        if returning {
            gate.open()
            two.openSelectedURL(f.archive)
            #expect(await waitUntil { two.isArchiveSession })
            two.selectEntry(at: 1)
            try await changeElsewhere(change, "book.cbz", in: one, to: dest)
            #expect(two.missingLocation != nil)
            gate.close()
            await one.undoAndWait()
            #expect(await waitUntil { one.items("book.cbz").count == 1 && one.context.fileLock.owner == nil })
        } else {
            two.openSelectedURL(f.archive)
        }
        #expect(await waitUntil { gate.waitingCount >= 1 })
        try await changeElsewhere(change, "book.cbz", in: one, to: dest)
        gate.open()
        #expect(await waitUntil { !two.isOpeningArchive })
        #expect(two.missingLocation?.name == "book.cbz" && two.session.entries.isEmpty && two.isArchiveSession)
        await one.undoAndWait()
        #expect(await waitUntil { two.missingLocation == nil && two.session.entries.count == 3 })
        if returning { #expect(two.session.currentIndex == 1) }
    }

    @Test("An archive trashed and brought back while it is read is shown (T105)")
    func archiveBackWhileReading() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let gate = ArchiveGate()
        let one = await f.session(showing: f.a)
        let two = await gated(f, gate, showing: f.b)
        two.openSelectedURL(f.archive)
        #expect(await waitUntil { gate.waitingCount >= 1 })
        try await changeElsewhere(.trashed, "book.cbz", in: one, to: f.b)
        await one.undoAndWait()
        gate.open()
        #expect(await waitUntil { two.isArchiveSession && two.missingLocation == nil && two.session.entries.count == 3 })
    }

    @Test("An opening that fails keeps access, password, Undo step, and content (T105)", arguments: [true, false])
    func failedOpeningKeepsState(folder: Bool) async throws {
        let log = OSAllocatedUnfairLock(initialState: [String]())
        let f = try SessionFixture.build(access: FolderAccessRegistry(
            start: { url in log.withLock { $0.append("start \(url.lastPathComponent)") }; return true },
            stop: { url in log.withLock { $0.append("stop \(url.lastPathComponent)") } }
        ))
        defer { f.cleanUp() }
        let damaged = f.b.appendingPathComponent("damaged.zip")
        try Data("not an archive".utf8).write(to: damaged)
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let gate = ArchiveGate()
        let model = await gated(f, gate)
        gate.open()
        model.toggleColorTag(.red, forItems: model.items("img005.png"))
        #expect(await waitUntil { model.context.fileLock.owner == nil })
        await model.moveItems(model.items("img001.png", "img002.png"), to: dest)
        model.selectEntry(at: 2)
        func openBroken() async {
            if folder { _ = await model.openFolderAndWait(url: f.root.appendingPathComponent("none"), persistBookmark: false, acquireSecurityScope: true) }
            else { await model.loadArchive(url: damaged, acquireSecurityScope: true, authorizedRoot: nil) }
        }
        await openBroken()
        #expect(model.diagnosticMessage != nil && model.currentFolderURL?.path == f.a.path && model.session.currentEntry?.id == "img005.png")
        #expect(model.activeSecurityScopedURL?.path == f.a.path && model.authorizedParentRootURL?.path == f.a.path)
        #expect(!log.withLock { $0 }.contains("stop A") && !log.withLock { $0 }.contains("stop dest"))
        #expect(model.items("img005.png").first?.tags == [.red])
        await model.undoAndWait()
        #expect(try onDisk(f.a) == SessionFixture.names)

        let locked = try second(f, encrypted: true)
        await model.loadArchive(url: locked, acquireSecurityScope: true, authorizedRoot: nil)
        model.submitArchivePassword("secret")
        await openBroken()
        #expect(model.isArchiveSession && model.activeArchivePassword == Data("secret".utf8))
        #expect(model.thumbnailCoordinator.activeArchivePasswordData == Data("secret".utf8))
        #expect(model.activeSecurityScopedURL?.lastPathComponent == "second.cbz")
    }

    enum OpeningEnd: CaseIterable, Sendable { case success, failure, cancel, anotherOpening }

    @Test("A long reading shows a notice with Cancel after 1 s, until the opening ends (T105)", arguments: OpeningEnd.allCases)
    func openingNotice(end: OpeningEnd) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let damaged = f.b.appendingPathComponent("damaged.zip")
        try Data("not an archive".utf8).write(to: damaged)
        let (gate, pictures) = (ArchiveGate(), ArchiveGate())
        pictures.close()
        let model = await gated(f, gate, pictures: pictures)
        var low: [String] = []
        model.gallery.announce = { if $1 == .low { low.append($0) } }
        let start = ContinuousClock.now
        model.openSelectedURL(end == .failure ? damaged : f.archive)
        #expect(await waitUntil { model.isOpeningArchive })
        #expect(model.archiveOpeningNotice == nil)
        #expect(await waitUntil { model.archiveOpeningNotice != nil })
        #expect(start.duration(to: .now) >= .seconds(1))
        #expect(model.archiveOpeningNotice?.contains(end == .failure ? "damaged.zip" : "book.cbz") == true)
        #expect(low == [try #require(model.archiveOpeningNotice)])
        try await model.receivePictureMessage(from: pictures)
        model.diagnosticMessage = nil
        switch end {
        case .success, .failure: gate.open()
        case .cancel: model.cancelArchiveOpening()
        case .anotherOpening: _ = await model.openFolderAndWait(url: f.b, persistBookmark: false)
        }
        #expect(await waitUntil { model.archiveOpeningNotice == nil })
        gate.open()
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.isArchiveSession == (end == .success))
        #expect((model.diagnosticMessage == model.localized("error.archiveCorrupt")) == (end == .failure))
        if end == .cancel { #expect(model.currentFolderURL?.path == f.a.path && !model.refuseWhileOpeningArchive()) }
    }

    @Test("The opening notice fits in both languages (T105)", arguments: ["ko", "en"])
    func openingNoticeFits(language: String) throws {
        let strings = try #require(Bundle.module(forLocalization: language))
        func text(_ key: String) -> String { strings.localizedString(forKey: key, value: "?", table: nil) }
        #expect(text("archive.opening.wait") != "?" && text("archive.opening.notice").contains("%@") && text("batch.cancel") != "?")
        let name = String(repeating: "긴 이름 ", count: 30) + ".zip"
        let host = NSHostingView(rootView: ArchiveOpeningNotice(text: String(format: text("archive.opening.notice"), name), cancelTitle: text("batch.cancel")) {})
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width <= 480 && host.fittingSize.height <= 60)
    }

    // MARK: Large changes reach the windows one by one

    @Test("While a large change reaches one window after the other, no window can change files, and all of them end right")
    func largeChangeInTurns() async throws {
        let tree = try SelectionFixtureBuilder.buildFlat(count: 1_200)
        defer { tree.cleanUp() }
        let context = ViewerAppContext(settingsStore: SettingsStore(fileURL: tree.root.appendingPathComponent("s.json")), locationAccess: .direct)
        let client = IsolatedDecoderClient(transportFactory: { InProcessArchiveTransport() })
        var windows: [MacViewerModel] = []
        for _ in 0..<4 {
            let model = MacViewerModel(context: context, isolatedDecoderClient: client, trashOperator: FolderTrashOperator(trash: tree.trash))
            _ = await model.openFolderAndWait(url: tree.folder, persistBookmark: false, acquireSecurityScope: false)
            model.viewMode = .browser
            windows.append(model)
        }
        let (front, others) = (windows[0], windows.dropFirst())
        let (hidden, visible) = (others.prefix(2), others.suffix(1))
        for model in hidden { model.hideTab() }
        var partly = 0
        /// Looks at every turn of the main actor whether the windows still differ.
        func watch(_ count: Int, while work: Task<Void, Never>) async {
            let done = Task { await work.value; return true }
            var ended = false
            Task { ended = await done.value }
            while !ended {
                let told = others.filter { $0.session.entries.count == count }.count
                if (1..<others.count).contains(told) {
                    partly += 1
                    #expect(context.fileLock.owner == front.id && others.allSatisfy { $0.fileCommandBlockedReason != nil })
                    #expect(front.isFinishingOperation || front.batchRunner.isRunning)
                    #expect(visible.allSatisfy { $0.session.entries.count == count }, "a window that is seen comes before hidden tabs")
                }
                await Task.yield()
            }
        }
        await front.requestBatchTrash(Array(front.browserItems.prefix(800)))
        await watch(400, while: Task { await front.confirmBatchTrash() })
        #expect(windows.allSatisfy { $0.session.entries.count == 400 } && context.fileLock.owner == nil)
        #expect(partly > 0, "the windows are told one by one")
        await front.undoAndWait()
        for model in hidden { model.showTab() }
        #expect(await waitUntil { windows.allSatisfy { $0.session.entries.count == 1_200 && !$0.isCatchingUp } })
        #expect(context.fileLock.owner == nil && front.lastUndoableAction == nil)
    }

    // MARK: Overlapping listings of the cards (T108)

    enum CardChange: CaseIterable, Sendable { case trashTwo, trashAndMake, trashAndUndo, tag }

    @Test("Of two overlapping listings of the cards the later one stays (T108)", arguments: CardChange.allCases)
    func overlappingCardListings(change: CardChange) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        func folder(_ index: Int) -> URL { f.a.appendingPathComponent(String(format: "dir%03d", index), isDirectory: true) }
        for index in 0..<400 { try GalleryFixtureBuilder.makeFolder(folder(index).lastPathComponent, in: f.a) }
        let models = [await f.session(showing: f.a), await f.session(showing: f.a)]
        let origin = f.session()
        let away = try GalleryFixtureBuilder.makeFolder("away", in: f.root)
        func trash(_ url: URL) throws -> FolderChange {
            try FileManager.default.moveItem(at: url, to: away.appendingPathComponent(url.lastPathComponent))
            return origin.publishChange(removed: [url], changesContainers: true)
        }
        func onDiskFolders() throws -> Set<String> {
            Set(try FileManager.default.contentsOfDirectory(atPath: f.a.path).filter { !$0.hasSuffix(".png") })
        }
        // The second change falls into another part of the first listing each time.
        for step in 0..<8 {
            let (first, second) = (folder(step * 2), folder(step * 2 + 1))
            let removal = try trash(first)
            try await Task.sleep(for: .milliseconds(step * 2 + 1))
            switch change {
            case .trashTwo: _ = try trash(second)
            case .trashAndMake:
                let made = f.a.appendingPathComponent("made\(step)", isDirectory: true)
                try FileManager.default.createDirectory(at: made, withIntermediateDirectories: false)
                origin.publishChange(added: [made], changesContainers: true)
            case .trashAndUndo:
                try FileManager.default.moveItem(at: away.appendingPathComponent(first.lastPathComponent), to: first)
                origin.publishChange(added: [first], changesContainers: true, undoes: removal.operation)
            case .tag:
                try (second as NSURL).setResourceValue(["Red"], forKey: .tagNamesKey)
                origin.publishChange(tags: [second: [.red]])
            }
            try await Task.sleep(for: .milliseconds(150))  // both listings have ended
            let expected = try onDiskFolders()
            for model in models {
                #expect(await waitUntil { Set(model.scanCoordinator.containers.map(\.name)) == expected }, "step \(step)")
                if change == .tag { #expect(model.items(second.lastPathComponent).first?.tags == [.red], "step \(step)") }
            }
        }
    }

    // MARK: Details of a file (T109)

    private func setDate(_ seconds: TimeInterval, of url: URL) throws -> Date {
        let date = Date(timeIntervalSince1970: seconds)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        return date
    }

    @Test("Tags, size, and date stay with their file, in both windows (T109)")
    func detailsFollowTheFile() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        func url(_ name: String) -> URL { f.a.appendingPathComponent(name) }
        try (Data(contentsOf: url("img001.png")) + Data(count: 5_000)).write(to: url("img001.png"))
        let (first, second) = (try setDate(1_000_000, of: url("img001.png")), try setDate(1_500_000_000, of: url("img002.png")))
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        let sizes = (try #require(one.items("img001.png").first?.fileSize), try #require(one.items("img002.png").first?.fileSize))
        #expect(sizes.0 != sizes.1)
        await one.tagAndWait(.red, one.items("img001.png"))
        func check(_ name: String, _ date: Date, _ size: Int64, tagged: Bool) {
            for model in [one, two] {
                let item = model.items(name).first
                #expect(item?.modifiedAt == date && item?.fileSize == size && item?.tags == (tagged ? [.red] : []), "\(name)")
            }
        }
        check("img001.png", first, sizes.0, tagged: true)
        try await rename("img001.png", to: "typed", in: one)
        check("typed.png", first, sizes.0, tagged: true)
        await one.undoAndWait()
        check("img001.png", first, sizes.0, tagged: true)

        await one.runBatchTrash(one.items("img001.png"))
        await one.undoAndWait()
        #expect(await waitUntil { two.items("img001.png").count == 1 && two.relistTask == nil })
        check("img001.png", first, sizes.0, tagged: true)

        await one.runBatchTrash(one.items("img001.png"))
        try await rename("img002.png", to: "img001", in: one)
        check("img001.png", second, sizes.1, tagged: false)
        for model in [one, two] {
            model.toggleTagFilter(.red)
            #expect(model.filteredEntries.isEmpty)
            model.toggleTagFilter(.red)
        }
    }

    @Test("A Trash question covers its files also when the order of the list changes, or one of them went away, meanwhile")
    func batchQuestionAfterAnotherOrder() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        await one.requestBatchTrash(one.items("img001.png", "img002.png", "img005.png"))
        one.setBrowserSort(key: .name, ascending: false)
        #expect(one.entryNames == SessionFixture.names.reversed())
        await one.confirmBatchTrash()
        #expect(one.batchTrashConfirmation == nil)
        #expect(try onDisk(f.a) == ["img003.png", "img004.png", "img006.png"])
        await one.undoAndWait()
        #expect(one.entryNames == SessionFixture.names.reversed())
        // The other window reads its list again before it can act on the returned files.
        #expect(await waitUntil { two.items("img002.png").count == 1 && two.relistTask == nil })

        await one.requestBatchTrash(one.items("img001.png", "img002.png", "img005.png"))
        await two.runBatchTrash(two.items("img002.png"))
        await one.confirmBatchTrash()
        #expect(one.batchTrashConfirmation?.itemIDs == ["img005.png", "img001.png"])
        #expect(try onDisk(f.a) == ["img001.png", "img003.png", "img004.png", "img005.png", "img006.png"])
    }

    // MARK: Video durations (T112)

    /// Asks as a card does, and returns the whole seconds shown on it.
    private func seconds(_ id: String, in model: MacViewerModel) async -> Int? {
        guard let entry = model.session.entries.first(where: { $0.id == id }) else { return nil }
        model.scanCoordinator.requestDuration(for: entry)
        _ = await waitUntil { model.scanCoordinator.videoDurations[id] != nil }
        return model.scanCoordinator.videoDurations[id].map { Int($0.rounded()) }
    }

    private func shownSeconds(_ id: String, in model: MacViewerModel) -> Int? {
        model.scanCoordinator.videoDurations[id].map { Int($0.rounded()) }
    }

    @Test("The duration stays with its video, in both windows (T112)")
    func durationFollowsTheVideo() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        try await GalleryFixtureBuilder.writeClip("one.mp4", in: f.a, frames: 30)
        try await GalleryFixtureBuilder.writeClip("three.mp4", in: f.a, frames: 90)
        try await GalleryFixtureBuilder.writeClip("one.mp4", in: f.b, frames: 60)
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        for model in [one, two] {
            #expect(await seconds("one.mp4", in: model) == 1)
            #expect(await seconds("three.mp4", in: model) == 3)
        }

        try await rename("three.mp4", to: "typed", in: one)
        for model in [one, two] { #expect(shownSeconds("typed.mp4", in: model) == 3 && shownSeconds("three.mp4", in: model) == nil) }
        await one.undoAndWait()
        for model in [one, two] { #expect(shownSeconds("three.mp4", in: model) == 3 && shownSeconds("typed.mp4", in: model) == nil) }

        await one.runBatchTrash(one.items("one.mp4"))
        for model in [one, two] { #expect(shownSeconds("one.mp4", in: model) == nil) }
        await one.undoAndWait()
        #expect(await waitUntil { two.items("one.mp4").count == 1 && two.relistTask == nil })
        for model in [one, two] { #expect(await seconds("one.mp4", in: model) == 1) }

        await one.runBatchTrash(one.items("one.mp4"))
        try await rename("three.mp4", to: "one", in: one)
        for model in [one, two] {
            #expect(shownSeconds("one.mp4", in: model) == 3)
            #expect(await seconds("one.mp4", in: model) == 3)
        }

        // Another folder with an equal name.
        _ = await one.openFolderAndWait(url: f.b, persistBookmark: false, acquireSecurityScope: false)
        #expect(shownSeconds("one.mp4", in: one) == nil)
        #expect(await seconds("one.mp4", in: one) == 2)
    }

    private func holdMainActor(for seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }

    @Test("A duration that was asked for a video that is gone is never shown for another one (T112)", arguments: [false, true])
    func lateDuration(renamesOnly: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        try await GalleryFixtureBuilder.writeClip("one.mp4", in: f.a, frames: 30)
        try await GalleryFixtureBuilder.writeClip("three.mp4", in: f.a, frames: 90)
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        for model in [one, two] {
            model.scanCoordinator.requestDuration(for: try #require(model.items("one.mp4").first?.entry))
        }
        for _ in 0..<5 { await Task.yield() }  // the reading has begun
        // From here on the test keeps the main actor, so the files are read, but the replies have to wait.
        holdMainActor(for: 0.3)
        if renamesOnly {
            try await rename("one.mp4", to: "other", in: one)
        } else {
            one.selectEntry(at: try #require(one.session.entries.firstIndex { $0.id == "one.mp4" }))
            one.requestMoveToTrash()
            await one.confirmMoveToTrashAsync()
        }
        try await rename("three.mp4", to: "one", in: one)
        for model in [one, two] {
            #expect(model.items("one.mp4").count == 1)
            #expect(await seconds("one.mp4", in: model) == 3)
        }
        try await Task.sleep(for: .milliseconds(300))
        for model in [one, two] {
            #expect(shownSeconds("one.mp4", in: model) == 3)
            if renamesOnly { #expect(await seconds("other.mp4", in: model) == 1) }
        }
    }

    @Test("With subfolders listed, a folder that is gone takes the durations of its videos along (T112)", arguments: ["top", "top/deep"])
    func durationsOfARemovedFolder(path: String) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let folder = f.b.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await GalleryFixtureBuilder.writeClip("v.mp4", in: folder, frames: 30)
        let above = await f.session(showing: folder.deletingLastPathComponent())
        setSubfolders(true, f)
        let two = await f.session(showing: f.b)
        let id = path + "/v.mp4"
        #expect(await seconds(id, in: two) == 1)
        try FileManager.default.moveItem(at: folder, to: f.root.appendingPathComponent("gone"))
        above.publishChange(removed: [folder], changesContainers: true)
        #expect(shownSeconds(id, in: two) == nil)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await GalleryFixtureBuilder.writeClip("v.mp4", in: folder, frames: 90)
        above.publishChange(added: [folder, folder.appendingPathComponent("v.mp4")], changesContainers: true)
        #expect(await waitUntil { two.session.entries.contains { $0.id == id } && two.relistTask == nil })
        #expect(await seconds(id, in: two) == 3)
    }

    @Test("Video cards on screen show their duration again after a new listing (T112)", arguments: [true, false])
    func durationsAfterANewListing(isKnown: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        try await GalleryFixtureBuilder.writeClip("one.mp4", in: f.a, frames: 30)
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        let windows = [one, two].map { model in
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1_400, height: 1_400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: ThumbnailBrowserView(model: model, coordinator: model.thumbnailCoordinator))
            window.layoutIfNeeded()
            return window
        }
        defer { for window in windows { window.close() } }
        func shown() async -> Bool {
            await waitUntil {
                for window in windows { window.layoutIfNeeded() }
                return [one, two].allSatisfy { shownSeconds("one.mp4", in: $0) == 1 }
            }
        }
        if isKnown { #expect(await shown()) }
        await one.runBatchTrash(one.items("nested"))
        #expect(await waitUntil { two.items("nested").isEmpty })
        await one.scanCoordinator.waitUntilIdle()
        await two.scanCoordinator.waitUntilIdle()
        #expect(await shown())
        try await Task.sleep(for: .milliseconds(200))
        #expect(await shown())
    }

    @Test("An older listing does not bring the details of another file back (T109)")
    func olderListingAndDetails() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        for index in 0..<400 { try GalleryFixtureBuilder.makeFolder("dir\(index)", in: f.a) }
        // Before the windows open: they know a later date only after another listing, however long that takes.
        var (names, date) = (["img001.png", "img002.png", "img003.png", "img004.png", "img005.png"], Date.distantPast)
        for (step, name) in names.enumerated() { _ = try setDate(TimeInterval(1_000_000 * (step + 1)), of: f.a.appendingPathComponent(name)) }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        for step in 0..<4 {
            let folder = f.a.appendingPathComponent("dir\(step)")
            try FileManager.default.removeItem(at: folder)
            date = Date(timeIntervalSince1970: TimeInterval(1_000_000 * (step + 2)))
            one.publishChange(removed: [folder], changesContainers: true)  // `two` lists its cards now
            try await Task.sleep(for: .milliseconds(step * 3))
            await one.runBatchTrash(one.items("img001.png"))
            try await rename(names[step + 1], to: "img001", in: one)
            try await Task.sleep(for: .milliseconds(150))
            #expect(two.items("img001.png").first?.modifiedAt == date, "step \(step)")
        }
        names = []
    }

    @Test("Another folder with equal names shows none of the tags given before (T109)", arguments: [true, false])
    func tagsStayInTheirFolder(failsFirst: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        await model.tagAndWait(.red, model.items("img001.png"))
        if failsFirst {
            _ = await model.openFolderAndWait(url: f.root.appendingPathComponent("none"), persistBookmark: false)
            #expect(model.items("img001.png").first?.tags == [.red])
        }
        _ = await model.openFolderAndWait(url: f.b, persistBookmark: false)
        #expect(model.items("img001.png").first?.tags == [])
        model.toggleTagFilter(.red)
        #expect(model.filteredEntries.isEmpty)
    }

    @Test("The tag filter finds a tag that was there before the folder was opened (T109, 015 FR-002, 017 FR-008)")
    func filterFindsFinderTags() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        try (f.a.appendingPathComponent("img002.png") as NSURL).setResourceValue(["Red"], forKey: .tagNamesKey)
        let model = await f.session(showing: f.a)
        #expect(model.items("img002.png").first?.tags == [.red])
        model.toggleTagFilter(.red)
        #expect(model.filteredEntries.map(\.entry.id) == ["img002.png"])
        model.clearTagFilter()
        model.toggleUntaggedFilter()
        #expect(!model.filteredEntries.map(\.entry.id).contains("img002.png"))
    }

    // MARK: Order by capture date (T110)

    enum DuringDates: CaseIterable, Sendable { case nothing, ownFolder, otherFolder, severalFolders, imageAndUndo }

    @Test("The order by capture date is applied once, also when files change while the dates are read (T110)", arguments: DuringDates.allCases)
    func captureDatesGoOn(during: DuringDates) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        for name in ["x1", "x2", "x3"] { try GalleryFixtureBuilder.makeFolder(name, in: f.a) }
        let dates = ArchiveGate()
        let one = await f.session(showing: f.a)
        let two = MacViewerModel(
            context: f.context,
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { GatedArchiveTransport() }),
            backgroundDecoderClient: IsolatedDecoderClient(transportFactory: { GatedArchiveTransport(dates: dates) }),
            archiveDecoderClient: IsolatedDecoderClient(transportFactory: { GatedArchiveTransport() }),
            trashOperator: f.trash
        )
        _ = await two.openFolderAndWait(url: f.a, persistBookmark: false)
        two.viewMode = .browser
        dates.close()
        two.setBrowserSort(key: .exifDate, ascending: true)
        #expect(await waitUntil { dates.waitingCount == 2 })
        switch during {
        case .nothing: break
        case .ownFolder: await two.runBatchTrash(two.items("x1"))
        case .otherFolder: await one.runBatchTrash(one.items("x1"))
        case .severalFolders: for name in ["x1", "x2", "x3"] { await one.runBatchTrash(one.items(name)) }
        case .imageAndUndo:
            await two.runBatchTrash(two.items("img006.png"))
            await two.undoAndWait()
        }
        try await Task.sleep(for: .milliseconds(60))
        #expect(two.scanCoordinator.isReadingCaptureDates && two.captureDateResortCount == 0)
        dates.open()
        #expect(await waitUntil { two.captureDateResortCount == 1 })
        try await Task.sleep(for: .milliseconds(60))
        #expect(two.captureDateResortCount == 1 && !two.scanCoordinator.isReadingCaptureDates)
        #expect(dates.askedCount == 6)
        // Another folder ends the reading.
        dates.close()
        _ = await two.openFolderAndWait(url: f.b, persistBookmark: false)
        #expect(await waitUntil { dates.waitingCount == 2 })
        _ = await two.openFolderAndWait(url: f.nested, persistBookmark: false)
        dates.open()
        #expect(await waitUntil { !two.scanCoordinator.isReadingCaptureDates })
        #expect(dates.askedCount == 6 + 2 + 1)
    }

    @Test("Trashing a video or its folder from another tab while Rename is open does not reload the removed video (T183)", arguments: [false, true])
    func trashVideoOrFolderWhileRenameOpenDoesNotReloadVideo(trashFolder: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let videoURL = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: f.a)

        let one = await f.session(showing: trashFolder ? f.root : f.a)
        let two = await f.session(showing: f.a)
        let videoIndex = try #require(two.session.entries.firstIndex { $0.id == "clip.mp4" })
        two.selectEntry(at: videoIndex)
        #expect(two.session.currentEntry?.mediaKind == .video)
        #expect(await two.waitForVideoPlayer())
        #expect(two.videoController.player != nil)

        two.requestRename()
        #expect(two.isRenamePresented)
        #expect(two.videoController.player == nil)

        let change = trashFolder
            ? MacViewerModel.makeChange(directories: [f.root], removed: [f.a], added: [], changesContainers: true, origin: one.id, undoes: nil)
            : MacViewerModel.makeChange(directories: [f.a], removed: [videoURL], added: [], changesContainers: false, origin: one.id, undoes: nil)
        two.receive(change)

        #expect(!two.isRenamePresented)
        #expect(two.videoController.player == nil)
        #expect(two.videoController.activeURL == nil)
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

@Suite("027 Folder Refresh (T022, T023)", .serialized)
@MainActor
struct FolderRefreshTests {
    private final class ManualClock: @unchecked Sendable {
        struct Waiter {
            let id = UUID()
            let deadline: ContinuousClock.Instant
            let continuation: CheckedContinuation<Void, any Error>
        }

        private let lock = NSLock()
        private var current: ContinuousClock.Instant = .now
        private var waiters: [Waiter] = []

        var clock: PlaceOpeningClock {
            PlaceOpeningClock(
                now: { self.lock.withLock { self.current } },
                sleep: { duration in
                    let id = UUID()
                    try await withTaskCancellationHandler {
                        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
                            let resumeNow: Bool = self.lock.withLock {
                                let deadline = self.current.advanced(by: duration)
                                if deadline <= self.current { return true }
                                self.waiters.append(Waiter(deadline: deadline, continuation: cont))
                                return false
                            }
                            if resumeNow { cont.resume() }
                        }
                    } onCancel: {
                        let waiter: Waiter? = self.lock.withLock {
                            guard let idx = self.waiters.firstIndex(where: { $0.id == id }) else { return nil }
                            return self.waiters.remove(at: idx)
                        }
                        waiter?.continuation.resume(throwing: CancellationError())
                    }
                }
            )
        }

        func advance(by duration: Duration) {
            let ready: [Waiter] = lock.withLock {
                current = current.advanced(by: duration)
                let due = waiters.filter { $0.deadline <= current }
                waiters.removeAll { $0.deadline <= current }
                return due
            }
            for waiter in ready {
                waiter.continuation.resume()
            }
        }
    }

    @Test("Silent folder refresh keeps list, shows tab.waiting after 1 s, times out once after 30 s, and recovers")
    func silentRefreshNoticeAndSingleTimeout() async throws {
        let silent = SilentVolume()
        let f = try SessionFixture.build(locations: silent.access)
        defer { f.cleanUp() }
        let manual = ManualClock()
        let previousClock = MacViewerModel.openingNoticeClock
        MacViewerModel.openingNoticeClock = manual.clock
        defer { MacViewerModel.openingNoticeClock = previousClock }

        let model = await f.session(showing: f.a)
        await model.decodeTask?.value
        let before = model.entryNames
        var announcements: [String] = []
        let helperUnavailable = LocalizedStrings.message(for: .helperUnavailable, locale: model.settings.locale)
        model.gallery.announce = { text, _ in
            if text != helperUnavailable { announcements.append(text) }
        }

        silent.silence([f.a.lastPathComponent])
        model.relistCurrentFolder()
        #expect(await waitUntil { model.folderRefresh.readingSince != nil })
        #expect(model.folderRefreshNotice == nil)
        #expect(model.entryNames == before)

        manual.advance(by: .milliseconds(999))
        try await Task.sleep(for: .milliseconds(20))
        #expect(model.folderRefreshNotice == nil)

        manual.advance(by: .milliseconds(1))
        #expect(await waitUntil { model.folderRefreshNotice != nil })
        let expectedNotice = String(format: model.localized("tab.waiting"), f.a.lastPathComponent)
        #expect(model.folderRefreshNotice == expectedNotice)
        #expect(announcements == [expectedNotice])
        #expect(model.entryNames == before)

        manual.advance(by: .seconds(29))
        #expect(await waitUntil { model.relistTask == nil })
        #expect(model.folderRefresh.hasReported)
        #expect(model.diagnostic == .key("missing.noAnswer", name: f.a.lastPathComponent))
        #expect(model.entryNames == before)

        // Second timeout must not emit a duplicate message until a refresh succeeds.
        let timeoutText = String(format: model.localized("missing.noAnswer"), f.a.lastPathComponent)
        model.diagnostic = nil
        model.relistCurrentFolder()
        #expect(await waitUntil { model.folderRefresh.readingSince != nil })
        manual.advance(by: .seconds(30))
        #expect(await waitUntil { model.relistTask == nil })
        #expect(model.diagnosticMessage != timeoutText)

        // Once the volume answers, refresh succeeds and resets `hasReported`.
        silent.answer()
        model.relistCurrentFolder()
        #expect(await waitUntil { model.relistTask == nil && !model.folderRefresh.hasReported })
    }

    @Test("Hidden tab refresh announces nothing until shown")
    func hiddenTabRefreshAnnouncement() async throws {
        let silent = SilentVolume()
        let f = try SessionFixture.build(locations: silent.access)
        defer { f.cleanUp() }
        let manual = ManualClock()
        let previousClock = MacViewerModel.openingNoticeClock
        MacViewerModel.openingNoticeClock = manual.clock
        defer { MacViewerModel.openingNoticeClock = previousClock }

        let model = await f.session(showing: f.a)
        await model.decodeTask?.value
        var announcements: [String] = []
        model.gallery.announce = { text, priority in
            if priority == .low { announcements.append(text) }
        }

        silent.silence([f.a.lastPathComponent])
        model.relistCurrentFolder()
        #expect(await waitUntil { model.folderRefresh.readingSince != nil })
        model.hideTab()

        manual.advance(by: .seconds(1))
        #expect(await waitUntil { model.folderRefresh.isNoticeVisible })
        #expect(model.folderRefresh.isWaitingAnnouncementPending)
        #expect(announcements.isEmpty)

        model.isTabHidden = false
        model.announcePendingRefreshIfNeeded()
        #expect(!model.folderRefresh.isWaitingAnnouncementPending)
        #expect(announcements == [String(format: model.localized("tab.waiting"), f.a.lastPathComponent)])

        model.cancelFolderRefresh()
        silent.answer()
    }

    @Test("Refresh error keeps entries and cards and reports error.placeUnread once")
    func refreshErrorKeepsListAndReportsOnce() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        let entriesBefore = model.entryNames
        let cardsBefore = model.scanCoordinator.containers.map(\.id)
        try #require(!cardsBefore.isEmpty)

        // Seed initial state using working access first.
        let shouldFail = OSAllocatedUnfairLock(initialState: false)
        var toggleAccess = LocationAccess.direct
        toggleAccess.listFolder = { bookmark, path, recursive, sortMode, completion in
            if shouldFail.withLock({ $0 }) { completion(.failure(.readFailed)); return }
            LocationAccess.direct.listFolder(bookmark, path, recursive, sortMode, completion)
        }
        toggleAccess.itemKind = { bookmark, path, completion in
            if shouldFail.withLock({ $0 }) { completion(.success((.folder, path, path))); return }
            LocationAccess.direct.itemKind(bookmark, path, completion)
        }
        let ctx = ViewerAppContext(settingsStore: f.store, locationAccess: toggleAccess)
        let m = MacViewerModel(context: ctx, isolatedDecoderClient: model.isolatedDecoderClient, trashOperator: f.trash)
        _ = await m.openFolderAndWait(url: f.a, persistBookmark: false)
        #expect(m.entryNames == entriesBefore)
        #expect(m.scanCoordinator.containers.map(\.id) == cardsBefore)

        shouldFail.withLock { $0 = true }
        m.relistCurrentFolder()
        #expect(await waitUntil { m.relistTask == nil })
        #expect(m.entryNames == entriesBefore)
        #expect(m.scanCoordinator.containers.map(\.id) == cardsBefore)
        #expect(m.diagnostic == .key("error.placeUnread", name: f.a.lastPathComponent))
        #expect(m.folderRefresh.hasReported)

        let unreadText = String(format: model.localized("error.placeUnread"), f.a.lastPathComponent)
        m.diagnostic = nil
        m.relistCurrentFolder()
        #expect(await waitUntil { m.relistTask == nil })
        #expect(m.diagnosticMessage != unreadText)
    }

    @Test("Deleted folder outside app transitions to missing.notFound, leaves waiting opening alone, and recovers when back")
    func deletedFolderTransitionsToMissingAndRecovers() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        model.viewMode = .singleImage
        model.requestRename()
        #expect(model.isRenamePresented)

        // Start a waiting opening that must stay alive.
        let openingID = model.beginPlaceOpening(url: f.b, kind: .folder)
        try #require(openingID != nil)

        let movedAway = f.root.appendingPathComponent("A-moved-away")
        try FileManager.default.moveItem(at: f.a, to: movedAway)

        model.relistCurrentFolder()
        #expect(await waitUntil { model.missingLocation != nil })
        #expect(model.missingLocation?.reason == .notFound)
        #expect(model.missingLocation?.name == "A")
        #expect(model.madeFor?.url.lastPathComponent == "A")
        #expect(!model.isRenamePresented)
        #expect(model.videoController.player == nil)
        #expect(model.archiveOpening?.id == openingID)

        // Cancel the waiting opening, restore the folder, hide and show the tab to reopen.
        model.cancelActiveOpening()
        try FileManager.default.moveItem(at: movedAway, to: f.a)
        model.hideTab()
        model.showTab()
        #expect(await waitUntil { model.missingLocation == nil && model.entryNames == SessionFixture.names })
    }

    @Test("Empty folder at remembered mount path reports missing.noAnswer, never missing.notFound")
    func disconnectedMountPathReportsNoAnswer() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let mountDir = try GalleryFixtureBuilder.makeFolder("custom-mount", in: f.root)
        try GalleryFixtureBuilder.writeImage("keep.png", in: mountDir)

        let mountedNow = OSAllocatedUnfairLock(initialState: true)
        let volumes = MountedVolumes {
            if mountedNow.withLock({ $0 }) {
                return [
                    MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 0), isLocal: true),
                    MountedVolume(mountPath: mountDir.path, fsID: VolumeFSID(val0: 9, val1: 1), isLocal: false),
                ]
            }
            return [MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 0), isLocal: true)]
        }
        volumes.refresh()

        let context = ViewerAppContext(settingsStore: f.store, locationAccess: .direct)
        let model = MacViewerModel(context: context, isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { InProcessArchiveTransport() }), trashOperator: f.trash)
        model.mountedVolumes = volumes
        _ = await model.openFolderAndWait(url: mountDir, persistBookmark: false)
        model.mountedVolumes = volumes
        #expect(model.entryNames == ["keep.png"])

        // Simulate unmount leaving an empty mount directory behind.
        try FileManager.default.removeItem(at: mountDir.appendingPathComponent("keep.png"))
        mountedNow.withLock { $0 = false }

        model.relistCurrentFolder()
        #expect(await waitUntil { model.relistTask == nil })
        #expect(model.missingLocation == nil)
        #expect(model.entryNames == ["keep.png"])
        #expect(model.diagnostic == .key("missing.noAnswer", name: "custom-mount"))
    }

    @Test("Refresh notice layout fits in ko and en with a long name")
    func refreshNoticeLayout() throws {
        let longName = String(repeating: "아주긴폴더이름_VeryLongFolderName_", count: 6)
        for language in ["ko", "en"] {
            let bundle = try #require(Bundle.module(forLocalization: language))
            let text = String(format: bundle.localizedString(forKey: "tab.waiting", value: nil, table: nil), longName)
            let cancel = bundle.localizedString(forKey: "batch.cancel", value: nil, table: nil)
            let host = NSHostingView(rootView: ArchiveOpeningNotice(text: text, cancelTitle: cancel) {})
            host.frame = CGRect(x: 0, y: 0, width: 520, height: 80)
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.width <= 480 && host.fittingSize.height <= 60)
        }
    }

    @Test("Changing name sort mode or folder preview style on a silent folder does not block")
    func sortAndPreviewStyleDoNotBlockOnSilentFolder() async throws {
        let silent = SilentVolume()
        let f = try SessionFixture.build(locations: silent.access)
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        silent.silence([f.a.lastPathComponent])

        let start = ContinuousClock.now
        model.setNameSortMode(.finderStandard)
        model.updateGallerySettings { $0.folderPreviewStyle = .icon }
        #expect(start.duration(to: .now) < .milliseconds(200))

        model.cancelFolderRefresh()
        silent.answer()
    }

    @Test("30 s refresh timer pauses while waiting for a file operation")
    func refreshTimerPausesDuringFileOperation() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let manual = ManualClock()
        let previousClock = MacViewerModel.openingNoticeClock
        MacViewerModel.openingNoticeClock = manual.clock
        defer { MacViewerModel.openingNoticeClock = previousClock }

        let model = await f.session(showing: f.a)
        #expect(model.context.fileLock.acquire(by: model.id))

        model.relistCurrentFolder()
        try await Task.sleep(for: .milliseconds(30))
        manual.advance(by: .seconds(60))
        try await Task.sleep(for: .milliseconds(30))
        #expect(model.folderRefresh.readingSince == nil)
        #expect(model.folderRefreshNotice == nil)
        #expect(!model.folderRefresh.hasReported)
        #expect(model.relistTask != nil)

        model.context.fileLock.release(by: model.id)
        #expect(await waitUntil { model.relistTask == nil })
        #expect(!model.folderRefresh.hasReported)
    }

    @Test("Prompt stays open during refresh and refresh never replaces a waiting opening")
    func promptAndWaitingOpeningStayDuringRefresh() async throws {
        let silent = SilentVolume()
        let f = try SessionFixture.build(locations: silent.access)
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        model.requestRename()
        #expect(model.isRenamePresented)

        let openingID = model.beginPlaceOpening(url: f.b, kind: .folder)
        silent.silence([f.a.lastPathComponent])
        model.relistCurrentFolder()
        #expect(await waitUntil { model.folderRefresh.readingSince != nil })
        #expect(model.archiveOpening?.id == openingID)

        model.cancelFolderRefresh()
        model.cancelActiveOpening()
        silent.answer()
    }
}
