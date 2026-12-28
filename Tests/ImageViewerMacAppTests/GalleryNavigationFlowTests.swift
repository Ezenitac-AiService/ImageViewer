import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("017 Gallery navigation flow (T045)", .serialized)
@MainActor
struct GalleryNavigationFlowTests {
    private func setUp() async throws -> (GalleryFixtureBuilder.SiblingTree, MacViewerModel) {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        let model = GalleryTestModel.make(settingsDir: tree.root)
        await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        return (tree, model)
    }

    @Test("A breadcrumb click opens that container and pushes history; locked segments are inert")
    func breadcrumbNavigation() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        await model.openContainer(try #require(ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent)), origin: .user)
        let segments = model.breadcrumbSegments
        let parentSegment = try #require(segments.first { $0.name == "parent" })
        let historyBefore = model.gallery.history.entries.count
        await model.openBreadcrumb(parentSegment)
        #expect(model.currentContainer == ContainerLocation.folder(tree.parent, authorizedRoot: tree.parent))
        #expect(model.gallery.history.entries.count == historyBefore + 1)

        let locked = try #require(segments.first { $0.isLocked })
        await model.openBreadcrumb(locked)
        #expect(model.currentContainer == ContainerLocation.folder(tree.parent, authorizedRoot: tree.parent))
    }

    @Test("Sort key/direction persist; the Name sub-choice writes naturalSortMode (SC-007)")
    func sortPersistence() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        model.setBrowserSort(key: .fileSize, ascending: false)
        #expect(model.settings.browserSortKey == .fileSize)
        #expect(!model.settings.browserSortAscending)
        model.setNameSortMode(.finderStandard)
        #expect(model.settings.naturalSortMode == .finderStandard)

        let reloaded = SettingsStore(fileURL: tree.root.appendingPathComponent("settings.json")).load().settings
        #expect(reloaded.browserSortKey == .fileSize)
        #expect(!reloaded.browserSortAscending)
        #expect(reloaded.naturalSortMode == .finderStandard)
    }

    @Test("Sorting reorders the media while keeping the current image")
    func sortReorders() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let big = tree.folderA.appendingPathComponent("a1.png")
        try Data(count: 5_000).write(to: big)
        await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent)
        #expect(model.session.entries.map(\.id) == ["a1.png", "a2.png"])
        model.selectEntry(at: 1)
        model.setBrowserSort(key: .fileSize, ascending: true)
        #expect(model.session.entries.map(\.id) == ["a2.png", "a1.png"])
        #expect(model.session.currentEntry?.id == "a2.png")
        model.setBrowserSort(key: .name, ascending: true)
        #expect(model.session.entries.map(\.id) == ["a1.png", "a2.png"])
    }

    @Test("EXIF sort shows the reading state, then re-sorts exactly once (Q22)")
    func exifSortResortsOnce() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent)
        model.setBrowserSort(key: .exifDate, ascending: true)
        #expect(model.scanCoordinator.isReadingCaptureDates)
        for _ in 0..<100 where model.scanCoordinator.isReadingCaptureDates {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!model.scanCoordinator.isReadingCaptureDates)
        #expect(model.captureDateResortCount == 1)
        // Cached for the session: re-selecting the key does not read again.
        model.setBrowserSort(key: .exifDate, ascending: false)
        #expect(!model.scanCoordinator.isReadingCaptureDates)
        #expect(model.captureDateResortCount == 2)
    }

    @Test("Cursor auto-hide follows the setting, fullscreen only, and is suspended under modals")
    func cursorAutoHide() async throws {
        let hider = CursorAutoHider(delay: .milliseconds(30)) {}
        hider.update(isFullscreen: true, isEnabled: true, isSuspended: false)
        // Wait for the 30 ms timer with a generous deadline instead of a fixed sleep, so slow
        // instrumented runs (TSan/ASan on shared CI) cannot miss it. A late fire only delays the
        // loop; the assertion below still requires exactly one hide.
        for _ in 0..<200 where hider.hideCount == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(hider.hideCount == 1)
        hider.update(isFullscreen: false, isEnabled: true, isSuspended: false)
        hider.update(isFullscreen: true, isEnabled: false, isSuspended: false)
        hider.update(isFullscreen: true, isEnabled: true, isSuspended: true)
        try await Task.sleep(for: .milliseconds(120))
        #expect(hider.hideCount == 1)
        #expect(!hider.isArmed)
    }
}

@Suite("017 Filter navigation set (T056, Q7, Q15, Q20)", .serialized)
@MainActor
struct FilterNavigationSetTests {
    private func setUp() async throws -> (GalleryFixtureBuilder.SiblingTree, MacViewerModel) {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        try GalleryFixtureBuilder.writeImage("b1.png", in: tree.folderA)
        let model = GalleryTestModel.make(settingsDir: tree.root)
        await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent)
        return (tree, model)
    }

    @Test("The filtered set drives the browser, Files list and ←/→")
    func filteredSetDrivesNavigation() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        #expect(model.session.entries.map(\.id) == ["a1.png", "a2.png", "b1.png"])
        model.filterText = "A"
        #expect(model.filteredEntries.map(\.entry.id) == ["a1.png", "a2.png"])
        #expect(model.browserItems.map(\.id) == ["a1.png", "a2.png"])
        model.selectEntry(at: 0)
        await model.navigateItem(.next)
        #expect(model.session.currentEntry?.id == "a2.png")
        // a2 is the end of the filtered set → boundary hint, never b1.png.
        await model.navigateItem(.next)
        #expect(model.session.currentEntry?.id == "a2.png")
        #expect(model.gallery.notice?.kind == .boundaryHint)
        model.filterKind = .videos
        #expect(model.filteredEntries.isEmpty)
    }

    @Test("Container jumps ignore the filter (Q20)")
    func jumpsIgnoreFilter() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        model.updateGallerySettings { $0.keepFiltersAcrossFolders = true }
        model.filterText = "zzz-no-match"
        await model.jumpContainer(.next)
        #expect(model.currentContainer == ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent))
        #expect(model.filterText == "zzz-no-match")
    }

    @Test("keepFiltersAcrossFolders and keepRecursiveAcrossFolders carry over or reset (Q15)")
    func carryOver() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        model.updateGallerySettings { $0.keepFiltersAcrossFolders = false; $0.keepRecursiveAcrossFolders = false; $0.recursiveSubfoldersEnabled = true }
        model.filterText = "a"
        model.toggleTagFilter(.red)
        await model.jumpContainer(.next)
        #expect(model.filterText.isEmpty && !model.tagFilter.isActive)
        #expect(!model.settings.recursiveSubfoldersEnabled)

        model.updateGallerySettings { $0.keepFiltersAcrossFolders = true; $0.keepRecursiveAcrossFolders = true; $0.recursiveSubfoldersEnabled = true }
        model.filterText = "p"
        await model.goUp()
        #expect(model.filterText == "p")
        #expect(model.settings.recursiveSubfoldersEnabled)
    }

    @Test("Recursive is always off inside an archive and returns on leaving (FR-008)")
    func recursiveOffInsideArchive() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        model.updateGallerySettings { $0.keepRecursiveAcrossFolders = true; $0.recursiveSubfoldersEnabled = true }
        await model.openContainer(try #require(ContainerLocation.archive(tree.archiveB, authorizedRoot: tree.parent)), origin: .user)
        #expect(!model.isRecursiveEffective)
        await model.goUp()
        #expect(model.isRecursiveEffective)
    }

    @Test("The untagged filter keeps only untagged media")
    func untagged() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        model.entryTags["a1.png"] = [.red]
        model.toggleUntaggedFilter()
        #expect(model.filteredEntries.map(\.entry.id) == ["a2.png", "b1.png"])
    }
}
