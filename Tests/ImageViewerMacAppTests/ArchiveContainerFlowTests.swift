import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("017 Archive container flow (T020, contract C2)", .serialized)
@MainActor
struct ArchiveContainerFlowTests {
    private func setUp() throws -> (GalleryFixtureBuilder.SiblingTree, MacViewerModel) {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        let model = GalleryTestModel.make(settingsDir: tree.root)
        model.openFolder(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        return (tree, model)
    }

    @Test("Scope policy keeps the lease for in-root archives and releases it otherwise (R1)")
    func scopePolicy() throws {
        let (tree, model) = try setUp()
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
        let (tree, model) = try setUp()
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
        let (tree, model) = try setUp()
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
        let (tree, model) = try setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        await model.openContainer(try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent)), origin: .user)
        let readOnly = model.localized("error.archiveReadOnly")
        model.requestRename()
        #expect(!model.isRenamePresented && model.diagnosticMessage == readOnly)
        model.diagnosticMessage = nil
        model.requestMoveToTrash()
        #expect(model.trashConfirmation == nil && model.diagnosticMessage == readOnly)
        model.diagnosticMessage = nil
        model.moveCurrentToFolder(destinationFolderURL: tree.root)
        #expect(model.diagnosticMessage == readOnly)
        model.diagnosticMessage = nil
        model.toggleColorTag(.red)
        #expect(model.diagnosticMessage == readOnly)
    }

    @Test("Container jumps open the target's first image and show a notice naming it (FR-006)")
    func jumpOpensFirstImageWithNotice() async throws {
        let (tree, model) = try setUp()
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
        let (tree, model) = try setUp()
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
        let (tree, model) = try setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        await model.openContainer(try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent)), origin: .user)
        model.selectEntry(at: 0)
        await model.navigateItem(.previous)
        await model.navigateItem(.previous)
        #expect(model.currentContainer == ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent))
        #expect(model.session.currentEntry?.id == "a2.png")
    }

    enum NotOpened: CaseIterable, Sendable { case cancelled, damaged, overtaken, unreadable, operationEnding }

    /// Lists folders as the app does, but takes the right to read `folder` away just before, as if that
    /// happened between the look for the next folder and the opening.
    private struct LockingEnumerator: DirectoryEnumerating {
        let folder: URL?

        func enumerateImages(in rootURL: URL) throws -> [ImageEntry] {
            if let folder, folder.lastPathComponent == rootURL.lastPathComponent {
                try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
            }
            return try DirectoryEnumerator().enumerateImages(in: rootURL)
        }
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
        let model = MacViewerModel(
            settingsStore: SettingsStore(fileURL: tree.root.appendingPathComponent("settings.json")),
            enumerator: LockingEnumerator(folder: reason == .unreadable ? tree.folderA : nil),
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { GatedArchiveTransport(gate: gate, pictures: pictures) })
        )
        model.gallery.arbiter = BoundaryAdvanceArbiter(clock: ManualClock())
        model.openFolder(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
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
        model.gallery.announce = { spoken.append($0) }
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
            else { model.openFolder(url: tree.folderF, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent) }
            gate.open()
        }
        await opening.value

        #expect(model.gallery.notice == nil && spoken.isEmpty, "\(spoken)")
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
    }

    enum Waiting: CaseIterable, Sendable { case jump, boundary, sideButton }
    enum Meanwhile: CaseIterable, Sendable { case rename, trash, batchTrash, newFolder, otherFolder, nothing }

    @Test("A jump that waits for an archive is given up when a prompt or another folder opens meanwhile (`019` T170)", arguments: Waiting.allCases, Meanwhile.allCases)
    func waitingJump(waiting: Waiting, meanwhile: Meanwhile) async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let gate = ArchiveGate()
        let model = MacViewerModel(
            settingsStore: SettingsStore(fileURL: tree.root.appendingPathComponent("settings.json")),
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { GatedArchiveTransport(gate: gate) })
        )
        model.settings.containerBoundaryBehavior = .autoAdvance
        let folder = try #require(ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent))
        let archive = try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent))
        let other = try #require(ContainerLocation.folder(tree.folderF, authorizedRoot: tree.parent))
        model.openFolder(url: tree.folderA, persistBookmark: false, authorizedParentRoot: tree.parent)
        model.selectEntry(at: 1)
        try #require(model.currentContainer == folder)
        gate.close()
        let jump = Task {
            switch waiting {
            case .jump: await model.jumpContainer(.next)
            case .boundary: await model.navigateItem(.next)
            case .sideButton: await model.handleSideButton(.next)
            }
        }
        #expect(await waitUntil { gate.waitingCount == 1 })
        let asked = meanwhile != .nothing && meanwhile != .otherFolder
        switch meanwhile {
        case .rename: model.requestRename()
        case .trash: model.requestMoveToTrash()
        case .batchTrash: await model.requestBatchTrash(model.browserItems)
        case .newFolder: model.requestNewFolderFromSelection(model.browserItems)
        case .otherFolder: await model.openContainer(other, origin: .user)
        case .nothing: break
        }
        try #require(model.hasOpenPrompt == asked)
        // The next key belongs to the prompt. It must not find another folder and no prompt.
        model.settings.confirmBeforeTrash = false
        gate.open()
        await jump.value
        #expect(model.currentContainer == (meanwhile == .nothing ? archive : meanwhile == .otherFolder ? other : folder))
        #expect(model.hasOpenPrompt == asked && !model.gallery.arbiter.isArmed)
        #expect((model.gallery.notice?.kind == .jumped) == (meanwhile == .nothing))
        if asked {
            #expect(model.session.currentIndex == 1 && !model.handleDeleteKey())
            #expect(try FileManager.default.contentsOfDirectory(atPath: tree.folderA.path).sorted() == ["a1.png", "a2.png"])
        }
    }

    @Test("The first press at the boundary gives no hint behind a prompt, so no later press goes on (`019` T170)")
    func waitingHint() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let gate = ArchiveGate()
        let model = MacViewerModel(
            settingsStore: SettingsStore(fileURL: tree.root.appendingPathComponent("settings.json")),
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { GatedArchiveTransport(gate: gate) })
        )
        model.openFolder(url: tree.folderA, persistBookmark: false, authorizedParentRoot: tree.parent)
        model.selectEntry(at: 1)
        gate.close()
        let press = Task { await model.navigateItem(.next) }
        #expect(await waitUntil { gate.waitingCount == 1 })
        model.requestRename()
        gate.open()
        await press.value
        #expect(!model.gallery.arbiter.isArmed && model.gallery.notice == nil && model.isRenamePresented)
    }

    @Test("Side buttons follow mouseSideButtonAction (Q18)")
    func sideButtons() async throws {
        let (tree, model) = try setUp()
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
        model.openFolder(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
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
