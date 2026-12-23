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
}
