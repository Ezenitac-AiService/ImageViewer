import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T040 (contract C5, FR-007–FR-010, SC-002, SC-004) with real windows and AppKit's own tabs.
@Suite("019 Tabs (T040)", .serialized)
@MainActor
struct TabFlowTests {
    private func place(_ folder: URL, item: String? = nil, mode: BrowserViewMode = .browser) -> ClosedTabRecord {
        ClosedTabRecord(location: .folder(ContainerLocation.canonicalize(folder)), currentItemID: item, viewMode: mode)
    }

    private func tabs(_ f: WindowFixture) -> [String] {
        (f.coordinator.tabGroups.first ?? []).map { $0.model.place?.url.lastPathComponent ?? "-" }
    }

    /// Selects a tab as a click does.
    private func select(_ controller: ViewerWindowController, _ f: WindowFixture) {
        controller.window.tabGroup?.selectedWindow = controller.window
        f.makeKey(controller.window)
    }

    @Test("A background tab comes right after the current one, which stays in front, and loads only when it is shown")
    func backgroundTabs() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 1 })
        #expect(await f.shown())
        let first = try #require(c.controllers.first)
        let b = try #require(c.openBackgroundTab(place(f.files.b, item: "img003.png")))
        c.openBackgroundTab(place(f.files.nested))
        #expect(tabs(f) == ["A", "nested", "B"])
        #expect(c.front.model === first.model && first.window.tabGroup?.selectedWindow === first.window)
        #expect(b.model.session.entries.isEmpty && b.window.title == "B")
        select(b, f)
        #expect(await f.shown())
        #expect(c.front.model === b.model)
        #expect(b.model.currentFolderURL?.lastPathComponent == "B" && b.model.session.currentEntry?.id == "img003.png")
        #expect(b.model.viewMode == .browser && b.model.madeFor == nil)
        #expect(first.model.session.currentEntry?.id == "img001.png")
    }

    @Test("⌘T opens the same place in front, or an empty start view")
    func newTab() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        c.newTab()
        #expect(c.controllers.count == 1 && c.front.model?.place == nil)
        c.newTab()
        #expect(tabs(f) == ["-", "-"])
        c.openInFrontWindow(f.files.a)
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.front.model?.currentFolderURL == f.files.a })
        #expect(await f.shown())
        c.front.model?.selectEntry(at: 2)
        c.newTab()
        #expect(await f.shown())
        #expect(tabs(f) == ["-", "A", "A"])
        #expect(await f.shown())
        #expect(c.front.model === c.tabGroups[0][2].model)
        #expect(c.front.model?.session.currentEntry?.id == "img003.png")
        c.front.model?.selectEntry(at: 0)
        #expect(c.tabGroups[0][1].model.session.currentEntry?.id == "img003.png")
    }

    @Test("Closed tabs reopen newest first with folder, archive or file, item, and mode, right after the current tab")
    func reopening() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 1 })
        let home = try #require(c.controllers.first)
        let archive = try #require(c.openTab(ClosedTabRecord(location: .archive(ContainerLocation.canonicalize(f.files.archive), parentFolder: ContainerLocation.canonicalize(f.files.a)),
                                                             currentItemID: nil, viewMode: .singleImage)))
        #expect(await waitUntil { archive.model.session.entries.count > 1 })
        archive.model.selectEntry(at: 1)
        let item = archive.model.session.currentEntry?.id
        select(home, f)
        let b = try #require(c.openTab(place(f.files.b, item: "img004.png")))
        let file = f.files.b.appendingPathComponent("img002.png")
        let single = try #require(c.openTab(nil))
        single.model.openSelectedURL(file, acquireSecurityScope: false)
        #expect(await waitUntil { single.model.session.accessMode == .singleFile(url: ContainerLocation.canonicalize(file)) })
        for controller in [archive, b, single] { controller.window.close() }
        #expect(c.controllers.count == 1 && c.closedTabs.records.count == 3)

        await f.reopen()
        #expect(c.front.model?.session.accessMode == .singleFile(url: ContainerLocation.canonicalize(file)))
        select(home, f)
        await f.reopen()
        #expect(c.front.model?.session.currentEntry?.id == "img004.png" && c.front.model?.viewMode == .browser)
        #expect(tabs(f) == ["A", "B", "img002.png"])
        await f.reopen()
        #expect(await waitUntil { c.front.model?.isArchiveSession == true && c.front.model?.session.currentEntry?.id == item })
        #expect(c.front.model?.viewMode == .singleImage)
        #expect(c.closedTabs.isEmpty)
        await f.reopen()
        #expect(c.controllers.count == 4)
    }

    @Test("A location that is gone is reported and opens no tab; the next one still opens")
    func unavailable() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 1 })
        let gone = try GalleryFixtureBuilder.makeFolder("gone", in: f.files.root)
        for folder in [f.files.b, gone] { c.openTab(place(folder))?.window.close() }
        try FileManager.default.removeItem(at: gone)
        await f.reopen()
        #expect(c.controllers.count == 1)
        #expect(c.front.model?.gallery.notice?.kind == .closedTabUnavailable)
        #expect(c.front.model?.gallery.notice?.text.contains("gone") == true)
        #expect(c.front.model?.gallery.notice?.text.contains("/") == false)
        await f.reopen()
        #expect(tabs(f) == ["A", "B"])
    }

    @Test("A folder, an archive, and a file that cannot be read open no tab, and the message does not call them missing (T114)")
    func unreadable() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 1 })
        let folder = ContainerLocation.canonicalize(f.files.b)
        let archive = ContainerLocation.canonicalize(f.files.archive)
        let file = ContainerLocation.canonicalize(f.files.a).appendingPathComponent("img002.png")
        let records = [place(f.files.nested), place(f.files.b),
                       ClosedTabRecord(location: .archive(archive, parentFolder: archive.deletingLastPathComponent()), currentItemID: nil, viewMode: .browser),
                       ClosedTabRecord(location: .folder(file.deletingLastPathComponent()), currentItemID: "img002.png", viewMode: .singleImage, openedAsSingleFile: true)]
        for record in records { c.openTab(record)?.window.close() }
        for url in [folder, archive, file] { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path) }
        defer { for url in [folder, archive, file] { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path) } }
        for name in ["img002.png", "book.cbz", "B"] {
            c.front.model?.gallery.clearNotice()
            c.reopenClosedTab()
            #expect(await waitUntil(timeout: .seconds(5)) { c.front.model?.gallery.notice?.kind == .closedTabUnavailable }, "\(name)")
            #expect(c.controllers.count == 1, "\(name)")
            let text = c.front.model?.gallery.notice?.text ?? ""
            #expect(text.contains(name) && text == String(format: c.front.model?.localized("missing.unreadable") ?? "", name))
        }
        c.reopenClosedTab()
        #expect(await waitUntil { tabs(f) == ["A", "nested"] })
    }

    @Test("A location that does not answer opens no tab, says so, and is tried again after the others (T114)")
    func noAnswer() async throws {
        let volume = SilentVolume()
        let f = try WindowFixture(locations: volume.access)
        defer { f.cleanUp() }
        defer { volume.answer() }
        let c = f.coordinator
        c.open([f.files.a])
        #expect(await f.shown())
        for folder in [f.files.nested, f.files.b] {
            let tab = try #require(c.openTab(place(folder)))
            #expect(await waitUntil { tab.model.madeFor == nil && tab.model.archiveOpening == nil })
            tab.window.close()
        }
        volume.silence(["B"])
        let before = volume.looks(at: "B")
        // Three requests at once: B, the one before it, and B again, whose check still runs.
        for _ in 0..<3 { c.reopenClosedTab() }
        #expect(await waitUntil { tabs(f) == ["A", "nested"] })
        let notice = c.sessions.compactMap(\.gallery.notice).first
        #expect(notice?.kind == .closedTabUnavailable && notice?.text == String(format: c.sessions[0].localized("missing.noAnswer"), "B"))
        #expect(volume.looks(at: "B") == before + 1 && c.closedTabs.records.count <= 1)
        volume.answer()
        #expect(await waitUntil { tabs(f).contains("B") || c.closedTabs.records.count == 1 })
        if !tabs(f).contains("B") { c.reopenClosedTab() }
        #expect(await waitUntil { tabs(f) == ["A", "nested", "B"] })
        #expect(c.closedTabs.isEmpty)
    }

    @Test("Closing a window records each of its tabs, and ⌘⇧T opens a new window when none is open")
    func closingAWindow() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 1 })
        #expect(await f.shown())
        c.openBackgroundTab(place(f.files.b))
        c.openBackgroundTab(place(f.files.nested))
        for controller in c.tabGroups[0] { controller.window.close() }
        #expect(c.controllers.isEmpty && c.closedTabs.records.count == 3)
        // A background tab that was never shown counts with the location that it was made for.
        #expect(Set(c.closedTabs.records.map(\.url.lastPathComponent)) == ["A", "B", "nested"])
        for _ in 0..<3 { await f.reopen() }
        #expect(c.tabGroups.count == 1 && Set(tabs(f)) == ["A", "B", "nested"])
    }

    @Test("A tab that is opening an archive counts with the location that it shows")
    func whileOpening() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 1 })
        #expect(await f.shown())
        let model = try #require(c.front.model)
        model.openArchive(url: f.files.archive)
        #expect(model.isOpeningArchive && model.place?.url.lastPathComponent == "A")
        c.newTab()
        #expect(await f.shown())
        #expect(c.front.model?.currentFolderURL?.lastPathComponent == "A")
    }

    @Test("Titles name the folder, and in single view the file, but never a path")
    func titles() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 1 })
        let controller = try #require(c.controllers.first)
        #expect(await waitUntil { controller.window.title == "A — img001.png" })
        controller.model.viewMode = .browser
        #expect(controller.window.title == "A")
        c.openTab(place(f.files.nested))
        #expect(c.controllers.allSatisfy { !$0.window.title.contains("/") })
    }

    @Test("Ten tabs keep their state through 100 rounds, detaching, and merging (SC-002)")
    func manyRounds() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 1 })
        for index in 1..<10 { c.openTab(place(index % 2 == 0 ? f.files.a : f.files.b, item: SessionFixture.names[index % 6], mode: .singleImage)) }
        let all = c.controllers
        for (index, controller) in all.enumerated() {
            select(controller, f)
            #expect(await f.shown())
            controller.model.zoomBy(factor: 1 + Double(index))
            controller.model.updateGallerySettings { $0.thumbnailCardSize = Double(120 + index * 10) }
        }
        func states() -> [String] {
            all.map { "\($0.model.place!.url.path) \($0.model.session.currentEntry!.id) \($0.model.session.transform) \($0.model.settings.thumbnailCardSize)" }
        }
        let before = states()
        for _ in 0..<100 { for controller in all { select(controller, f); #expect(c.front.model === controller.model) } }
        #expect(states() == before)
        #expect(c.tabGroups.map(\.count) == [10])
        all[3].window.moveTabToNewWindow(nil)
        #expect(c.tabGroups.map(\.count).sorted() == [1, 9])
        #expect(states() == before)
        all[0].window.addTabbedWindow(all[3].window, ordered: .above)
        #expect(c.tabGroups.map(\.count) == [10] && states() == before)
    }

    @Test("Windows that the system joins as tabs keep their own sessions (\"Prefer tabs\" set to \"Always\")")
    func joinedBySystem() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        c.open([f.files.a, f.files.b])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 2 })
        #expect(await f.shown())
        #expect(NSWindow.allowsAutomaticWindowTabbing)
        #expect(c.controllers.allSatisfy { $0.window.tabbingMode == .automatic && $0.window.tabbingIdentifier == ViewerWindowController.tabbingIdentifier })
        let (a, b) = (c.controllers[0], c.controllers[1])
        a.model.selectEntry(at: 2)
        a.window.addTabbedWindow(b.window, ordered: .above)
        c.updateVisibility()
        select(b, f)
        b.model.selectEntry(at: 4)
        select(a, f)
        #expect(a.model.session.currentEntry?.id == "img003.png" && b.model.session.currentEntry?.id == "img005.png")
        #expect(a.model.currentFolderURL?.lastPathComponent == "A" && b.model.currentFolderURL?.lastPathComponent == "B")
    }

    @Test("Without tabs a new tab is a window of its own")
    func withoutTabs() async throws {
        let f = try WindowFixture(allowsTabs: false)
        defer { f.cleanUp() }
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        f.coordinator.newTab()
        #expect(f.coordinator.tabGroups.map(\.count) == [1, 1])
    }
}
