import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T017 (contract C1, FR-001, SC-001).
@Suite("019 Session isolation (T017)", .serialized)
@MainActor
struct SessionIsolationTests {
    private struct Snapshot: Equatable {
        let access: AccessMode
        let entryIDs: [String]
        let currentID: String?
        let transform: ViewTransform
        let viewMode: BrowserViewMode
        let options: SessionViewOptions
        let filterText: String
        let filterKind: MediaKindFilter
        let tagFilter: TagFilterState
        let selection: BrowserSelection
        let highlighted: String?
        let sidebar: Bool
        let sidebarMode: SidebarMode
        let history: NavigationHistory
        let hasUndo: Bool

        @MainActor init(_ m: MacViewerModel) {
            access = m.session.accessMode
            entryIDs = m.session.entries.map(\.id)
            currentID = m.session.currentEntry?.id
            transform = m.session.transform
            viewMode = m.viewMode
            options = m.viewOptions
            filterText = m.filterText
            filterKind = m.filterKind
            tagFilter = m.tagFilter
            selection = m.browserSelection
            highlighted = m.browserSelectedID
            sidebar = m.session.isSidebarVisible
            sidebarMode = m.sidebarMode
            history = m.gallery.history
            hasUndo = m.lastUndoableAction != nil
        }
    }

    @Test("100 mixed actions in one of three windows change nothing in the other two")
    func isolation() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let active = await f.session(showing: f.a)
        let same = await f.session(showing: f.a)
        let other = await f.session(showing: f.b)
        same.selectEntry(at: 2)
        same.zoomBy(factor: 2)
        same.browserSelection.toggle("img002.png")
        other.viewMode = .singleImage
        other.rotateClockwise()
        other.toggleRotationLock()
        let before = [Snapshot(same), Snapshot(other)]

        let nested = try #require(ContainerLocation.folder(f.nested, authorizedRoot: f.a))
        let home = try #require(ContainerLocation.folder(f.a, authorizedRoot: f.a))
        let actions: [@MainActor () async -> Void] = [
            { await active.navigateItem(.next) },
            { active.zoomBy(factor: 1.5) },
            { active.panBy(delta: CGPoint(x: 9, y: 4)) },
            { active.rotateClockwise() },
            { active.toggleZoomLock() },
            { active.toggleRotationLock() },
            { active.setBrowserSort(key: .fileSize, ascending: false) },
            { active.updateGallerySettings { $0.browserLayoutStyle = .justified } },
            { active.updateGallerySettings { $0.thumbnailCardSize += 10 } },
            { active.filterText = "img00" },
            { active.filterKind = .images },
            { active.toggleTagFilter(.red) },
            { active.browserSelection.toggle("img003.png") },
            { active.moveBrowserSelection(.down) },
            { active.clearAllFilters() },
            { active.toggleBrowserMode() },
            { active.toggleSidebar(); active.sidebarMode = .files },
            { await active.openContainer(nested, origin: .user) },
            { await active.navigateBack() },
            { await active.openContainer(home, origin: .user) },
        ]
        for step in 0..<100 { await actions[step % actions.count]() }
        #expect(active.gallery.history != same.gallery.history)
        #expect([Snapshot(same), Snapshot(other)] == before)
    }

    @Test("Scrolling and working in one window keeps the scroll position of another (T088)")
    func scrollPosition() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        for index in 7...60 { try GalleryFixtureBuilder.writeImage(String(format: "img%03d.png", index), in: f.files.a) }
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 2 })
        try #require(f.coordinator.controllers.count == 2)
        let windows = f.coordinator.controllers.map(\.window)
        let models = f.coordinator.controllers.map(\.model)
        for model in models {
            await model.scanCoordinator.waitUntilIdle()
            model.viewMode = .browser
        }
        func scroller(_ window: NSWindow) -> NSScrollView? {
            window.contentView?.layoutSubtreeIfNeeded()
            func find(_ view: NSView) -> [NSScrollView] {
                ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(find)
            }
            return window.contentView.map(find)?.filter { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 600 }
                .max { $0.frame.width < $1.frame.width }
        }
        #expect(await waitUntil { windows.allSatisfy { scroller($0) != nil } })
        let first = try #require(scroller(windows[0]))
        let second = try #require(scroller(windows[1]))
        second.contentView.scroll(to: CGPoint(x: 0, y: 300))
        second.reflectScrolledClipView(second.contentView)
        try await Task.sleep(for: .milliseconds(200))
        #expect(abs(second.contentView.bounds.minY - 300) < 1)

        first.contentView.scroll(to: CGPoint(x: 0, y: 550))
        first.reflectScrolledClipView(first.contentView)
        #expect(abs(first.contentView.bounds.minY - 550) < 1)
        models[0].browserSelectedID = "img060.png"
        models[0].browserSelection.toggle("img050.png")
        models[0].updateGallerySettings { $0.browserSortAscending = false }
        models[0].updateGallerySettings { $0.thumbnailCardSize += 20 }
        models[0].toggleBrowserMode()
        try await Task.sleep(for: .milliseconds(300))
        #expect(scroller(windows[1]) === second)
        #expect(abs(second.contentView.bounds.minY - 300) < 1)
    }
}
