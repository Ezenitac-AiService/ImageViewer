import AppKit
import Foundation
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

    // MARK: Missing folder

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
