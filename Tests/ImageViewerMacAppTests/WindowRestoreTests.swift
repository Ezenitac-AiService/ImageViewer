import AppKit
import Foundation
import Testing
import os
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T043 (contract C6, FR-008a, SC-004a). Two fixtures over the same files stand for two runs of the app.
@Suite("019 Restoring windows and tabs (T043)", .serialized)
@MainActor
struct WindowRestoreTests {
    /// The next start of the app on the files and settings of `f`.
    func nextRun(_ f: WindowFixture, locations: LocationAccess = .direct) -> WindowCoordinator {
        let context = ViewerAppContext(settingsStore: f.files.store, locationAccess: locations)
        return WindowCoordinator(
            context: context,
            makeModel: {
                MacViewerModel(context: context, isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { CountingDecodeTransport() }),
                               trashOperator: f.files.trash, clipboardPresenter: RevealRecorder())
            },
            makeWindow: { OffscreenWindow() }, frameName: nil
        )
    }

    /// The start of the app, until every saved location has been looked at.
    func launch(_ c: WindowCoordinator) async {
        c.finishLaunching()
        #expect(await waitUntil { c.restoring == nil && c.pendingDeferredTabs == nil && !c.controllers.isEmpty })
    }

    func close(_ c: WindowCoordinator) { for controller in c.controllers { controller.window.close() } }

    func waitOpened(_ c: WindowCoordinator) async {
        #expect(await waitUntil {
            !c.hasPendingExternalOpens &&
            !c.controllers.isEmpty &&
            c.sessions.allSatisfy { $0.isTabHidden || ($0.madeFor == nil && $0.archiveOpening == nil) }
        })
    }

    func place(_ folder: URL, item: String? = nil, mode: BrowserViewMode = .browser) -> ClosedTabRecord {
        let canonical = ContainerLocation.canonicalize(folder)
        let saved = try? MacBookmarkStore().createBookmark(for: canonical)
        let plain = try? canonical.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let placeAccess = plain.map { PlaceAccess(forReader: $0, saved: saved) }
        return ClosedTabRecord(location: .folder(canonical), currentItemID: item, viewMode: mode,
                               grant: TabAccess(grant: nil, root: folder, placeAccess: placeAccess))
    }

    private func names(_ c: WindowCoordinator) -> [[String]] {
        c.tabGroups.map { $0.map { $0.model.place?.url.lastPathComponent ?? "-" } }
    }

    private func isFront(_ controller: ViewerWindowController) -> Bool {
        controller.window.tabGroup?.selectedWindow.map { $0 === controller.window } ?? true
    }

    func savedList(_ f: WindowFixture) throws -> SavedWindowList { try #require(f.files.context.savedWindows).load() }

    @Test("3 windows with 20 tabs return in order, with items, modes, and front tabs, and only the front tabs load")
    func returns() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let c = f.coordinator
        let folders = try (0..<20).map { index in
            let folder = try GalleryFixtureBuilder.makeFolder("t\(index)", in: f.files.root)
            for name in ["x.png", "y.png"] { try GalleryFixtureBuilder.writeImage(name, in: folder) }
            return folder
        }
        // 7, 7, and 6 tabs; the third, first, and last one is in front.
        for (range, front) in [(0..<7, 2), (7..<14, 0), (14..<20, 5)] {
            c.open([folders[range.lowerBound]])
            await waitOpened(c)
            let host = try #require(c.controllers.last)
            for index in range.dropFirst().reversed() {
                c.openBackgroundTab(place(folders[index], item: "y.png", mode: index.isMultiple(of: 2) ? .browser : .singleImage), behind: host)
            }
            let window = try #require(c.tabGroups.first { $0.contains { $0 === host } })[front].window
            window.tabGroup?.selectedWindow = window
            f.makeKey(window)
        }
        let before = names(c)
        #expect(Set(before) == [(0..<7).map { "t\($0)" }, (7..<14).map { "t\($0)" }, (14..<20).map { "t\($0)" }] && before.first?.first == "t14")
        c.saveWindows()
        #expect(try savedList(f).tabCount == 20)

        let next = nextRun(f)
        defer { close(next) }
        await launch(next)
        #expect(names(next).first == before.first && Set(names(next)) == Set(before))
        #expect(next.sessions.allSatisfy { $0.gallery.notice == nil })
        for controller in next.controllers {
            #expect((controller.model.madeFor == nil) == isFront(controller))
            #expect(controller.model.session.entries.isEmpty != isFront(controller))
        }
        let fronts = next.tabGroups.compactMap { $0.first(where: isFront)?.model.place?.url.lastPathComponent }
        #expect(Set(fronts) == ["t2", "t7", "t19"] && next.front.model?.place?.url.lastPathComponent == "t19")
        let t19 = try #require(next.front.model)
        let t2 = try #require(next.sessions.first { $0.place?.url.lastPathComponent == "t2" })
        #expect(t19.session.currentEntry?.id == "y.png" && t19.viewMode == .singleImage && t2.viewMode == .browser)
        // A crash from here on restores nothing.
        #expect(try savedList(f) == .empty)
        let afterCrash = nextRun(f)
        defer { close(afterCrash) }
        await launch(afterCrash)
        #expect(names(afterCrash) == [["-"]])
    }

    @Test("Archives, files opened alone, and folders below the allowed one return with the access they had")
    func kinds() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let c = f.coordinator
        c.open([f.files.archive, f.files.a.appendingPathComponent("img002.png")])
        await waitOpened(c)
        #expect(await waitUntil { c.controllers[0].model.isArchiveSession })
        c.open([f.files.a])
        await waitOpened(c)
        let host = try #require(c.front.model)
        host.openTreeNodeInNewTab(f.files.nested, isArchive: false)
        #expect(await f.shown())
        c.openInFrontWindow(f.files.a)
        #expect(await waitUntil { c.front.model?.currentFolderURL == f.files.a && c.front.model?.archiveOpening == nil })
        c.saveWindows()
        let next = nextRun(f)
        defer { close(next) }
        await launch(next)
        #expect(next.controllers.count == 4)
        #expect(await waitUntil { next.sessions.contains(where: \.isArchiveSession) })
        let file = try #require(next.sessions.first { if case .singleFile = $0.session.accessMode { true } else { false } })
        #expect(file.entryNames == ["img002.png"] && file.authorizedParentRootURL == nil)
        let nested = try #require(next.controllers.first { $0.model.madeFor != nil })
        #expect(nested.window.title == "nested")
        nested.window.tabGroup?.selectedWindow = nested.window
        next.updateVisibility()
        #expect(await waitUntil { nested.model.madeFor == nil && nested.model.archiveOpening == nil })
        #expect(nested.model.entryNames == ["inner.png"] && nested.model.authorizedParentRootURL?.lastPathComponent == "A")
    }

    @Test("With 41 tabs, 40 return, every front tab among them, and missing locations are counted in the same notice")
    func tooManyAndMissing() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let c = f.coordinator
        c.open([f.files.a])
        await waitOpened(c)
        let first = try #require(c.controllers.first)
        for _ in 0..<39 { c.openBackgroundTab(place(f.files.nested), behind: first) }
        c.open([f.files.b])
        await waitOpened(c)
        #expect(c.controllers.count == 41)
        #expect(await f.shown())
        c.saveWindows()
        let list = try savedList(f)
        #expect(list.tabCount == 40 && list.omittedCount == 1)
        let next = nextRun(f)
        defer { close(next) }
        await launch(next)
        #expect(next.controllers.count == 40 && next.front.model?.place?.url.lastPathComponent == "B")
        let notices = next.sessions.compactMap(\.gallery.notice)
        #expect(notices.count == 1 && notices.first?.kind == .tabsNotRestored && notices.first?.text.contains("1") == true)
        next.saveWindows()
        try FileManager.default.removeItem(at: f.files.nested)
        let third = nextRun(f)
        defer { close(third) }
        await launch(third)
        #expect(names(third) == [["B"], ["A"]])
        #expect(third.front.model?.gallery.notice?.text.contains("38") == true)
    }

    @Test("When nothing can be restored the app starts with one empty window and the notice")
    func allMissing() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        f.coordinator.open([f.files.b])
        await waitOpened(f.coordinator)
        f.coordinator.saveWindows()
        // A bookmark follows a folder into the Trash.
        try FileManager.default.moveItem(at: f.files.b, to: try GalleryFixtureBuilder.makeFolder(".Trash", in: f.files.root).appendingPathComponent("B"))
        let next = nextRun(f)
        defer { close(next) }
        await launch(next)
        #expect(names(next) == [["-"]] && next.front.model?.gallery.notice?.kind == .tabsNotRestored)
    }

    @Test("Items opened from Finder at the start open in addition and come to the front, before or after the launch ends")
    func openedFromFinder() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        f.coordinator.open([f.files.a])
        await waitOpened(f.coordinator)
        f.coordinator.saveWindows()
        let next = nextRun(f)
        defer { close(next) }
        next.open([f.files.b])
        await waitOpened(next)
        await launch(next)
        #expect(await waitUntil { next.sessions.allSatisfy { $0.isTabHidden || ($0.madeFor == nil && $0.archiveOpening == nil) } })
        #expect(names(next) == [["B"], ["A"]])
        next.open([f.files.nested])
        await waitOpened(next)
        #expect(names(next).first == ["nested"] && next.controllers.count == 3)
    }

    @Test("With the setting off nothing is stored, and turning it off empties the list")
    func settingOff() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let settings = f.files.context.settings
        let file = try #require(f.files.context.savedWindows).fileURL
        f.coordinator.open([f.files.a])
        await waitOpened(f.coordinator)
        f.coordinator.saveWindows()
        #expect(!FileManager.default.fileExists(atPath: file.path))
        settings.update { $0.restoreWindowsAndTabs = true }
        f.coordinator.saveWindows()
        #expect(try savedList(f).tabCount == 1)
        settings.update { $0.restoreWindowsAndTabs = false }
        #expect(try savedList(f) == .empty)
        #expect(try !String(contentsOf: file, encoding: .utf8).contains("nested"))
        let next = nextRun(f)
        defer { close(next) }
        await launch(next)
        #expect(names(next) == [["-"]])
    }

    @Test("A restored tab whose folder goes away before it is first shown stays and shows the missing-folder state")
    func goesAwayLater() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        f.coordinator.open([f.files.a])
        await waitOpened(f.coordinator)
        f.coordinator.openBackgroundTab(place(f.files.b))
        f.coordinator.saveWindows()
        let next = nextRun(f)
        defer { close(next) }
        await launch(next)
        try FileManager.default.moveItem(at: f.files.b, to: f.files.root.appendingPathComponent("away"))
        let tab = next.tabGroups[0][1]
        tab.window.tabGroup?.selectedWindow = tab.window
        next.updateVisibility()
        #expect(await waitUntil { tab.model.missingLocation != nil })
        #expect(next.controllers.count == 2 && tab.model.missingLocation?.name == "B" && tab.window.title == "B")
        #expect(tab.model.missingLocation?.reason == .notFound && tab.model.place?.url.lastPathComponent == "B")
    }

    @Test("A folder, an archive, and a file that cannot be read are skipped and counted (T114)")
    func unreadable() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let c = f.coordinator
        c.open([f.files.a])
        await waitOpened(c)
        let folder = f.files.nested
        let archive = ContainerLocation.canonicalize(f.files.archive)
        let image = f.files.a.appendingPathComponent("img002.png")
        let saved = try? MacBookmarkStore().createBookmark(for: f.files.a)
        let plain = try? f.files.a.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let access = TabAccess(grant: nil, root: f.files.a, placeAccess: plain.map { PlaceAccess(forReader: $0, saved: saved) })
        c.openBackgroundTab(ClosedTabRecord(location: .folder(ContainerLocation.canonicalize(folder)), currentItemID: nil, viewMode: .browser, grant: access))
        c.openBackgroundTab(ClosedTabRecord(location: .archive(archive, parentFolder: archive.deletingLastPathComponent()), currentItemID: nil, viewMode: .browser, grant: access))
        c.openBackgroundTab(ClosedTabRecord(location: .folder(archive.deletingLastPathComponent()), currentItemID: "img002.png", viewMode: .singleImage, grant: access, openedAsSingleFile: true))
        c.saveWindows()
        #expect(try savedList(f).tabCount == 4)
        for url in [folder, archive, image] { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path) }
        defer { for url in [folder, archive, image] { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path) } }
        let next = nextRun(f)
        defer { close(next) }
        await launch(next)
        #expect(await waitUntil(timeout: .seconds(5)) { next.front.model?.gallery.notice?.kind == .tabsNotRestored })
        #expect(names(next) == [["A"]])
        #expect(next.front.model?.gallery.notice?.text.contains("3") == true)
    }

    @Test("Hostile lists open nothing outside the allowed folder, and a list that cannot be emptied is not used")
    func hostile() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let store = try #require(f.files.context.savedWindows)
        let grant = try MacBookmarkStore().createBookmark(for: f.files.a)
        let tabs = ["../B", f.files.b.path, "nested/../../B", "./nested"].map {
            SavedWindowList.Tab(grantIndex: 0, relativePath: $0, kind: .folder, currentItemID: "../../x", viewMode: .browser)
        }
        try store.save(SavedWindowList(omittedCount: 0, grants: [grant, Data("junk".utf8)], windows: [
            .init(frontTab: 0, tabs: tabs + [.init(grantIndex: 1, relativePath: "", kind: .folder, currentItemID: nil, viewMode: .browser)]),
        ]))
        let next = nextRun(f)
        defer { close(next) }
        await launch(next)
        #expect(names(next) == [["-"]] && next.front.model?.gallery.notice?.text.contains("5") == true)

        f.coordinator.open([f.files.a])
        await waitOpened(f.coordinator)
        f.coordinator.saveWindows()
        let folder = store.fileURL.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
        let locked = nextRun(f)
        defer { close(locked) }
        await launch(locked)
        #expect(names(locked) == [["-"]])
    }

    // MARK: Locations without an answer (T114)

    /// Saves one window for each list of folders, the first tab in front, and returns what was saved.
    private func save(_ windows: [[URL]], in f: WindowFixture) async throws -> SavedWindowList {
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        for folders in windows.reversed() {
            f.coordinator.open([folders[0]])
            await waitOpened(f.coordinator)
            for folder in folders.dropFirst().reversed() { f.coordinator.openBackgroundTab(place(folder)) }
        }
        f.coordinator.saveWindows()
        return try savedList(f)
    }

    private func bookmarks(_ list: SavedWindowList) -> [[Data]] { list.windows.map { $0.tabs.map { list.grants[$0.grantIndex] } } }

    @Test("40 locations that never answer keep their tabs, stop no other task, and are saved again as they were")
    func silent() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let folders = try (0..<40).map { try GalleryFixtureBuilder.makeFolder("t\($0)", in: f.files.root) }
        for folder in folders { try GalleryFixtureBuilder.writeImage("x.png", in: folder) }
        let list = try await save([Array(folders[..<20]), Array(folders[20...])], in: f)
        #expect(list.tabCount == 40)
        let volume = SilentVolume(["*"])
        defer { volume.answer() }
        let next = nextRun(f, locations: volume.access)
        defer { close(next) }
        await launch(next)
        #expect(next.controllers.count == 40 && next.sessions.allSatisfy { $0.gallery.notice == nil })
        #expect(names(next).first == (0..<20).map { "t\($0)" })
        // The checks hold 40 threads, but none of the shared pool.
        #expect(volume.connecting.allSatisfy { !$0 } && next.context.locations.runningCount == 40)
        #expect(await Task.detached { true }.value)

        let front = try #require(next.front.model)
        #expect(await waitUntil { front.missingLocation?.reason == .noAnswer })
        #expect(front.missingLocation?.name == "t0" && front.window?.title == "t0" && front.session.entries.isEmpty)
        #expect((0..<40).allSatisfy { volume.looks(at: "t\($0)") == 1 }, "asked again, but looked at once")
        next.saveWindows()
        let saved = try savedList(f)
        #expect(saved.tabCount == 40 && saved.omittedCount == 0 && Set(bookmarks(saved)) == Set(bookmarks(list)))

        volume.answer()
        #expect(await waitUntil { front.missingLocation == nil && front.entryNames == ["x.png"] })
        #expect(front.madeFor == nil && next.controllers.filter { $0.model.madeFor == nil }.count == 2)
    }

    @Test("A front tab without an answer keeps no other window waiting, and what the user opens in it stays")
    func silentFront() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        _ = try await save([[f.files.b, f.files.nested], [f.files.a]], in: f)
        let volume = SilentVolume(["B"])
        defer { volume.answer() }
        let next = nextRun(f, locations: volume.access)
        defer { close(next) }
        await launch(next)
        #expect(names(next) == [["B", "nested"], ["A"]])
        let b = try #require(next.sessions.first { $0.place?.url.lastPathComponent == "B" })
        let a = try #require(next.sessions.first { $0.place?.url.lastPathComponent == "A" })
        #expect(await waitUntil { !a.session.entries.isEmpty } && b.session.entries.isEmpty)
        #expect(await waitUntil { b.missingLocation?.reason == .noAnswer })
        b.openSelectedURL(f.files.nested, acquireSecurityScope: false)
        #expect(await waitUntil { b.folderOpeningTask != nil })
        _ = await b.folderOpeningTask?.value
        #expect(b.missingLocation == nil && b.place?.url.lastPathComponent == "nested")
        volume.answer()
        #expect(await waitUntil { next.context.locations.runningCount == 0 })
        #expect(b.entryNames == ["inner.png"])
    }

    @Test("A volume that is not connected keeps its tab beside a deleted folder, which is counted, and only a shown tab connects it")
    func unplugged() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let far = try GalleryFixtureBuilder.makeFolder("far", in: f.files.root)
        let gone = try GalleryFixtureBuilder.makeFolder("gone", in: f.files.root)
        try GalleryFixtureBuilder.writeImage("x.png", in: far)
        _ = try await save([[f.files.a, gone, far]], in: f)
        try FileManager.default.removeItem(at: gone)
        let volume = SilentVolume()
        volume.unplug(["far"])
        let next = nextRun(f, locations: volume.access)
        defer { close(next) }
        await launch(next)
        #expect(names(next) == [["A", "far"]] && next.front.model?.gallery.notice?.text.contains("1") == true)
        #expect(volume.connecting == [false, false, false])
        let tab = next.tabGroups[0][1]
        tab.window.tabGroup?.selectedWindow = tab.window
        next.updateVisibility()
        #expect(await waitUntil { tab.model.entryNames == ["x.png"] })
        #expect(volume.connecting == [false, false, false, true])
    }

    @Test("A quit right after the start saves every tab again")
    func quitAtOnce() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let list = try await save([[f.files.b, f.files.nested], [f.files.a]], in: f)
        let volume = SilentVolume(["*"])
        defer { volume.answer() }
        let next = nextRun(f, locations: volume.access)
        defer { close(next) }
        next.finishLaunching()
        next.saveWindows()
        #expect(try Set(bookmarks(savedList(f))) == Set(bookmarks(list)))
    }

    // MARK: Quitting (T173)

    @Test("Quitting waits at most 2 s for a location that no longer answers, and keeps both tabs with their bookmarks (T058)", .timeLimit(.minutes(1)))
    func quitWithoutAnswer() async throws {
        let volume = SilentVolume()
        let f = try WindowFixture(locations: volume.access)
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        f.coordinator.open([f.files.a])
        f.coordinator.open([f.files.b])
        await waitOpened(f.coordinator)
        volume.silence(["B"])
        // Only so that the test ends when nothing limits the wait.
        let answer = Task.detached { try? await Task.sleep(for: .seconds(4)); volume.answer() }
        let start = ContinuousClock.now
        f.coordinator.saveWindows()
        let time = start.duration(to: .now)
        #expect(time < .seconds(3), "\(time)")
        let list = try savedList(f)
        #expect(list.tabCount == 2 && list.omittedCount == 0)
        #expect(Set(list.grants.compactMap { MacBookmarkStore.expectedURL(of: $0)?.lastPathComponent }) == ["A", "B"])
        await answer.value
    }

    @Test("A restored tab whose location no longer answers at the end is saved with the bookmark of the last run")
    func quitWithEarlierBookmark() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let list = try await save([[f.files.b], [f.files.a]], in: f)
        let volume = SilentVolume()
        defer { volume.answer() }
        let next = nextRun(f, locations: volume.access)
        defer { close(next) }
        await launch(next)
        #expect(await waitUntil { next.sessions.allSatisfy { $0.madeFor == nil } })
        volume.silence(["*"])
        let answer = Task.detached { try? await Task.sleep(for: .seconds(4)); volume.answer() }
        let start = ContinuousClock.now
        next.saveWindows()
        #expect(start.duration(to: .now) < .seconds(3))
        let saved = try savedList(f)
        #expect(saved.omittedCount == 0 && Set(bookmarks(saved)) == Set(bookmarks(list)))
        #expect(saved.windows.map { $0.tabs.map(\.relativePath) } == list.windows.map { $0.tabs.map(\.relativePath) })
        await answer.value
    }

    @Test("A restored tab whose folder gives no new bookmark at the end keeps the one of the last run (T149)")
    func quitWithRefusedBookmark() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let list = try await save([[f.files.b], [f.files.a]], in: f)
        var access = LocationAccess.direct
        access.bookmark = { _ in throw CocoaError(.fileReadNoSuchFile) }
        let next = nextRun(f, locations: access)
        defer { close(next) }
        await launch(next)
        #expect(await waitUntil { next.sessions.allSatisfy { $0.madeFor == nil } })
        next.saveWindows()
        let saved = try savedList(f)
        #expect(saved.omittedCount == 0 && Set(bookmarks(saved)) == Set(bookmarks(list)))
        #expect(saved.windows.map { $0.tabs.map(\.relativePath) } == list.windows.map { $0.tabs.map(\.relativePath) })
    }

    @Test("An archive and a file with their own access, which only came back, keep the bookmark of the last run (T149)", arguments: [true, false])
    func quitWithOwnAccess(isArchive: Bool) async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        f.coordinator.open([isArchive ? f.files.archive : f.files.a.appendingPathComponent("img002.png")])
        await waitOpened(f.coordinator)
        #expect(await waitUntil { f.coordinator.controllers[0].model.session.currentEntry != nil && f.coordinator.controllers[0].model.activePlaceAccess != nil })
        f.coordinator.saveWindows()
        let list = try savedList(f)
        var access = LocationAccess.direct
        access.bookmark = { _ in throw CocoaError(.fileReadNoSuchFile) }
        // The temporary folder has two paths, and outside it a location has one.
        access.folder = { [folder = access.folder] in
            if case .found(let url) = folder($0, $1) { .found(ContainerLocation.canonicalize(url)) } else { .gone }
        }
        let next = nextRun(f, locations: access)
        defer { close(next) }
        await launch(next)
        #expect(await waitUntil { next.sessions.allSatisfy { $0.madeFor == nil && $0.session.currentEntry != nil } })
        next.saveWindows()
        let saved = try savedList(f)
        #expect(list.tabCount == 1 && saved.omittedCount == 0 && bookmarks(saved) == bookmarks(list))
    }

    @Test("A folder that the user opened anew is never saved with the bookmark of another folder that had its path (T149)")
    func quitWithReplacedFolder() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        _ = try await save([[f.files.b], [f.files.a]], in: f)
        let next = nextRun(f)
        defer { close(next) }
        await launch(next)
        #expect(await waitUntil { next.sessions.allSatisfy { $0.madeFor == nil } })
        for controller in next.controllers where controller.model.place?.url.lastPathComponent == "A" { controller.window.close() }
        try FileManager.default.moveItem(at: f.files.a, to: f.files.root.appendingPathComponent("Moved"))
        try FileManager.default.createDirectory(at: f.files.a, withIntermediateDirectories: true)
        try GalleryFixtureBuilder.writeImage("new.png", in: f.files.a)
        next.open([f.files.a])
        #expect(await waitUntil { next.sessions.contains { $0.session.entries.map(\.id) == ["new.png"] } })
        try FileManager.default.removeItem(at: f.files.a)
        next.saveWindows()
        let saved = try savedList(f)
        #expect(saved.omittedCount == 1)
        #expect(!saved.grants.contains { MacBookmarkStore.expectedURL(of: $0)?.lastPathComponent == "A" })
    }

    @Test("The highest count and a path of 40,000 parts in a saved list do not hold or end the start (T171)", .timeLimit(.minutes(1)))
    func hostileNumbers() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let store = try #require(f.files.context.savedWindows)
        var list = SavedWindowList(omittedCount: 0, grants: [try MacBookmarkStore().createBookmark(for: f.files.a)], windows: [
            .init(frontTab: 0, tabs: ["", Array(repeating: "a", count: 40_000).joined(separator: "/")].map {
                SavedWindowList.Tab(grantIndex: 0, relativePath: $0, kind: .folder, currentItemID: nil, viewMode: .browser)
            } + [.init(grantIndex: 9, relativePath: "", kind: .folder, currentItemID: nil, viewMode: .browser)]),
        ])
        for (count, shown) in [(Int.max, "2"), (1_000_000, "1000000")] {
            list.omittedCount = count
            try JSONEncoder().encode(list).write(to: store.fileURL)
            let next = nextRun(f)
            let start = ContinuousClock.now
            await launch(next)
            #expect(start.duration(to: .now) < .seconds(2))
            let notice = next.front.model?.gallery.notice?.text.filter(\.isNumber)
            #expect(names(next) == [["A"]] && notice == shown, "\(notice ?? "-")")
            close(next)
        }
    }

    @Test("A restored tab that can no longer be read says so, and opens when it is shown again and can be read")
    func unreadableLater() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        _ = try await save([[f.files.a, f.files.b]], in: f)
        let next = nextRun(f)
        defer { close(next) }
        await launch(next)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: f.files.b.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.files.b.path) }
        let (a, b) = (next.tabGroups[0][0], next.tabGroups[0][1])
        func show(_ tab: ViewerWindowController) {
            tab.window.tabGroup?.selectedWindow = tab.window
            next.updateVisibility()
        }
        show(b)
        #expect(await waitUntil { b.model.missingLocation?.reason == .unreadable })
        #expect(b.model.missingLocation?.nearestParent != nil)
        show(a)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.files.b.path)
        show(b)
        #expect(await waitUntil { b.model.missingLocation == nil && b.model.session.entries.count == 6 })
    }

    // MARK: Deferred background tab creation (T178)

    @Test("Restoring 3 windows with 20 tabs shows the front image before all background tabs are created, then restores all in order (T178)")
    func deferredTabsAfterFirstImage() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let c = f.coordinator
        let folders = try (0..<20).map { index in
            let folder = try GalleryFixtureBuilder.makeFolder("d\(index)", in: f.files.root)
            for name in ["x.png", "y.png"] { try GalleryFixtureBuilder.writeImage(name, in: folder) }
            return folder
        }
        // 7, 7, and 6 tabs; front tab in singleImage mode so a surface renders.
        for (range, front) in [(0..<7, 2), (7..<14, 0), (14..<20, 5)] {
            c.open([folders[range.lowerBound]])
            await waitOpened(c)
            let host = try #require(c.controllers.last)
            for index in range.dropFirst().reversed() {
                c.openBackgroundTab(place(folders[index], item: "y.png", mode: .singleImage), behind: host)
            }
            let window = try #require(c.tabGroups.first { $0.contains { $0 === host } })[front].window
            window.tabGroup?.selectedWindow = window
            f.makeKey(window)
        }
        let before = names(c)
        c.saveWindows()

        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        #expect(await waitUntil { next.restoring == nil && next.front.model?.currentSurface != nil })
        // Background tabs must not all have been created synchronously before the first image arrived.
        #expect(next.controllers.count < 20, "expected deferred tabs, got \(next.controllers.count) already")
        #expect(await waitUntil(timeout: .seconds(5)) { next.controllers.count == 20 })
        #expect(names(next).first == before.first && Set(names(next)) == Set(before))
    }

    @Test("Deferred tabs still restore within 2 s when no front image arrives (empty folder / browser mode) (T178)")
    func deferredTabsFallbackWithoutImage() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let empty = try GalleryFixtureBuilder.makeFolder("empty", in: f.files.root)
        let folders = try (0..<6).map { index in
            let folder = try GalleryFixtureBuilder.makeFolder("f\(index)", in: f.files.root)
            try GalleryFixtureBuilder.writeImage("x.png", in: folder)
            return folder
        }
        // Empty front folder in singleImage mode: no image will ever render.
        f.coordinator.open([empty])
        await waitOpened(f.coordinator)
        let host = try #require(f.coordinator.controllers.last)
        for folder in folders.reversed() {
            f.coordinator.openBackgroundTab(place(folder, mode: .browser), behind: host)
        }
        let before = names(f.coordinator)
        f.coordinator.saveWindows()

        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        #expect(await waitUntil(timeout: .seconds(2)) { next.controllers.count == 7 })
        #expect(next.front.model?.currentSurface == nil)
        #expect(names(next) == before)

        // Browser mode front tab with images also restores all deferred tabs without waiting for a surface.
        let f2 = try WindowFixture()
        defer { f2.cleanUp() }
        f2.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        f2.coordinator.open([f2.files.a])
        await waitOpened(f2.coordinator)
        f2.coordinator.front.model?.viewMode = .browser
        let host2 = try #require(f2.coordinator.controllers.last)
        for _ in 0..<5 { f2.coordinator.openBackgroundTab(place(f2.files.nested, mode: .browser), behind: host2) }
        let before2 = names(f2.coordinator)
        f2.coordinator.saveWindows()

        let next2 = nextRun(f2)
        defer { close(next2) }
        next2.finishLaunching()
        #expect(await waitUntil(timeout: .seconds(2)) { next2.controllers.count == 6 })
        #expect(names(next2) == before2)
    }

    @Test("Quitting, closing a restored window, or opening from Finder mid-deferral loses zero tabs and preserves order (T178)")
    func deferredTabsMidDeferralSafety() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let folders = try (0..<12).map { index in
            let folder = try GalleryFixtureBuilder.makeFolder("m\(index)", in: f.files.root)
            try GalleryFixtureBuilder.writeImage("x.png", in: folder)
            return folder
        }
        for range in [0..<6, 6..<12] {
            f.coordinator.open([folders[range.lowerBound]])
            await waitOpened(f.coordinator)
            let host = try #require(f.coordinator.controllers.last)
            for index in range.dropFirst().reversed() {
                f.coordinator.openBackgroundTab(place(folders[index], mode: .singleImage), behind: host)
            }
        }
        let savedOrder = names(f.coordinator)
        f.coordinator.saveWindows()
        let saved = try savedList(f)

        // 1. Quit (saveWindows) immediately after finishLaunching mid-deferral.
        let quitRun = nextRun(f)
        defer { close(quitRun) }
        quitRun.finishLaunching()
        quitRun.saveWindows()
        let afterQuit = try savedList(f)
        #expect(afterQuit.tabCount == 12 && afterQuit.omittedCount == 0)
        #expect(afterQuit.windows.map { $0.tabs.count } == saved.windows.map { $0.tabs.count })

        // 2. Explicit whole-window close (window.close()) mid-deferral: its pending tabs are kept in closedTabs.
        try f.files.context.savedWindows?.save(saved)
        let closeRun = nextRun(f)
        defer { close(closeRun) }
        closeRun.finishLaunching()
        #expect(await waitUntil { closeRun.restoring == nil && closeRun.controllers.count >= 2 })
        let closedWindow = try #require(closeRun.tabGroups.last?.first)
        let pendingBeforeClose = closeRun.controllers.count
        closedWindow.window.close()
        #expect(await waitUntil(timeout: .seconds(5)) { closeRun.controllers.count == 6 })
        #expect(pendingBeforeClose < 12, "expected window close to happen while tabs were still deferred")
        // Reopening the closed tabs recovers all 6 tabs from the closed window (1 front + 5 deferred).
        var reopened = 0
        while closeRun.front.hasClosedTabs, reopened < 10 {
            let beforeCount = closeRun.controllers.count
            closeRun.reopenClosedTab()
            #expect(await waitUntil(timeout: .seconds(5)) { closeRun.controllers.count > beforeCount })
            reopened += 1
        }
        #expect(reopened == 6 && closeRun.controllers.count == 12)

        // 3. Opening a file from Finder mid-deferral keeps all 12 restored tabs in exact order.
        try f.files.context.savedWindows?.save(saved)
        let finderRun = nextRun(f)
        defer { close(finderRun) }
        finderRun.finishLaunching()
        #expect(await waitUntil { finderRun.restoring == nil && finderRun.controllers.count >= 2 })
        finderRun.open([f.files.b])
        #expect(await waitUntil(timeout: .seconds(5)) { finderRun.controllers.count == 13 })
        let groups = names(finderRun)
        #expect(groups.first == ["B"])
        #expect(Set(groups.dropFirst()) == Set(savedOrder))
    }

    // MARK: Closing front tab during deferred restore (T181)

    @Test("Closing the front tab via performClose pre-drip with 20 tabs leaves 19 tabs open in exact order (T181)")
    func closeFrontTabPreDrip() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let folders = try (0..<20).map { index in
            let folder = try GalleryFixtureBuilder.makeFolder("p\(index)", in: f.files.root)
            try GalleryFixtureBuilder.writeImage("x.png", in: folder)
            return folder
        }
        f.coordinator.open([folders[0]])
        await waitOpened(f.coordinator)
        let host = try #require(f.coordinator.controllers.last)
        for index in (1..<20).reversed() {
            f.coordinator.openBackgroundTab(place(folders[index], mode: .singleImage), behind: host)
        }
        let frontIndex = 5
        let target = f.coordinator.tabGroups[0][frontIndex].window
        target.tabGroup?.selectedWindow = target
        f.makeKey(target)
        let expected = names(f.coordinator)[0].enumerated().filter { $0.offset != frontIndex }.map(\.element)
        f.coordinator.saveWindows()

        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        #expect(await waitUntil { next.restoring == nil && next.controllers.count == 1 })
        let frontController = try #require(next.controllers.first)
        #expect((frontController.window.tabGroup?.windows.count ?? 1) == 1)
        frontController.window.performClose(nil)
        #expect(await waitUntil(timeout: .seconds(5)) { next.pendingDeferredTabs == nil && next.controllers.count == 19 })
        #expect(next.tabGroups.count == 1)
        #expect(names(next) == [expected])
    }

    @Test("Closing the front tab via performClose mid-drip with 20 tabs leaves 19 tabs open in exact order (T181)")
    func closeFrontTabMidDrip() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let folders = try (0..<20).map { index in
            let folder = try GalleryFixtureBuilder.makeFolder("q\(index)", in: f.files.root)
            try GalleryFixtureBuilder.writeImage("x.png", in: folder)
            return folder
        }
        f.coordinator.open([folders[0]])
        await waitOpened(f.coordinator)
        let host = try #require(f.coordinator.controllers.last)
        for index in (1..<20).reversed() {
            f.coordinator.openBackgroundTab(place(folders[index], mode: .singleImage), behind: host)
        }
        let frontIndex = 5
        let target = f.coordinator.tabGroups[0][frontIndex].window
        target.tabGroup?.selectedWindow = target
        f.makeKey(target)
        let expected = names(f.coordinator)[0].enumerated().filter { $0.offset != frontIndex }.map(\.element)
        f.coordinator.saveWindows()

        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        #expect(await waitUntil { next.restoring == nil && next.controllers.count >= 2 && next.controllers.count < 20 })
        let frontController = try #require(next.frontController)
        #expect(frontController.model.place?.url.lastPathComponent == "q\(frontIndex)")
        frontController.window.performClose(nil)
        #expect(await waitUntil(timeout: .seconds(5)) { next.pendingDeferredTabs == nil && next.controllers.count == 19 })
        #expect(next.tabGroups.count == 1)
        #expect(names(next) == [expected])
    }

    // MARK: Pre-showing tab bar for multi-tab restored windows (T182)

    @Test("Multi-tab restored window shows tab bar before first image with unchanged content height after drip (T182)")
    func multiTabPreShowsTabBar() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let folders = try (0..<6).map { index in
            let folder = try GalleryFixtureBuilder.makeFolder("tb\(index)", in: f.files.root)
            try GalleryFixtureBuilder.writeImage("x.png", in: folder)
            return folder
        }
        f.coordinator.open([folders[0]])
        await waitOpened(f.coordinator)
        let host = try #require(f.coordinator.controllers.last)
        for index in (1..<6).reversed() {
            f.coordinator.openBackgroundTab(place(folders[index], mode: .singleImage), behind: host)
        }
        f.coordinator.saveWindows()

        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        // Wait for the host window before any deferred tab is added.
        #expect(await waitUntil { next.controllers.count == 1 && next.frontController != nil })
        let frontWindow = try #require(next.frontController?.window)
        let heightBeforeDrip = try #require(frontWindow.contentView?.frame.height)
        #expect(frontWindow.tabGroup?.isTabBarVisible == true)
        #expect(await waitUntil(timeout: .seconds(5)) { next.front.model?.currentSurface != nil })
        #expect(await waitUntil(timeout: .seconds(5)) { next.pendingDeferredTabs == nil && next.controllers.count == 6 })
        #expect(frontWindow.tabGroup?.isTabBarVisible == true)
        #expect(frontWindow.contentView?.frame.height == heightBeforeDrip)
        // Fresh single-tab window opened afterwards must not inherit the pre-shown tab bar flag.
        let fresh = nextRun(f)
        defer { close(fresh) }
        fresh.open([f.files.a])
        await waitOpened(fresh)
        #expect(fresh.frontController?.window.tabGroup?.isTabBarVisible == false)
    }

    @Test("Single-tab restored window keeps tab bar hidden before first image and after restore completes (T182)")
    func singleTabKeepsTabBarHidden() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        f.coordinator.open([f.files.b])
        await waitOpened(f.coordinator)
        f.coordinator.saveWindows()

        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        #expect(await waitUntil { next.front.model?.currentSurface != nil })
        let frontWindow = try #require(next.frontController?.window)
        #expect(frontWindow.tabGroup?.isTabBarVisible == false)
        #expect(await waitUntil(timeout: .seconds(2)) { next.restoring == nil && next.pendingDeferredTabs == nil })
        #expect(frontWindow.tabGroup?.isTabBarVisible == false)
    }

    @Test("Multi-tab saved window hides pre-shown tab bar when all other tabs are missing at finalization (T182)")
    func multiTabAllOthersMissingHidesTabBar() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let gone1 = try GalleryFixtureBuilder.makeFolder("gone1", in: f.files.root)
        let gone2 = try GalleryFixtureBuilder.makeFolder("gone2", in: f.files.root)
        try GalleryFixtureBuilder.writeImage("x.png", in: gone1)
        try GalleryFixtureBuilder.writeImage("x.png", in: gone2)
        f.coordinator.open([f.files.b])
        await waitOpened(f.coordinator)
        let host = try #require(f.coordinator.controllers.last)
        f.coordinator.openBackgroundTab(place(gone1, mode: .singleImage), behind: host)
        f.coordinator.openBackgroundTab(place(gone2, mode: .singleImage), behind: host)
        f.coordinator.saveWindows()

        // Hold gone1/gone2 silent until B opens its host window with a pre-shown tab bar, then remove and answer them.
        let volume = SilentVolume(["gone1", "gone2"])
        defer { volume.answer() }
        let next = nextRun(f, locations: volume.access)
        defer { close(next) }
        next.finishLaunching()
        #expect(await waitUntil { next.controllers.count == 1 && next.frontController != nil })
        let frontWindow = try #require(next.frontController?.window)
        #expect(frontWindow.tabGroup?.isTabBarVisible == true)
        try FileManager.default.removeItem(at: gone1)
        try FileManager.default.removeItem(at: gone2)
        volume.answer()
        #expect(await waitUntil { next.restoring == nil && next.pendingDeferredTabs == nil && next.front.model?.currentSurface != nil })
        #expect(next.controllers.count == 1)
        #expect(frontWindow.tabGroup?.isTabBarVisible == false)
    }

    // MARK: Closing last open window while restored windows wait (T187)

    @Test("Closing the last open window while other restored windows wait keeps a window open (T187)", arguments: [false, true])
    func closeLastWindowPromotesWaitingRestoredWindow(useWindowClose: Bool) async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let folders = try (0..<3).map { index in
            let folder = try GalleryFixtureBuilder.makeFolder("e\(index)", in: f.files.root)
            try GalleryFixtureBuilder.writeImage("x.png", in: folder)
            return folder
        }
        for folder in folders.reversed() {
            f.coordinator.open([folder])
            await waitOpened(f.coordinator)
        }
        f.coordinator.saveWindows()

        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        #expect(await waitUntil { next.controllers.count == 1 && next.frontController != nil })
        let frontWindow = try #require(next.frontController?.window)
        if useWindowClose {
            frontWindow.close()
        } else {
            frontWindow.performClose(nil)
        }
        #expect(next.controllers.count > 0, "closing the last open window must not drop controllers to 0 while restored windows wait")
        #expect(await waitUntil(timeout: .seconds(5)) { next.restoring == nil && next.pendingDeferredTabs == nil })
        #expect(next.controllers.count == 2)
        #expect(Set(names(next)) == [["e1"], ["e2"]])
    }

    // MARK: Preserving Finder window front order for late or deferred restored windows (T189)

    @Test("Late front restored window stays behind a Finder-opened window (T189)")
    func lateFrontWindowStaysBehindFinder() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let b0 = try GalleryFixtureBuilder.makeFolder("b0", in: f.files.root)
        let b1 = try GalleryFixtureBuilder.makeFolder("b1", in: f.files.root)
        let finder = try GalleryFixtureBuilder.makeFolder("finder", in: f.files.root)
        for folder in [b0, b1, finder] { try GalleryFixtureBuilder.writeImage("x.png", in: folder) }
        _ = try await save([[b0], [b1]], in: f)

        let volume = SilentVolume(["b0"])
        defer { volume.answer() }
        let next = nextRun(f, locations: volume.access)
        defer { close(next) }
        next.finishLaunching()
        // Wait for the 30 ms first step so b1 opens while b0 is still silent.
        #expect(await waitUntil(timeout: .seconds(5)) { next.controllers.count == 1 })
        #expect(next.front.model?.place?.url.lastPathComponent == "b1")
        // User opens a window from Finder while b0 is still silent.
        next.open([finder])
        await waitOpened(next)
        #expect(next.front.model?.place?.url.lastPathComponent == "finder")
        // Now b0 answers; it must not steal focus from the Finder window.
        volume.answer()
        #expect(await waitUntil(timeout: .seconds(5)) { next.restoring == nil && next.pendingDeferredTabs == nil && next.controllers.count == 3 })
        #expect(next.front.model?.place?.url.lastPathComponent == "finder")
    }

    @Test("Deferred restored window whose predecessor closed stays behind a Finder-opened window (T189)")
    func deferredWindowWithoutPredecessorStaysBehindFinder() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let d0 = try GalleryFixtureBuilder.makeFolder("d0", in: f.files.root)
        let d1 = try GalleryFixtureBuilder.makeFolder("d1", in: f.files.root)
        let finder = try GalleryFixtureBuilder.makeFolder("finder", in: f.files.root)
        for folder in [d0, d1, finder] { try GalleryFixtureBuilder.writeImage("x.png", in: folder) }
        _ = try await save([[d0], [d1]], in: f)

        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        #expect(await waitUntil { next.restoring == nil && next.controllers.count == 1 })
        let restoredFirst = try #require(next.controllers.first)
        #expect(restoredFirst.model.place?.url.lastPathComponent == "d0")
        // Open a Finder window, then close d0 before d1 is created.
        next.open([finder])
        await waitOpened(next)
        #expect(next.front.model?.place?.url.lastPathComponent == "finder")
        restoredFirst.window.close()
        #expect(await waitUntil(timeout: .seconds(5)) { next.pendingDeferredTabs == nil && next.controllers.count == 2 })
        #expect(next.front.model?.place?.url.lastPathComponent == "finder")
    }

    // MARK: Whole-window close vs close-tab by sender (T188)

    private func saveEightTabWindow(in f: WindowFixture, prefix: String) async throws -> [String] {
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let folders = try (0..<8).map { index in
            let folder = try GalleryFixtureBuilder.makeFolder("\(prefix)\(index)", in: f.files.root)
            try GalleryFixtureBuilder.writeImage("x.png", in: folder)
            return folder
        }
        f.coordinator.open([folders[0]])
        await waitOpened(f.coordinator)
        let host = try #require(f.coordinator.controllers.last)
        for index in (1..<8).reversed() {
            f.coordinator.openBackgroundTab(place(folders[index], mode: .singleImage), behind: host)
        }
        let expected = names(f.coordinator)[0]
        f.coordinator.saveWindows()
        return expected
    }

    @Test("Closing a tab that was dragged out of a restored window leaves the tabs still to come to that window (T188)")
    func draggedOutTabCloses() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let saved = try await saveEightTabWindow(in: f, prefix: "dr")
        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        #expect(await waitUntil { next.controllers.count >= 3 })
        #expect(next.pendingDeferredTabs?.remaining.isEmpty == false)
        let dragged = next.controllers[1]
        let name = try #require(dragged.model.place?.url.lastPathComponent)
        dragged.window.tabGroup?.removeWindow(dragged.window)
        #expect(next.tabGroups.count == 2)
        try f.pressCloseButton(of: dragged.window)
        #expect(await waitUntil { next.pendingDeferredTabs == nil })
        #expect(next.closedTabs.records.map(\.url.lastPathComponent) == [name])
        #expect(names(next) == [saved.filter { $0 != name }])
    }

    @Test("The notice about tabs that were not restored reaches a window that stays (T188)", arguments: [1, 3])
    func noticeAfterClosing(placed: Int) async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let saved = try await saveEightTabWindow(in: f, prefix: "no")
        try FileManager.default.removeItem(at: f.files.root.appendingPathComponent(saved[3]))
        let next = nextRun(f)
        defer { close(next) }
        next.open([f.files.b])
        await waitOpened(next)
        next.finishLaunching()
        #expect(await waitUntil { next.pendingDeferredTabs != nil && next.controllers.count >= placed + 1 })
        #expect(next.pendingDeferredTabs?.remaining.isEmpty == false)
        #expect(await waitUntil { next.sessions.allSatisfy { $0.isTabHidden || ($0.madeFor == nil && $0.archiveOpening == nil) } })
        let staying = try #require(next.controllers.first { $0.model.place?.url.lastPathComponent == "B" })
        let restored = try #require(next.controllers.first { $0 !== staying })
        restored.window.makeKeyAndOrderFront(nil)
        restored.onBecomeKey(restored)
        try f.pressCloseButton(of: restored.window)
        #expect(names(next) == [["B"]] && next.pendingDeferredTabs == nil)
        #expect(staying.model.gallery.notice?.kind == .tabsNotRestored)
    }

    @Test("Closing the restored window while its locations are checked does not leave the tab bar on for later windows (T182, T188)",
          arguments: ["closeButton", "close", "closeAll"], [false, true])
    func closingEarlyResetsTabBar(action: String, othersMissing: Bool) async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let saved = try await saveEightTabWindow(in: f, prefix: "bar")
        if othersMissing {
            for name in saved[1..<7] { try FileManager.default.removeItem(at: f.files.root.appendingPathComponent(name)) }
        }
        let volume = SilentVolume([saved[7]])
        let next = nextRun(f, locations: volume.access)
        defer { volume.answer(); close(next) }
        next.finishLaunching()
        #expect(await waitUntil { next.controllers.count == 1 })
        #expect(next.restoring != nil)
        let window = try #require(next.controllers.first?.window)
        #expect(window.tabGroup?.isTabBarVisible == true)
        switch action {
        case "closeButton": try f.pressCloseButton(of: window)
        case "close": while let window = next.controllers.first?.window { window.performClose(nil) }
        default: #expect(window.tryToPerform(#selector(ViewerWindow.closeAll(_:)), with: nil))
        }
        #expect(next.controllers.isEmpty)
        let fresh = nextRun(f)
        defer { close(fresh) }
        fresh.open([f.files.a])
        await waitOpened(fresh)
        let isVisible = fresh.frontController?.window.tabGroup?.isTabBarVisible
        #expect(isVisible == false)
        // macOS remembers it beyond this run, and the other tests start without it.
        if isVisible == true { fresh.frontController?.window.toggleTabBar(nil) }
    }

    @Test("The notice waits for ⌘W of the first tab, and for a window that ends its operation while the locations answer (T188)",
          arguments: [false, true])
    func noticeNotOnClosingTab(whileChecking: Bool) async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let folders = try (0..<3).map { try GalleryFixtureBuilder.makeFolder("q\($0)", in: f.files.root) }
        for folder in folders { try GalleryFixtureBuilder.writeImage("x.png", in: folder) }
        f.coordinator.open([folders[0]])
        await waitOpened(f.coordinator)
        let first = try #require(f.coordinator.controllers.last)
        for folder in folders.dropFirst().reversed() { f.coordinator.openBackgroundTab(place(folder, mode: .singleImage), behind: first) }
        f.coordinator.saveWindows()
        try FileManager.default.removeItem(at: folders[2])
        let volume = SilentVolume(whileChecking ? ["q1"] : [])
        let next = nextRun(f, locations: volume.access)
        defer { volume.answer(); close(next) }
        if whileChecking { next.open([f.files.b]) }
        next.finishLaunching()
        #expect(await waitUntil { whileChecking ? next.controllers.count == 2 : next.pendingDeferredTabs != nil })
        let host = try #require(next.controllers.first { $0.model.place?.url.lastPathComponent == "q0" })
        if whileChecking {
            #expect(next.restoring != nil)
            host.onBecomeKey(host)
            let release = DispatchSemaphore(value: 0)
            let batch = Task {
                _ = await host.model.batchRunner.run(
                    kind: .copy, items: [0], name: { "\($0)" },
                    perform: { item -> Int in
                        release.wait()
                        return item
                    },
                    rollback: { _ in }
                )
            }
            #expect(await waitUntil { host.model.batchRunner.isRunning })
            try f.pressCloseButton(of: host.window)
            volume.answer()
            #expect(await waitUntil { next.restoring == nil })
            #expect(host.model.gallery.notice?.kind != .tabsNotRestored)
            release.signal()
            await batch.value
            #expect(await waitUntil { next.controllers.count == 1 })
        } else {
            #expect(next.controllers.count == 1 && next.pendingDeferredTabs?.remaining.count == 1)
            host.window.performClose(nil)
        }
        #expect(names(next) == [[whileChecking ? "B" : "q1"]])
        #expect(await waitUntil(timeout: .seconds(5)) { next.controllers.first?.model.gallery.notice?.kind == .tabsNotRestored })
    }

    @Test("After Close All the notice comes in the window that stays because of its operation (T188)")
    func noticeAfterCloseAll() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let saved = try await saveEightTabWindow(in: f, prefix: "ca")
        try FileManager.default.removeItem(at: f.files.root.appendingPathComponent(saved[3]))
        let next = nextRun(f)
        defer { close(next) }
        next.open([f.files.b])
        await waitOpened(next)
        next.finishLaunching()
        #expect(await waitUntil { next.pendingDeferredTabs != nil && next.controllers.count >= 4 })
        let staying = try #require(next.controllers.first { $0.model.place?.url.lastPathComponent == "B" })
        let restored = try #require(next.controllers.first { $0 !== staying })
        restored.onBecomeKey(restored)
        let release = DispatchSemaphore(value: 0)
        let batch = Task {
            _ = await staying.model.batchRunner.run(
                kind: .copy, items: [0], name: { "\($0)" },
                perform: { item -> Int in
                    release.wait()
                    return item
                },
                rollback: { _ in throw FileOrganizationError.permissionDenied }
            )
        }
        #expect(await waitUntil { staying.model.batchRunner.isRunning })
        #expect(restored.window.tryToPerform(#selector(ViewerWindow.closeAll(_:)), with: nil))
        #expect(await waitUntil { next.controllers.count == 1 })
        release.signal()
        await batch.value
        #expect(await waitUntil(timeout: .seconds(5)) { staying.model.gallery.notice?.kind == .tabsNotRestored })
        #expect(names(next) == [["B"]])
    }

    @Test("The notice comes also when a file operation cannot be ended and its window stays (T188)")
    func noticeWhenWindowStays() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let saved = try await saveEightTabWindow(in: f, prefix: "st")
        try FileManager.default.removeItem(at: f.files.root.appendingPathComponent(saved[3]))
        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        #expect(await waitUntil { next.pendingDeferredTabs != nil && next.controllers.count == 3 })
        let host = try #require(next.frontController)
        let release = DispatchSemaphore(value: 0)
        let enteredFlag = OSAllocatedUnfairLock(initialState: false)
        let batch = Task {
            _ = await host.model.batchRunner.run(
                kind: .copy, items: [0], name: { "\($0)" },
                perform: { item -> Int in
                    enteredFlag.withLock { $0 = true }
                    release.wait()
                    return item
                },
                rollback: { _ in throw FileOrganizationError.permissionDenied }
            )
        }
        #expect(await waitUntil { enteredFlag.withLock { $0 } })
        try f.pressCloseButton(of: host.window)
        #expect(next.controllers.count == 1 && next.controllers.first === host && next.pendingDeferredTabs == nil)
        #expect(host.model.gallery.notice?.kind != .tabsNotRestored, "it could still close")
        release.signal()
        await batch.value
        #expect(await waitUntil { host.model.gallery.notice?.kind == .tabsNotRestored })
        #expect(next.controllers.count == 1)
    }

    @Test("A tab in the closed tabs is not counted as not restored when its location turns out to be gone (T188)")
    func givenUpTabIsNotCounted() async throws {
        let previousLimit = LocationChecks.startLimit
        LocationChecks.startLimit = .seconds(2)
        defer { LocationChecks.startLimit = previousLimit }
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let saved = try await saveEightTabWindow(in: f, prefix: "co")
        let volume = SilentVolume([saved[3]])
        let next = nextRun(f, locations: volume.access)
        defer { volume.answer(); close(next) }
        next.open([f.files.b])
        await waitOpened(next)
        next.finishLaunching()
        #expect(await waitUntil { next.controllers.count == 2 })
        #expect(await waitUntil { next.sessions.allSatisfy { $0.isTabHidden || ($0.madeFor == nil && $0.archiveOpening == nil) } })
        #expect(next.restoring != nil)
        let restored = try #require(next.controllers.first { $0.model.place?.url.lastPathComponent == saved[0] })
        try f.pressCloseButton(of: restored.window)
        #expect(Set(next.closedTabs.records.map(\.url.lastPathComponent)) == Set(saved))
        try FileManager.default.removeItem(at: f.files.root.appendingPathComponent(saved[3]))
        volume.answer()
        #expect(await waitUntil(timeout: .seconds(5)) { next.restoring == nil })
        #expect(names(next) == [["B"]] && next.front.model?.gallery.notice?.kind != .tabsNotRestored)
        #expect(next.closedTabs.records.count == 8)
    }

    @Test("Close All closes everything, also what is still to come (T188)", arguments: [[8], [1, 1, 1], [3, 1]], [false, true])
    func closeAllWhileRestoring(tabs: [Int], midDrip: Bool) async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        var saved: Set<String> = []
        for (window, count) in tabs.enumerated() {
            let folders = try (0..<count).map { try GalleryFixtureBuilder.makeFolder("w\(window)t\($0)", in: f.files.root) }
            for folder in folders { try GalleryFixtureBuilder.writeImage("x.png", in: folder) }
            f.coordinator.open([folders[0]])
            await waitOpened(f.coordinator)
            let host = try #require(f.coordinator.controllers.last)
            for folder in folders.dropFirst().reversed() { f.coordinator.openBackgroundTab(place(folder, mode: .singleImage), behind: host) }
            saved.formUnion(folders.map(\.lastPathComponent))
        }
        f.coordinator.saveWindows()
        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        let enough = midDrip ? 2 : 1
        #expect(await waitUntil { next.controllers.count >= enough })
        let window = try #require(next.controllers.first?.window)
        #expect(window.tryToPerform(Selector(("closeAll:")), with: nil), "a viewer window takes the command before the app does")
        try await Task.sleep(for: .milliseconds(300))
        #expect(next.controllers.isEmpty && next.restoring == nil && next.pendingDeferredTabs == nil)
        #expect(Set(next.closedTabs.records.map(\.url.lastPathComponent)) == saved)
    }

    @Test(
        "Close button and Close Window menu close the whole 8-tab window pre-drip and mid-drip (T188)",
        arguments: ["closeButton", "closeWindowMenu"], [false, true]
    )
    func wholeWindowCloseActions(action: String, midDrip: Bool) async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let savedNames = try await saveEightTabWindow(in: f, prefix: "wc\(midDrip ? "m" : "p")\(action.prefix(2))")

        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        if midDrip {
            #expect(await waitUntil(timeout: .seconds(5)) { next.restoring == nil && next.controllers.count >= 2 && next.controllers.count < 8 })
        } else {
            #expect(await waitUntil(timeout: .seconds(5)) { next.restoring == nil && next.controllers.count == 1 })
        }
        let frontWindow = try #require(next.frontController?.window)
        if action == "closeButton" {
            try f.pressCloseButton(of: frontWindow)
        } else {
            f.chooseCloseWindow(of: frontWindow)
        }
        #expect(next.controllers.isEmpty, "whole-window close (\(action), midDrip: \(midDrip)) must close all tabs without promoting")
        let closed = next.closedTabs.records.map(\.url.lastPathComponent)
        #expect(closed.first == savedNames.first && closed.sorted() == savedNames.sorted(), "the front tab returns first")
        // Tabs that were already there come before those still to come.
        if !midDrip { #expect(closed == savedNames) }
        #expect(next.pendingDeferredTabs == nil)
        #expect(next.front.hasClosedTabs)
    }

    @Test(
        "Close Tab menu and performClose(nil) close only the front tab on an 8-tab restored window (T188)",
        arguments: ["closeTabMenu", "nilSender"], [false, true]
    )
    func closeTabActionsPreserveRemainingTabs(action: String, midDrip: Bool) async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let savedNames = try await saveEightTabWindow(in: f, prefix: "ct\(midDrip ? "m" : "p")\(action.prefix(2))")
        let expected = Array(savedNames.dropFirst())

        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        if midDrip {
            #expect(await waitUntil(timeout: .seconds(5)) { next.restoring == nil && next.controllers.count >= 2 && next.controllers.count < 8 })
        } else {
            #expect(await waitUntil(timeout: .seconds(5)) { next.restoring == nil && next.controllers.count == 1 })
        }
        let frontWindow = try #require(next.frontController?.window)
        if action == "closeTabMenu" {
            let menuItem = NSMenuItem(title: "Close Tab", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
            menuItem.keyEquivalentModifierMask = [.command]
            frontWindow.performClose(menuItem)
        } else {
            frontWindow.performClose(nil)
        }
        #expect(await waitUntil(timeout: .seconds(5)) { next.pendingDeferredTabs == nil && next.controllers.count == 7 })
        #expect(next.tabGroups.count == 1)
        #expect(names(next) == [expected])
    }

    // MARK: Quit hiding and zero disk calls in windowWillClose (T058)

    @Test("Quitting with a silent folder hides windows before querying the disk, starts no reading, and makes no bookmark (T058)",
          .timeLimit(.minutes(1)), arguments: [true, false])
    func quitHidesWindowsBeforeDiskQuery(restoreOn: Bool) async throws {
        final class SpyWindow: NSWindow {
            let orderedOut = LockedFlag()
            init() {
                super.init(contentRect: CGRect(x: -6000, y: -6000, width: 800, height: 600),
                           styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            }
            override func orderOut(_ sender: Any?) {
                orderedOut.set()
                super.orderOut(sender)
            }
        }
        let volume = SilentVolume()
        let bookmarkCalls = LockedFlag()
        let windowsVisibleAtFirstQuery = LockedBoolArray()
        let quitting = LockedFlag()
        let spyWindows = LockedBox<[SpyWindow]>([])
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let origItemKind = volume.access.itemKind
        var access = volume.access
        access.bookmark = { url in
            bookmarkCalls.set()
            return try MacBookmarkStore().createBookmark(for: url)
        }
        access.itemKind = { bookmark, targetPath, completion in
            if quitting.value {
                let anyVisible = spyWindows.value.contains { !$0.orderedOut.value }
                windowsVisibleAtFirstQuery.append(anyVisible)
            }
            origItemKind(bookmark, targetPath, completion)
        }
        let frameName = "T058QuitTest.\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "NSWindow Frame \(frameName)") }
        let context = ViewerAppContext(settingsStore: f.files.store, locationAccess: access)
        let coordinator = WindowCoordinator(
            context: context,
            makeModel: {
                MacViewerModel(context: context, isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { CountingDecodeTransport() }),
                               trashOperator: f.files.trash, clipboardPresenter: RevealRecorder())
            },
            makeWindow: {
                let window = SpyWindow()
                spyWindows.update { $0.append(window) }
                return window
            },
            frameName: frameName
        )
        let delegate = ImageViewerAppDelegate()
        delegate.coordinator = coordinator
        context.settings.update { $0.restoreWindowsAndTabs = restoreOn }
        coordinator.open([f.files.a])
        coordinator.open([f.files.b])
        #expect(await waitUntil {
            coordinator.controllers.count == 2 && coordinator.controllers.allSatisfy { $0.model.shownPlace != nil && $0.model.archiveOpening == nil }
        })
        let expectedOrder = names(coordinator)
        let controllerA = coordinator.controllers[0]
        let controllerB = coordinator.controllers[1]
        let expectedFrame = controllerB.window.frame
        var callbackCount = 0
        for controller in coordinator.controllers {
            controller.onBecomeKey = { _ in callbackCount += 1 }
            controller.onTabsChange = { callbackCount += 1 }
            controller.onFullscreenChange = { _ in callbackCount += 1 }
        }
        let priorLooksA = volume.looks(at: "A")
        let priorLooksB = volume.looks(at: "B")
        volume.silence(["B"])
        let answer = Task.detached { try? await Task.sleep(for: .seconds(4)); volume.answer() }

        bookmarkCalls.reset()
        quitting.set()
        let start = ContinuousClock.now
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        let elapsed = start.duration(to: .now)

        #expect(!controllerA.window.isVisible && !controllerB.window.isVisible)
        #expect(spyWindows.value.allSatisfy { $0.orderedOut.value })
        #expect(callbackCount == 0, "hiding windows must not fire callbacks or start new readings")
        #expect(!bookmarkCalls.value, "quitting must not call createBookmark")
        #expect(elapsed < .seconds(3), "saving must end within quitLimit (got \(elapsed))")

        let list = try savedList(f)
        if restoreOn {
            #expect(list.tabCount == 2 && list.omittedCount == 0)
            #expect(list.windows.count == expectedOrder.count)
            #expect(list.windows.map(\.frontTab) == [0, 0])
            #expect(Set(list.grants.compactMap { MacBookmarkStore.expectedURL(of: $0)?.lastPathComponent }) == ["A", "B"])
            let savedFrame = OffscreenWindow()
            #expect(savedFrame.setFrameUsingName(frameName))
            #expect(savedFrame.frame == expectedFrame)
            #expect(windowsVisibleAtFirstQuery.values.allSatisfy { !$0 }, "all windows must be hidden before querying folders")
            #expect(!windowsVisibleAtFirstQuery.values.isEmpty)
        } else {
            #expect(list == .empty)
            #expect(volume.looks(at: "A") == priorLooksA && volume.looks(at: "B") == priorLooksB)
            #expect(windowsVisibleAtFirstQuery.values.isEmpty)
        }
        await answer.value
    }

    @Test("windowWillClose makes zero disk calls when closing a tab or window (T058)")
    func windowWillCloseMakesZeroDiskCalls() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.coordinator.open([f.files.a])
        await waitOpened(f.coordinator)
        let controller = try #require(f.coordinator.controllers.first)
        // Simulate a tab whose shownPlace is nil (e.g. a silent folder that never finished listing).
        controller.model.shownPlace = nil
        var closeRecord: ClosedTabRecord?
        controller.onClose = { _, record in closeRecord = record }

        let before = ContinuousClock.now
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: controller.window))
        let elapsed = before.duration(to: .now)
        #expect(elapsed < .milliseconds(100))
        #expect(closeRecord != nil)
    }

    @Test("A file from Finder that starts the app, including a silent one, opens its window and no empty one beside it (T017)")
    func finderLaunchSilentFileNoEmptyWindow() async throws {
        let silent = SilentVolume(["silent.png"])
        defer { silent.answer() }
        let f = try WindowFixture(locations: silent.access)
        defer { f.cleanUp() }

        let silentFile = f.files.root.appendingPathComponent("silent.png")
        try GalleryFixtureBuilder.writeImage("silent.png", in: f.files.root)

        f.coordinator.open([silentFile])
        f.coordinator.openEmptyWindowIfNeeded()

        // While the silent itemKind look is in flight, no empty window may appear.
        #expect(f.coordinator.controllers.isEmpty)
        // After the 200 ms kind deadline expires, exactly one window opens for the file.
        #expect(await waitUntil { f.coordinator.controllers.count == 1 })
        #expect(f.coordinator.controllers.count == 1)
        #expect(f.coordinator.controllers[0].model.session.accessMode == .singleFile(url: silentFile))
    }

    @Test("A folder below /private/var passed in both /var and /private/var spellings opens once (T017)")
    func privateVarDualSpellingOpensOnce() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let canonicalPath = ContainerLocation.canonicalize(f.files.a).path
        guard canonicalPath.hasPrefix("/private/var/") else { return }
        let varPath = String(canonicalPath.dropFirst("/private".count))
        let privateURL = URL(filePath: canonicalPath, directoryHint: .isDirectory)
        let varURL = URL(filePath: varPath, directoryHint: .isDirectory)

        f.coordinator.open([varURL, privateURL])
        #expect(await waitUntil { f.coordinator.controllers.count == 1 && f.coordinator.controllers[0].model.archiveOpening == nil })
        #expect(f.coordinator.controllers.count == 1)
        #expect(f.coordinator.controllers[0].model.currentFolderURL?.path == canonicalPath)
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool { lock.withLock { flag } }
    func set() { lock.withLock { flag = true } }
    func reset() { lock.withLock { flag = false } }
}

private final class LockedBoolArray: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Bool] = []
    var values: [Bool] { lock.withLock { items } }
    func append(_ item: Bool) { lock.withLock { items.append(item) } }
}

private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: T
    init(_ value: T) { storage = value }
    var value: T { lock.withLock { storage } }
    func update(_ body: (inout T) -> Void) { lock.withLock { body(&storage) } }
}
