import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T043 (contract C6, FR-008a, SC-004a). Two fixtures over the same files stand for two runs of the app.
@Suite("019 Restoring windows and tabs (T043)", .serialized)
@MainActor
struct WindowRestoreTests {
    /// The next start of the app on the files and settings of `f`.
    private func nextRun(_ f: WindowFixture) -> WindowCoordinator {
        let context = ViewerAppContext(settingsStore: f.files.store)
        return WindowCoordinator(
            context: context,
            makeModel: {
                MacViewerModel(context: context, isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { CountingDecodeTransport() }),
                               trashOperator: f.files.trash, clipboardPresenter: RevealRecorder())
            },
            makeWindow: { OffscreenWindow() }, frameName: nil
        )
    }

    private func close(_ c: WindowCoordinator) { for controller in c.controllers { controller.window.close() } }

    private func place(_ folder: URL, item: String? = nil, mode: BrowserViewMode = .browser) -> ClosedTabRecord {
        ClosedTabRecord(location: .folder(ContainerLocation.canonicalize(folder)), currentItemID: item, viewMode: mode,
                        grant: TabAccess(grant: nil, root: folder))
    }

    private func names(_ c: WindowCoordinator) -> [[String]] {
        c.tabGroups.map { $0.map { $0.model.place?.url.lastPathComponent ?? "-" } }
    }

    private func isFront(_ controller: ViewerWindowController) -> Bool {
        controller.window.tabGroup?.selectedWindow.map { $0 === controller.window } ?? true
    }

    private func savedList(_ f: WindowFixture) throws -> SavedWindowList { try #require(f.files.context.savedWindows).load() }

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
        next.finishLaunching()
        #expect(names(next).first == before.first && Set(names(next)) == Set(before))
        #expect(next.sessions.allSatisfy { $0.gallery.notice == nil })
        for controller in next.controllers {
            #expect((controller.model.madeFor == nil) == isFront(controller))
            #expect(controller.model.session.entries.isEmpty != isFront(controller))
        }
        let fronts = next.tabGroups.compactMap { $0.first(where: isFront)?.model.place?.url.lastPathComponent }
        #expect(Set(fronts) == ["t2", "t7", "t19"] && next.front.model?.place?.url.lastPathComponent == "t19")
        let t19 = try #require(next.front.model), t2 = try #require(next.sessions.first { $0.place?.url.lastPathComponent == "t2" })
        #expect(t19.session.currentEntry?.id == "y.png" && t19.viewMode == .singleImage && t2.viewMode == .browser)
        // A crash from here on restores nothing.
        #expect(try savedList(f) == .empty)
        let afterCrash = nextRun(f)
        defer { close(afterCrash) }
        afterCrash.finishLaunching()
        #expect(names(afterCrash) == [["-"]])
    }

    @Test("Archives, files opened alone, and folders below the allowed one return with the access they had")
    func kinds() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let c = f.coordinator
        c.open([f.files.archive, f.files.a.appendingPathComponent("img002.png")])
        #expect(await waitUntil { c.controllers[0].model.isArchiveSession })
        c.open([f.files.a])
        let host = try #require(c.front.model)
        host.openTreeNodeInNewTab(f.files.nested, isArchive: false)
        c.openInFrontWindow(f.files.a)
        c.saveWindows()
        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        #expect(next.controllers.count == 4)
        #expect(await waitUntil { next.sessions.contains(where: \.isArchiveSession) })
        let file = try #require(next.sessions.first { if case .singleFile = $0.session.accessMode { true } else { false } })
        #expect(file.entryNames == ["img002.png"] && file.authorizedParentRootURL == nil)
        let nested = try #require(next.controllers.first { $0.model.madeFor != nil })
        #expect(nested.window.title == "nested")
        nested.window.tabGroup?.selectedWindow = nested.window
        next.updateVisibility()
        #expect(nested.model.entryNames == ["inner.png"] && nested.model.authorizedParentRootURL?.lastPathComponent == "A")
    }

    @Test("With 41 tabs, 40 return, every front tab among them, and missing locations are counted in the same notice")
    func tooManyAndMissing() throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        let c = f.coordinator
        c.open([f.files.a])
        let first = try #require(c.controllers.first)
        for _ in 0..<39 { c.openBackgroundTab(place(f.files.nested), behind: first) }
        c.open([f.files.b])
        #expect(c.controllers.count == 41)
        c.saveWindows()
        let list = try savedList(f)
        #expect(list.tabCount == 40 && list.omittedCount == 1)
        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        #expect(next.controllers.count == 40 && next.front.model?.place?.url.lastPathComponent == "B")
        let notices = next.sessions.compactMap(\.gallery.notice)
        #expect(notices.count == 1 && notices.first?.kind == .tabsNotRestored && notices.first?.text.contains("1") == true)
        next.saveWindows()
        try FileManager.default.removeItem(at: f.files.nested)
        let third = nextRun(f)
        defer { close(third) }
        third.finishLaunching()
        #expect(names(third) == [["B"], ["A"]])
        #expect(third.front.model?.gallery.notice?.text.contains("38") == true)
    }

    @Test("When nothing can be restored the app starts with one empty window and the notice")
    func allMissing() throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        f.coordinator.open([f.files.b])
        f.coordinator.saveWindows()
        // A bookmark follows a folder into the Trash.
        try FileManager.default.moveItem(at: f.files.b, to: try GalleryFixtureBuilder.makeFolder(".Trash", in: f.files.root).appendingPathComponent("B"))
        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        #expect(names(next) == [["-"]] && next.front.model?.gallery.notice?.kind == .tabsNotRestored)
    }

    @Test("Items opened from Finder at the start open in addition and come to the front, before or after the launch ends")
    func openedFromFinder() throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        f.coordinator.open([f.files.a])
        f.coordinator.saveWindows()
        let next = nextRun(f)
        defer { close(next) }
        next.open([f.files.b])
        next.finishLaunching()
        #expect(names(next) == [["B"], ["A"]])
        next.open([f.files.nested])
        #expect(names(next).first == ["nested"] && next.controllers.count == 3)
    }

    @Test("With the setting off nothing is stored, and turning it off empties the list")
    func settingOff() throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let settings = f.files.context.settings
        let file = try #require(f.files.context.savedWindows).fileURL
        f.coordinator.open([f.files.a])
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
        next.finishLaunching()
        #expect(names(next) == [["-"]])
    }

    @Test("A restored tab whose folder goes away before it is first shown stays and shows the missing-folder state")
    func goesAwayLater() throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        f.coordinator.open([f.files.a])
        f.coordinator.openBackgroundTab(place(f.files.b))
        f.coordinator.saveWindows()
        let next = nextRun(f)
        defer { close(next) }
        next.finishLaunching()
        try FileManager.default.moveItem(at: f.files.b, to: f.files.root.appendingPathComponent("away"))
        let tab = next.tabGroups[0][1]
        tab.window.tabGroup?.selectedWindow = tab.window
        next.updateVisibility()
        #expect(next.controllers.count == 2 && tab.model.missingLocation?.name == "B" && tab.window.title == "B")
    }

    @Test("Hostile lists open nothing outside the allowed folder, and a list that cannot be emptied is not used")
    func hostile() throws {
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
        next.finishLaunching()
        #expect(names(next) == [["-"]] && next.front.model?.gallery.notice?.text.contains("5") == true)

        f.coordinator.open([f.files.a])
        f.coordinator.saveWindows()
        let folder = store.fileURL.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
        let locked = nextRun(f)
        defer { close(locked) }
        locked.finishLaunching()
        #expect(names(locked) == [["-"]])
    }

    @Test("Restoring 3 windows with 20 tabs delays the first image by at most 500 ms")
    func budget() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        for count in [7, 7, 6] {
            f.coordinator.open([f.files.b])
            for _ in 1..<count { f.coordinator.openBackgroundTab(place(f.files.nested)) }
        }
        f.coordinator.saveWindows()
        let list = try savedList(f)
        func firstImage(_ start: (WindowCoordinator) -> Void) async -> Duration {
            let next = nextRun(f)
            defer { close(next) }
            let began = ContinuousClock.now
            start(next)
            #expect(await waitUntil { next.front.model?.currentSurface != nil })
            return ContinuousClock.now - began
        }
        var best = Duration.seconds(60)
        for attempt in 1...3 where best > PerfBudget.scaled(.milliseconds(500)) {
            try f.files.context.savedWindows?.erase()
            let plain = await firstImage { $0.open([f.files.b]) }
            try f.files.context.savedWindows?.save(list)
            let restored = await firstImage { $0.finishLaunching() }
            best = min(best, restored - plain)
            print("PERF restore 20 tabs: first image after \(restored), without \(plain) (attempt \(attempt))")
        }
        #expect(best <= PerfBudget.scaled(.milliseconds(500)))
    }
}
