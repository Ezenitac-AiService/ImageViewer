import AppKit
import CoreVideo
import Foundation
import IOSurface
import Synchronization
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("017 Archive container flow (T020, contract C2)", .serialized)
@MainActor
struct ArchiveContainerFlowTests {
    private func setUp() async throws -> (GalleryFixtureBuilder.SiblingTree, MacViewerModel) {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        let model = GalleryTestModel.make(settingsDir: tree.root)
        _ = await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        return (tree, model)
    }

    @Test("Scope policy keeps the lease for in-root archives and releases it otherwise (R1)")
    func scopePolicy() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        #expect(!SecurityScopePolicy.shouldReleaseScope(openingArchive: tree.archiveB, authorizedRoot: tree.parent))
        #expect(SecurityScopePolicy.shouldReleaseScope(openingArchive: tree.archiveB, authorizedRoot: nil))
        let outside = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: outside) }
        #expect(SecurityScopePolicy.shouldReleaseScope(openingArchive: tree.archiveB, authorizedRoot: outside))
        #expect(model.authorizedParentRootURL?.path == tree.parent.path)
    }

    @Test("Folder → archive → ⌘↑ keeps the authorized root and restores the selection (SC-001)")
    func enterArchiveAndGoUp() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        await model.openContainer(try #require(ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent)), origin: .user)
        model.selectEntry(at: 1)
        let selectedBefore = model.session.currentEntry?.id

        await model.openContainer(try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent)), origin: .user)
        #expect(model.isArchiveSession)
        #expect(model.authorizedParentRootURL?.path == tree.parent.path)
        #expect(model.session.entries.map(\.id) == ["p1.png", "p2.png", "p10.png"])
        #expect(model.currentContainer?.breadcrumb(authorizedRoot: tree.parent).last?.name == "B.zip")

        await model.goUp()
        #expect(model.currentContainer == ContainerLocation.folder(tree.parent, authorizedRoot: tree.parent))
        #expect(model.authorizedParentRootURL?.path == tree.parent.path)

        await model.navigateBack()   // → B.zip
        await model.navigateBack()   // → A, selection restored
        #expect(model.currentContainer == ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent))
        #expect(model.session.currentEntry?.id == selectedBefore)
        #expect(model.gallery.history.canGoForward)
    }

    @Test("Cancelling the password restores the previous location and pushes no history")
    func passwordCancelRestores() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        await model.openContainer(try #require(ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent)), origin: .user)
        let historyCount = model.gallery.history.entries.count

        await model.openContainer(try #require(ContainerLocation.archive(tree.archiveC, authorizedRoot: tree.parent)), origin: .user)
        #expect(model.isArchivePasswordPresented)
        await model.cancelArchivePasswordAndRestore()
        #expect(!model.isArchivePasswordPresented)
        #expect(model.currentContainer == ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent))
        #expect(model.gallery.history.entries.count == historyCount)
    }

    @Test("Archive entries reject Rename, Move, Trash and Tag")
    func archiveIsReadOnly() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        await model.openContainer(try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent)), origin: .user)
        let readOnly = model.localized("error.archiveReadOnly")
        model.requestRename()
        #expect(!model.isRenamePresented && model.diagnosticMessage == readOnly)
        model.diagnosticMessage = nil
        model.requestMoveToTrash()
        #expect(model.trashConfirmation == nil && model.diagnosticMessage == readOnly)
        model.diagnosticMessage = nil
        await model.moveCurrentToFolderAsync(destinationFolderURL: tree.root)
        #expect(model.diagnosticMessage == readOnly)
        model.diagnosticMessage = nil
        await model.toggleColorTagAsync(.red)
        #expect(model.diagnosticMessage == readOnly)
    }

    @Test("Container jumps open the target's first image and show a notice naming it (FR-006)")
    func jumpOpensFirstImageWithNotice() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        await model.openContainer(try #require(ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent)), origin: .user)
        model.selectEntry(at: 1)
        await model.jumpContainer(.next)
        #expect(model.currentContainer == ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent))
        #expect(model.session.currentIndex == 0)
        #expect(model.gallery.notice?.text.contains("B.zip") == true)
    }

    @Test("Boundary advance: hint first, advance on the second press; cancel on an encrypted target returns to the last image")
    func boundaryAdvanceIntoEncrypted() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        await model.openContainer(try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent)), origin: .user)
        model.selectEntry(at: 2)  // last page

        await model.navigateItem(.next)
        #expect(model.gallery.arbiter.isArmed)
        #expect(model.isArchiveSession && model.session.currentIndex == 2)
        #expect(model.gallery.notice?.kind == .boundaryHint)
        #expect(model.gallery.notice?.text.contains("C.cbz") == true)

        await model.navigateItem(.next)
        #expect(model.currentContainer == ContainerLocation.archive(tree.archiveC, authorizedRoot: tree.parent))
        #expect(model.isArchivePasswordPresented)
        #expect(model.gallery.notice?.kind == .jumped)

        await model.cancelArchivePasswordAndRestore()
        #expect(model.currentContainer == ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent))
        #expect(model.session.currentEntry?.id == "p10.png")
    }

    @Test("Previous at the first image advances to the previous container's last image")
    func boundaryBackwardLandsOnLast() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        await model.openContainer(try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent)), origin: .user)
        model.selectEntry(at: 0)
        await model.navigateItem(.previous)
        await model.navigateItem(.previous)
        #expect(model.currentContainer == ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent))
        #expect(model.session.currentEntry?.id == "a2.png")
    }

    enum NotOpened: CaseIterable, Sendable { case cancelled, damaged, overtaken, unreadable, operationEnding }

    /// Lists folders as the reader does, but takes the right to read `folder` away on the `lockOnCall`-th
    /// listing so the opening itself fails with `sandboxAccessDenied` right after the search succeeds (`027` T013, T018).
    private static func lockingAccess(folder: URL?, lockOnCall: Int) -> LocationAccess {
        let calls = Mutex<Int>(0)
        var access = LocationAccess.direct
        access.listFolder = { bookmark, targetPath, recursive, sortMode, completion in
            if let folder, folder.lastPathComponent == URL(fileURLWithPath: targetPath, isDirectory: true).lastPathComponent {
                let count = calls.withLock { c -> Int in
                    c += 1
                    return c
                }
                if count >= lockOnCall {
                    try? FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
                }
            }
            LocationAccess.direct.listFolder(bookmark, targetPath, recursive, sortMode, completion)
        }
        return access
    }

    @Test("Nothing is said to be opened that is not shown, for the jump and the boundary (`019` T138)", arguments: NotOpened.allCases, [true, false])
    func saysOpenedOnlyWhenShown(reason: NotOpened, isJump: Bool) async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tree.folderA.path)
            try? FileManager.default.removeItem(at: tree.root)
        }
        let (gate, pictures) = (ArchiveGate(), ArchiveGate())
        pictures.close()
        let context = ViewerAppContext(
            settingsStore: SettingsStore(fileURL: tree.root.appendingPathComponent("settings.json")),
            locationAccess: Self.lockingAccess(folder: reason == .unreadable ? tree.folderA : nil, lockOnCall: isJump ? 2 : 3)
        )
        let model = MacViewerModel(
            context: context,
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { GatedArchiveTransport(gate: gate, pictures: pictures) }),
            archiveDecoderClient: IsolatedDecoderClient(transportFactory: { GatedArchiveTransport(gate: gate, pictures: pictures) })
        )
        model.gallery.arbiter = BoundaryAdvanceArbiter(clock: ManualClock())
        _ = await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        // B.zip lies after A, so an unreadable A is reached backwards.
        let direction: FolderNavigationDirection = reason == .unreadable ? .previous : .next
        let archive = ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent)
        let folder = ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent)
        let start = try #require(reason == .unreadable ? archive : folder)
        await model.openContainer(start, origin: .user)
        try #require(model.currentContainer == start)
        // The app looks at the target here, so that only the opening itself can fail afterwards.
        if isJump {
            _ = await model.gallery.navigator.adjacent(from: start, root: tree.parent, direction: direction, naturalSortMode: model.settings.naturalSortMode)
        } else {
            model.selectEntry(at: direction == .next ? model.session.entries.count - 1 : 0)
            await model.navigateItem(direction)
            try #require(model.gallery.arbiter.isArmed)
        }
        var spoken: [String] = []
        model.gallery.announce = { text, _ in spoken.append(text) }
        model.gallery.clearNotice()
        try await model.receivePictureMessage(from: pictures)
        model.diagnosticMessage = nil

        switch reason {
        case .damaged: try GalleryFixtureBuilder.corruptZip().write(to: tree.archiveB)
        case .operationEnding: model.isFinishingOperation = true
        case .cancelled, .overtaken: gate.close()
        case .unreadable: break
        }
        let opening = Task { if isJump { await model.jumpContainer(direction) } else { await model.navigateItem(direction) } }
        if reason == .cancelled || reason == .overtaken {
            #expect(await waitUntil { gate.waitingCount > 0 })
            if reason == .cancelled { model.cancelArchiveOpening() }
            else { _ = model.openFolder(url: tree.folderF, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent) }
            gate.open()
        }
        await opening.value
        _ = await model.folderOpeningTask?.value

        let other = try #require(ContainerLocation.folder(tree.folderF, authorizedRoot: tree.parent))
        let expected: ContainerLocation = reason == .overtaken ? other : start
        #expect(model.currentContainer == expected)
        let message: String? = switch reason {
        case .cancelled, .overtaken: nil
        case .damaged: model.localized("error.archiveCorrupt")
        case .unreadable: LocalizedStrings.message(for: .sandboxAccessDenied, locale: model.settings.locale)
        case .operationEnding: model.localized("batch.busy")
        }
        #expect(model.diagnosticMessage == message)
        // Only messages are said (T139): the one of this case, and that this transport cannot decode the pictures.
        let messages = [message, LocalizedStrings.message(for: .helperUnavailable, locale: model.settings.locale)]
        #expect(model.gallery.notice == nil && spoken.allSatisfy(messages.contains), "\(spoken)")
    }

    // MARK: A prompt while the next folder or archive is looked for (`019` T170)

    enum Waiting: CaseIterable, Sendable { case jump, boundary, sideButton }
    enum Meanwhile: CaseIterable, Sendable {
        case rename, trash, batchTrash, newFolder
        case cancelledRename, confirmedRename, confirmedTrash
        case typing, otherFolder, nothing

        var leavesPrompt: Bool { [.rename, .trash, .batchTrash, .newFolder].contains(self) }
    }

    /// Shows `A`. The next location with images is `B.zip`, or the folder `D` when `B.zip` is damaged; the archives in
    /// between are read only when `gate` lets them.
    private func waiting(damaged: Bool = false, pictures: ArchiveGate = ArchiveGate()) async throws -> (GalleryFixtureBuilder.SiblingTree, ArchiveGate, MacViewerModel, FolderTrashOperator) {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        if damaged {
            try GalleryFixtureBuilder.corruptZip().write(to: tree.archiveB)
            try FileManager.default.removeItem(at: tree.archiveC)
            try GalleryFixtureBuilder.writeImage("d1.png", in: tree.folderD)
        }
        let gate = ArchiveGate()
        let trash = FolderTrashOperator(trash: try GalleryFixtureBuilder.makeFolder("FakeTrash", in: tree.root))
        let context = ViewerAppContext(
            settingsStore: SettingsStore(fileURL: tree.root.appendingPathComponent("settings.json")),
            locationAccess: .direct
        )
        let model = MacViewerModel(
            context: context,
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { GatedArchiveTransport(gate: gate, pictures: pictures) }),
            archiveDecoderClient: IsolatedDecoderClient(transportFactory: { GatedArchiveTransport(gate: gate, pictures: pictures) }),
            trashOperator: trash,
            archiveQualifier: XPCArchiveQualifier(client: IsolatedDecoderClient(transportFactory: { GatedArchiveTransport(gate: gate, pictures: pictures) }))
        )
        model.settings.containerBoundaryBehavior = .autoAdvance
        _ = await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, authorizedParentRoot: tree.parent)
        model.selectEntry(at: 1)
        gate.close()
        return (tree, gate, model, trash)
    }

    @Test("A move that waits for an archive is given up by a prompt, a file operation, and another folder, also when they are over by then",
          arguments: Waiting.allCases, Meanwhile.allCases)
    func waitingMove(waiting kind: Waiting, meanwhile: Meanwhile) async throws {
        let (tree, gate, model, trash) = try await waiting(damaged: true)
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let start = try #require(model.currentContainer)
        let next = try #require(ContainerLocation.folder(tree.folderD, authorizedRoot: tree.parent))
        let other = try #require(ContainerLocation.folder(tree.folderF, authorizedRoot: tree.parent))
        let move = Task {
            switch kind {
            case .jump: await model.jumpContainer(.next)
            case .boundary: await model.navigateItem(.next)
            case .sideButton: await model.handleSideButton(.next)
            }
        }
        #expect(await waitUntil { gate.waitingCount == 1 })
        await model.decodeTask?.value  // its message would replace the one of the move
        model.diagnosticMessage = nil
        switch meanwhile {
        case .rename: model.requestRename()
        case .trash: model.requestMoveToTrash()
        case .batchTrash: await model.requestBatchTrash(model.browserItems)
        case .newFolder: model.requestNewFolderFromSelection(model.browserItems)
        case .cancelledRename:
            model.requestRename()
            model.cancelRename()
        case .confirmedRename:
            model.requestRename()
            model.renameBaseNameInput = "new"
            await model.confirmRenameAsync()
        case .confirmedTrash:
            model.settings.confirmBeforeTrash = false
            model.requestMoveToTrash()
            await model.waitForActiveFileCommand()
        case .otherFolder: await model.openContainer(other, origin: .user)
        case .typing: model.isTextInputFocused = true
        case .nothing: break
        }
        #expect(model.hasOpenPrompt == meanwhile.leavesPrompt)
        if meanwhile.leavesPrompt || meanwhile == .cancelledRename {
            #expect(model.diagnosticMessage == model.localized("container.givenUp"))
        }
        let (undo, trashed) = (model.lastUndoableAction != nil, trash.trashedNames)
        model.settings.confirmBeforeTrash = false
        gate.open()
        await move.value
        #expect(model.currentContainer == (meanwhile == .nothing ? next : meanwhile == .otherFolder ? other : start))
        #expect(model.hasOpenPrompt == meanwhile.leavesPrompt && (model.gallery.notice?.kind == .jumped) == (meanwhile == .nothing))
        #expect((model.lastUndoableAction != nil) == undo && undo == [.confirmedRename, .confirmedTrash].contains(meanwhile))
        // The next Backspace is meant for the prompt.
        if meanwhile.leavesPrompt { #expect(!model.handleDeleteKey()) }
        try await Task.sleep(for: .milliseconds(20))
        #expect(try trash.trashedNames == trashed && FileManager.default.contentsOfDirectory(atPath: tree.folderD.path) == ["d1.png"])
    }

    @Test("A jump to an archive is given up by a prompt also while the archive is read a second time to be shown", arguments: [true, false])
    func waitingSecondReading(isJump: Bool) async throws {
        let (tree, gate, model, _) = try await waiting()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let start = model.currentContainer
        let move = Task { if isJump { await model.jumpContainer(.next) } else { await model.navigateItem(.next) } }
        #expect(await waitUntil { gate.waitingCount == 1 })
        gate.openFirst()
        #expect(await waitUntil { gate.waitingCount == 1 && model.isOpeningArchive })
        model.requestRename()
        #expect(!model.isOpeningArchive && model.diagnosticMessage == String(format: model.localized("archive.opening.givenUp"), "B.zip"))
        gate.open()
        await move.value
        #expect(model.isRenamePresented && model.currentContainer == start && model.gallery.notice == nil)
    }

    @Test("An archive opened during the look for the next one wins")
    func waitingAndLaterOpening() async throws {
        let (tree, gate, model, _) = try await waiting()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let move = Task { await model.jumpContainer(.next) }
        #expect(await waitUntil { gate.waitingCount == 1 })
        model.openArchive(url: tree.archiveC, acquireSecurityScope: false, authorizedRoot: tree.parent, selectedItemID: nil)
        #expect(await waitUntil { gate.waitingCount == 2 })
        gate.openFirst()
        await move.value
        #expect(model.archiveOpening?.name == "C.cbz")
        gate.open()
        #expect(await waitUntil { !model.isOpeningArchive })
        #expect(model.currentContainer?.displayName == "C.cbz")
    }

    @Test("A press at the last picture does nothing when another picture is shown by the time the next folder is found")
    func waitingAndOtherPicture() async throws {
        let (tree, gate, model, _) = try await waiting()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let start = model.currentContainer
        let press = Task { await model.navigateItem(.next) }
        #expect(await waitUntil { gate.waitingCount == 1 })
        model.selectEntry(at: 0)
        gate.open()
        await press.value
        #expect(model.currentContainer == start && model.session.currentIndex == 0)
    }

    enum Press: CaseIterable, Sendable { case first, twoAtOnce, twoWithStop, second, secondTooLate }

    @Test("A press at the last picture that a prompt gives up says so only when it would have gone on", arguments: Press.allCases)
    func waitingHint(press: Press) async throws {
        let (tree, gate, model, _) = try await waiting()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let clock = ManualClock()
        model.gallery.arbiter = BoundaryAdvanceArbiter(clock: clock)
        model.settings.containerBoundaryBehavior = press == .twoWithStop ? .stop : .confirmThenAdvance
        let start = model.currentContainer
        if press == .second || press == .secondTooLate {
            gate.open()
            await model.navigateItem(.next)
            #expect(model.gallery.arbiter.isArmed)
            // Each archive is read once for the look. This one lies in between and is damaged, so the next one stays the same.
            try GalleryFixtureBuilder.corruptZip().write(to: tree.parent.appendingPathComponent("AA.zip"))
            if press == .secondTooLate { clock.advance(by: .seconds(3)) }
            gate.close()
        }
        let presses = (0..<([.twoAtOnce, .twoWithStop].contains(press) ? 2 : 1)).map { _ in Task { await model.navigateItem(.next) } }
        #expect(await waitUntil { gate.waitingCount == presses.count })
        await model.decodeTask?.value
        model.diagnosticMessage = nil
        model.requestRename()
        #expect((model.diagnosticMessage == model.localized("container.givenUp")) == [.twoAtOnce, .second].contains(press))
        gate.open()
        for press in presses { await press.value }
        #expect(!model.gallery.arbiter.isArmed && model.isRenamePresented && model.currentContainer == start)
    }

    @Test("A jump started while an archive is opening cancels the earlier opening (contract C1, `027` T018)")
    func waitingBehindOpening() async throws {
        let (tree, gate, model, _) = try await waiting()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let late = try GalleryFixtureBuilder.writeArchive("G.zip", in: tree.parent, data: GalleryFixtureBuilder.imageZip())
        let shown = try #require(ContainerLocation.archive(late, authorizedRoot: tree.parent))
        let nextB = try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent))
        let opening = Task { await model.openContainer(shown, origin: .user) }
        #expect(await waitUntil { gate.waitingCount == 1 && model.isOpeningArchive })
        let jump = Task { await model.jumpContainer(.next) }
        #expect(await waitUntil { gate.waitingCount == 2 && model.archiveOpening?.kind == .search })
        gate.openFirst()
        await opening.value
        #expect(model.currentContainer != shown)
        gate.open()
        await jump.value
        #expect(model.currentContainer == nextB)
    }

    enum OnItsWay: CaseIterable, Sendable { case returning, laterArchive, jump, emptyFolder, damaged, cancelled, vainJump, hint, hiddenTab, slideshow }

    @Test("The password prompt that opens by itself gives up nothing: it waits for what is being opened, and comes when that shows nothing",
          arguments: OnItsWay.allCases)
    func passwordWaits(for kind: OnItsWay) async throws {
        let (tree, gate, model, _) = try await waiting()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let b = try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent))
        let c = try #require(ContainerLocation.archive(tree.archiveC, authorizedRoot: tree.parent))
        let f = try #require(ContainerLocation.folder(tree.folderF, authorizedRoot: tree.parent))
        if kind == .vainJump { try FileManager.default.removeItem(at: tree.folderF) }
        gate.open()
        await model.openContainer(b, origin: .user)
        await model.openContainer(c, origin: .user)
        #expect(model.isArchivePasswordPresented && model.archivePasswordError == nil)
        gate.close()
        if kind == .returning {
            model.cancelArchivePasswordPrompt()
            #expect(await waitUntil { gate.waitingCount == 1 && model.isOpeningArchive })
            await model.navigateItem(.next)
        } else {
            model.submitArchivePassword("wrong")
            if kind == .slideshow { model.toggleSlideshow() }
            if kind == .hint {
                model.settings.containerBoundaryBehavior = .confirmThenAdvance
                model.selectEntry(at: model.session.entries.count - 1)
            }
        }
        let later = Task {
            switch kind {
            case .returning, .slideshow: break
            case .laterArchive, .cancelled, .emptyFolder: await model.openContainer(b, origin: .user)
            case .damaged, .hiddenTab: await model.openContainer(ContainerLocation.archive(tree.archiveE, authorizedRoot: tree.parent)!, origin: .user)
            case .jump, .vainJump: await model.jumpContainer(.next)
            case .hint: await model.navigateItem(.next)
            }
        }
        if kind != .slideshow { #expect(await waitUntil { gate.waitingCount == 1 }) }
        await model.decodeTask?.value
        #expect(model.isArchivePasswordPresented == (kind == .slideshow) && !model.session.isSlideshowActive)
        if kind == .cancelled {
            model.cancelArchiveOpening()
            #expect(model.isArchivePasswordPresented)  // at once, not when the reading ends
        }
        if kind == .emptyFolder { _ = await model.openFolderAndWait(url: tree.folderD, persistBookmark: false, authorizedParentRoot: tree.parent) }
        if kind == .hiddenTab { model.hideTab() }
        gate.open()
        await later.value
        #expect(await waitUntil { !model.isOpeningArchive })
        if kind == .hiddenTab {
            #expect(!model.isArchivePasswordPresented)
            model.showTab()
            await model.decodeTask?.value
        }
        #expect(model.diagnosticMessage != String(format: model.localized("archive.opening.givenUp"), "B.zip"))
        switch kind {
        case .returning, .laterArchive: #expect(model.currentContainer == b && !model.isArchivePasswordPresented)
        case .jump: #expect(model.currentContainer == f && !model.isArchivePasswordPresented)
        case .emptyFolder: #expect(model.session.entries.isEmpty && !model.isArchivePasswordPresented)
        case .damaged, .cancelled, .vainJump, .hint, .hiddenTab, .slideshow:
            #expect(model.currentContainer == c && model.archivePasswordError == model.localized("error.archiveWrongPassword"))
            #expect(model.isArchivePasswordPresented)
        }
    }

    @Test("The password prompt does not come for a picture that is not the current one any more")
    func passwordOfOtherPicture() async throws {
        let pictures = ArchiveGate()
        let (tree, gate, model, _) = try await waiting(pictures: pictures)
        defer { try? FileManager.default.removeItem(at: tree.root) }
        gate.open()
        await model.openContainer(ContainerLocation.archive(tree.archiveC, authorizedRoot: tree.parent)!, origin: .user)
        gate.close()
        model.submitArchivePassword("wrong")
        let opening = Task { await model.openContainer(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent)!, origin: .user) }
        #expect(await waitUntil { gate.waitingCount == 1 })
        await model.decodeTask?.value
        pictures.close()
        model.selectEntry(at: 1)
        #expect(await waitUntil { pictures.waitingCount == 1 })
        model.cancelArchiveOpening()
        #expect(!model.isArchivePasswordPresented)
        pictures.open()
        await model.decodeTask?.value
        #expect(model.isArchivePasswordPresented)
        gate.open()
        await opening.value
    }

    @Test("The error of a picture is shown when the message of a given-up move is gone by the time it cannot be decoded")
    func errorAfterMessage() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let (gate, pictures) = (ArchiveGate(), ArchiveGate())
        let transport = GatedArchiveTransport(gate: gate, pictures: pictures)
        let model = MacViewerModel(context: f.context, isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { transport }),
                                   trashOperator: f.trash, clipboardPresenter: RevealRecorder())
        gate.close()
        pictures.close()
        _ = await model.openFolderAndWait(url: f.a, persistBookmark: false)
        #expect(await waitUntil { pictures.waitingCount == 1 })
        let opening = Task { await model.openContainer(ContainerLocation.archive(f.archive, authorizedRoot: f.a)!, origin: .user) }
        #expect(await waitUntil { model.isOpeningArchive })
        let other = try #require(model.session.entries.last)
        #expect(other.id != model.session.currentEntry?.id)
        model.requestRename(other)
        #expect(model.diagnosticMessage != nil)
        model.renameBaseNameInput = "renamed"
        await model.confirmRenameAsync()  // takes the message away and does not decode the picture again
        #expect(!model.isRenamePresented && model.diagnosticMessage == nil)
        pictures.open()
        await model.decodeTask?.value
        #expect(model.diagnosticMessage == LocalizedStrings.message(for: .helperUnavailable, locale: model.settings.locale))
        gate.open()
        await opening.value
    }

    @Test("The message of a move that was given up stays when the picture is decoded late", arguments: [true, false])
    func messageStays(isDecoded: Bool) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let (gate, pictures) = (ArchiveGate(), ArchiveGate())
        let decoder: any DecoderXPCTransport = isDecoded ? CountingDecodeTransport() : InProcessArchiveTransport()
        let transport = GatedArchiveTransport(gate: gate, pictures: pictures, decoder: decoder)
        let model = MacViewerModel(context: f.context, isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { transport }),
                                   trashOperator: f.trash, clipboardPresenter: RevealRecorder())
        gate.close()
        pictures.close()
        _ = await model.openFolderAndWait(url: f.a, persistBookmark: false)
        #expect(await waitUntil { pictures.waitingCount == 1 })
        let opening = Task { await model.openContainer(ContainerLocation.archive(f.archive, authorizedRoot: f.a)!, origin: .user) }
        #expect(await waitUntil { model.isOpeningArchive })
        model.requestRename()
        let message = try #require(model.diagnosticMessage)
        pictures.openFirst()
        await model.decodeTask?.value
        #expect(model.diagnosticMessage == message && (model.currentSurface != nil) == isDecoded)
        // The next picture takes the message away.
        model.cancelRename()
        pictures.open()
        model.selectEntry(at: 1)
        await model.decodeTask?.value
        #expect(model.diagnosticMessage != message)
        gate.open()
        await opening.value
    }

    @Test("Side buttons follow mouseSideButtonAction (Q18)")
    func sideButtons() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        await model.openContainer(try #require(ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent)), origin: .user)

        await model.handleSideButton(.next)   // default: container jump
        #expect(model.currentContainer == ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent))

        model.settings.mouseSideButtonAction = .history
        await model.handleSideButton(.previous)  // history Back
        #expect(model.currentContainer == ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent))
    }

    @Test("Single-file mode shows the Grant Folder Access hint and enumerates nothing (Q25)")
    func singleFileMode() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        model.openSingleFile(url: tree.folderA.appendingPathComponent("a1.png"))
        await model.jumpContainer(.next)
        await model.goUp()
        #expect(model.currentContainer == nil)
        #expect(model.session.entries.count == 1)
        #expect(model.gallery.notice?.kind == .needsFolderAccess)
        #expect(model.gallery.notice?.text == model.localized("container.grantFolderAccess"))
    }

    @Test("Cancelling an open Rename prompt on a video still reloads it (O2, T183)")
    func cancelOpenRenameReloadsVideo() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let videoURL = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: tree.folderA)
        _ = await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false)
        let videoIndex = try #require(model.session.entries.firstIndex { $0.id == "clip.mp4" })
        model.selectEntry(at: videoIndex)
        _ = await model.waitForVideoPlayer()
        #expect(model.session.currentEntry?.mediaKind == .video)
        #expect(model.videoController.player != nil)

        model.requestRename()
        #expect(model.isRenamePresented)
        #expect(model.videoController.player == nil)

        model.cancelRename()
        _ = await model.waitForVideoPlayer()
        #expect(!model.isRenamePresented)
        #expect(model.videoController.activeURL?.lastPathComponent == videoURL.lastPathComponent)
        #expect(model.videoController.player != nil)
    }

    @Test("Cancelling an archive open or failing to open an unreadable folder does not reload a playing video (O10, T183)")
    func closingPromptsDoesNotReloadPlayingVideo() async throws {
        let (tree, gate, model, _) = try await waiting()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tree.folderD.path)
            try? FileManager.default.removeItem(at: tree.root)
        }
        _ = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: tree.folderA)
        _ = await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent)
        let videoIndex = try #require(model.session.entries.firstIndex { $0.id == "clip.mp4" })
        model.selectEntry(at: videoIndex)
        _ = await model.waitForVideoPlayer()
        let originalPlayer = try #require(model.videoController.player)

        let archiveB = try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent))
        let opening = Task { await model.openContainer(archiveB, origin: .user) }
        #expect(await waitUntil { gate.waitingCount == 1 })
        model.cancelArchiveOpening()
        gate.open()
        await opening.value
        #expect(model.videoController.player === originalPlayer)

        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: tree.folderD.path)
        let opened = await model.openFolderAndWait(url: tree.folderD, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent)
        if opened {
            // Running as root bypasses POSIX 000; skip only the unreadable assertion in that case.
            return
        }
        #expect(model.videoController.player === originalPlayer)
    }

    @Test("Failed folder open reloads video when it closed an open Rename prompt (T190)")
    func failedFolderOpenReloadsVideoAfterClosingRename() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let videoURL = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: tree.folderA)
        _ = await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent)
        let videoIndex = try #require(model.session.entries.firstIndex { $0.id == "clip.mp4" })
        model.selectEntry(at: videoIndex)
        _ = await model.waitForVideoPlayer()
        #expect(model.videoController.player != nil)

        model.requestRename()
        #expect(model.isRenamePresented)
        #expect(model.videoController.player == nil)

        let missingFolder = tree.parent.appendingPathComponent("DoesNotExist")
        let opened = await model.openFolderAndWait(url: missingFolder, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent)
        #expect(!opened)
        #expect(!model.isRenamePresented)
        _ = await model.waitForVideoPlayer()
        #expect(model.videoController.activeURL?.lastPathComponent == videoURL.lastPathComponent)
        #expect(model.videoController.player != nil)
        #expect(model.diagnosticMessage == String(format: model.localized("missing.notFound"), missingFolder.lastPathComponent))
    }

    @Test("Failed damaged archive open reloads video when it closed an open Rename prompt (T190)")
    func damagedArchiveOpenReloadsVideoAfterClosingRename() async throws {
        let (tree, gate, model, _) = try await waiting(damaged: true)
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let videoURL = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: tree.folderA)
        _ = await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent)
        let videoIndex = try #require(model.session.entries.firstIndex { $0.id == "clip.mp4" })
        model.selectEntry(at: videoIndex)
        _ = await model.waitForVideoPlayer()
        #expect(model.videoController.player != nil)

        model.requestRename()
        #expect(model.isRenamePresented)
        #expect(model.videoController.player == nil)

        let archiveB = try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent))
        gate.open()
        await model.openContainer(archiveB, origin: .user)
        #expect(!model.isRenamePresented)
        _ = await model.waitForVideoPlayer()
        #expect(model.videoController.activeURL?.lastPathComponent == videoURL.lastPathComponent)
        #expect(model.videoController.player != nil)
        #expect(model.diagnosticMessage == model.localized("error.archiveCorrupt"))
    }

    @Test("A cancelled opening does not touch the video that is shown again meanwhile (T190)")
    func cancelledOpeningKeepsPausedVideo() async throws {
        let (tree, gate, model, _) = try await waiting()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        _ = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: tree.folderA)
        _ = await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent)
        let index = try #require(model.session.entries.firstIndex { $0.id == "clip.mp4" })
        model.selectEntry(at: index)
        model.requestRename()
        let archive = try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent))
        let opening = Task { await model.openContainer(archive, origin: .user) }
        #expect(await waitUntil { gate.waitingCount == 1 })
        model.selectEntry(at: index == 0 ? 1 : 0)
        model.selectEntry(at: index)
        _ = await model.waitForVideoPlayer()
        if model.videoController.isPlaying { model.videoController.togglePlayPause() }
        let player = try #require(model.videoController.player)
        model.cancelArchiveOpening()
        #expect(model.videoController.player === player && !model.videoController.isPlaying)
        gate.open()
        _ = await opening.value
    }

    @Test("The video stays when Move to Trash is refused, without the question and after it (T190)", arguments: [false, true])
    func refusedTrashKeepsVideo(asks: Bool) async throws {
        let (tree, gate, model, trash) = try await waiting()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        gate.open()
        _ = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: tree.folderA)
        _ = await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent)
        model.selectEntry(at: try #require(model.session.entries.firstIndex { $0.id == "clip.mp4" }))
        model.settings.confirmBeforeTrash = asks
        var opening: Task<Void, Never>?
        if asks {
            model.requestMoveToTrash()
            #expect(model.trashConfirmation != nil)
            #expect(model.context.fileLock.acquire(by: UUID()))  // another window works now
            await model.confirmMoveToTrashAsync()
        } else {
            gate.close()
            let archive = try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent))
            opening = Task { _ = await model.openContainer(archive, origin: .user) }
            #expect(await waitUntil { gate.waitingCount == 1 })
            model.requestMoveToTrash()
            await model.waitForActiveFileCommand()
        }
        let message = model.diagnosticMessage
        #expect(message != nil && trash.trashedNames.isEmpty)
        _ = await model.waitForVideoPlayer()
        #expect(model.session.currentEntry?.id == "clip.mp4" && model.videoController.player != nil)
        model.cancelArchiveOpening()
        gate.open()
        await opening?.value
    }

    enum EndOfOpening: CaseIterable, Sendable { case newFolderPrompt, trashPrompt, renamePrompt, failedFolder, nothingOpening }

    @Test("The video that Rename put away returns when a prompt or a failed opening ends the opening that followed (T190)",
          arguments: EndOfOpening.allCases)
    func videoReturnsAfterEndedOpening(by end: EndOfOpening) async throws {
        let (tree, gate, model, _) = try await waiting()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        _ = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: tree.folderA)
        _ = await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent)
        model.selectEntry(at: try #require(model.session.entries.firstIndex { $0.id == "clip.mp4" }))
        var opening: Task<Void, Never>?
        if end != .nothingOpening {
            model.requestRename()
            let archive = try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent))
            opening = Task { _ = await model.openContainer(archive, origin: .user) }
            #expect(await waitUntil { gate.waitingCount == 1 })
        }
        switch end {
        case .newFolderPrompt:
            model.requestNewFolderFromSelection(model.browserItems.filter { $0.entry != nil })
            #expect(model.newFolderPrompt != nil && !model.videoController.isPlaying)
            model.cancelNewFolderPrompt()
        case .trashPrompt, .nothingOpening:
            model.requestMoveToTrash()
            #expect(model.trashConfirmation != nil && model.videoController.player == nil)
            model.cancelTrashConfirmation()
        case .renamePrompt:
            model.requestRename()
            #expect(model.isRenamePresented && model.videoController.player == nil)
            model.cancelRename()
        case .failedFolder:
            #expect(!(await model.openFolderAndWait(url: tree.parent.appendingPathComponent("none"), persistBookmark: false, acquireSecurityScope: false,
                                                    authorizedParentRoot: tree.parent)))
        }
        #expect(!model.isOpeningArchive)
        _ = await model.waitForVideoPlayer()
        #expect(!model.isOpeningArchive && model.videoController.player != nil)
        gate.open()
        await opening?.value
        #expect(model.session.currentEntry?.id == "clip.mp4" && model.videoController.player != nil)
    }

    @Test("Cancelling a slow archive open or password prompt reloads video when it closed Rename (T190)")
    func cancellingArchiveOpenReloadsVideoAfterClosingRename() async throws {
        let (tree, gate, model, _) = try await waiting()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let videoURL = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: tree.folderA)
        _ = await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent)
        let videoIndex = try #require(model.session.entries.firstIndex { $0.id == "clip.mp4" })
        model.selectEntry(at: videoIndex)
        _ = await model.waitForVideoPlayer()
        #expect(model.videoController.player != nil)

        // 1. Cancel slow archive open
        model.requestRename()
        #expect(model.isRenamePresented)
        #expect(model.videoController.player == nil)

        let archiveB = try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent))
        let opening = Task { await model.openContainer(archiveB, origin: .user) }
        #expect(await waitUntil { gate.waitingCount == 1 })
        model.cancelArchiveOpening()
        gate.open()
        await opening.value
        #expect(!model.isRenamePresented)
        _ = await model.waitForVideoPlayer()
        #expect(model.videoController.activeURL?.lastPathComponent == videoURL.lastPathComponent)
        #expect(model.videoController.player != nil)

        // 2. Cancel password prompt on encrypted archive
        model.requestRename()
        #expect(model.isRenamePresented)
        #expect(model.videoController.player == nil)

        let archiveC = try #require(ContainerLocation.archive(tree.archiveC, authorizedRoot: tree.parent))
        await model.openContainer(archiveC, origin: .user)
        #expect(model.isArchivePasswordPresented)
        await model.cancelArchivePasswordAndRestore()
        #expect(!model.isArchivePasswordPresented)
        _ = await model.waitForVideoPlayer()
        #expect(model.videoController.activeURL?.lastPathComponent == videoURL.lastPathComponent)
        #expect(model.videoController.player != nil)
    }

    @Test("InProcessArchiveTransport preserves fileReadFailed and corrupt archive stays decodeFailed (T057)")
    func inProcessArchiveTransportPreservesReadError() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let transport = InProcessArchiveTransport()

        let closedHandle = try FileHandle(forReadingFrom: tree.archiveB)
        try closedHandle.close()
        await #expect(throws: ViewerError.fileReadFailed) {
            _ = try await transport.indexArchive(generationID: 1, fileHandle: closedHandle, maxEntries: 100, sortMode: .windowsCompatible)
        }

        try GalleryFixtureBuilder.corruptZip().write(to: tree.archiveB)
        let corruptHandle = try FileHandle(forReadingFrom: tree.archiveB)
        defer { try? corruptHandle.close() }
        await #expect(throws: ViewerError.decodeFailed) {
            _ = try await transport.indexArchive(generationID: 2, fileHandle: corruptHandle, maxEntries: 100, sortMode: .windowsCompatible)
        }
    }

    @Test("Encrypted archive entry with wrong generation maps to helperCrashed and never prompts for password (T057)")
    func encryptedArchiveWrongGenerationDoesNotPromptForPassword() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let client = IsolatedDecoderClient { WrongGenerationArchiveTransport() }
        let context = ViewerAppContext(
            settingsStore: SettingsStore(fileURL: tree.root.appendingPathComponent("settings.json")),
            locationAccess: .direct
        )
        let model = MacViewerModel(
            context: context,
            isolatedDecoderClient: client
        )
        let desc = ArchiveEntryDescriptor(
            id: "secret.png",
            displayName: "secret.png",
            localHeaderOffset: 0,
            compressedSize: 10,
            uncompressedSize: 10,
            compressionMethod: 0,
            generalPurposeFlags: 1,
            crc32: 0
        )
        _ = await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false)
        model.session = ViewerSession(
            accessMode: model.session.accessMode,
            entries: [ImageEntry(id: desc.id, url: tree.archiveC, detectedFormat: nil, fileSizeBytes: 10, archiveDescriptor: desc)],
            currentIndex: 0
        )
        model.scheduleDecode(url: tree.archiveC, isSlideshowAdvance: false)
        await model.decodeTask?.value

        #expect(!model.isArchivePasswordPresented)
        #expect(model.diagnosticMessage == LocalizedStrings.message(for: .helperCrashed, locale: model.settings.locale))
    }
}

private final class WrongGenerationArchiveTransport: DecoderXPCTransport, @unchecked Sendable {
    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
        throw ViewerError.helperUnavailable
    }
    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }
    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }
    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
        throw ViewerError.helperUnavailable
    }
    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        let props: [IOSurfacePropertyKey: Any] = [.width: 8, .height: 8, .pixelFormat: kCVPixelFormatType_32BGRA, .bytesPerElement: 4]
        let surface = IOSurface(properties: props)!
        let meta = DecodedFrameMetadata(
            generationID: generationID &+ 99,
            format: .png,
            pixelWidth: 8,
            pixelHeight: 8,
            frameCount: 1,
            fileSizeBytes: 64,
            exifOrientation: .up,
            frameDurationSeconds: 0.1,
            colorSpace: ColorSpacePayload(canonicalName: "kCGColorSpaceSRGB", iccProfileData: nil),
            declaredPixelFormat: .bgra8
        )
        return IsolatedDecodedFrame(surface: surface, metadata: meta)
    }
    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }
    func invalidate() async {}
}

@Suite("017 Gallery key map (T027, Q18)")
struct GalleryKeyMapTests {
    @Test("A jumps to the previous container and D to the next; other keys pass through")
    func keyMap() {
        #expect(GalleryKeyMap.containerJumpDirection(for: "a") == .previous)
        #expect(GalleryKeyMap.containerJumpDirection(for: "D") == .next)
        #expect(GalleryKeyMap.containerJumpDirection(for: "s") == nil)
        #expect(GalleryKeyMap.containerJumpDirection(for: nil) == nil)
    }
}

@Suite("017 Boundary hint disarms on other input (T072, FR-005 Q17)", .serialized)
@MainActor
struct BoundaryDisarmTests {
    private func armedAtEndOfB() async throws -> (GalleryFixtureBuilder.SiblingTree, MacViewerModel) {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        let model = GalleryTestModel.make(settingsDir: tree.root)
        _ = await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        await model.openContainer(try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent)), origin: .user)
        model.selectEntry(at: 2)
        await model.navigateItem(.next)
        #expect(model.gallery.arbiter.isArmed)
        return (tree, model)
    }

    /// After the interruption the next `→` must only re-arm, never advance.
    private func expectStillInB(_ model: MacViewerModel, _ tree: GalleryFixtureBuilder.SiblingTree) async {
        #expect(!model.gallery.arbiter.isArmed)
        #expect(model.gallery.notice?.kind != .boundaryHint)
        await model.navigateItem(.next)
        #expect(model.currentContainer == ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent))
        #expect(model.gallery.arbiter.isArmed)
    }

    @Test("Opening and closing a modal disarms")
    func modal() async throws {
        let (tree, model) = try await armedAtEndOfB()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        model.isRenamePresented = true
        model.isRenamePresented = false
        await expectStillInB(model, tree)
    }

    @Test("Text field focus disarms")
    func textFocus() async throws {
        let (tree, model) = try await armedAtEndOfB()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        model.isTextInputFocused = true
        model.isTextInputFocused = false
        await expectStillInB(model, tree)
    }

    @Test("Other keys or clicks disarm; an unmodified ←/→ keeps the hint armed")
    func otherInput() async throws {
        let (tree, model) = try await armedAtEndOfB()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        #expect(GalleryKeyMap.keepsBoundaryArmed(keyCode: 124, hasModifiers: false))
        #expect(GalleryKeyMap.keepsBoundaryArmed(keyCode: 123, hasModifiers: false))
        #expect(!GalleryKeyMap.keepsBoundaryArmed(keyCode: 124, hasModifiers: true))
        #expect(!GalleryKeyMap.keepsBoundaryArmed(keyCode: 0, hasModifiers: false))
        model.noteNonBoundaryInput()
        await expectStillInB(model, tree)
    }

    @Test("Browser ↑/↓ selection moves disarm")
    func browserSelection() async throws {
        let (tree, model) = try await armedAtEndOfB()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        model.moveBrowserSelection(.up)
        await expectStillInB(model, tree)
    }
}
