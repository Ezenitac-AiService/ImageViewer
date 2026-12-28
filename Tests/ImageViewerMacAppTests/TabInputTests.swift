import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T041 (FR-006, contracts C2 and C5): what opens a tab, and what does not.
@Suite("019 Opening tabs from cards, sidebar, and menus (T041)", .serialized)
@MainActor
struct TabInputTests {
    private func names(_ f: WindowFixture) -> [String] {
        (f.coordinator.tabGroups.first ?? []).map { $0.model.place?.url.lastPathComponent ?? "-" }
    }

    private func browser(_ f: WindowFixture) async throws -> ViewerWindowController {
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        let controller = try #require(f.coordinator.controllers.first)
        _ = await controller.model.folderOpeningTask?.value
        controller.model.viewMode = .browser
        await controller.model.scanCoordinator.waitUntilIdle()
        return controller
    }

    @Test("Several cards open behind the current tab in their order, and the selection stays")
    func severalCards() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let host = try await browser(f)
        let model = host.model
        let items = model.items("nested", "book.cbz", "img003.png")
        #expect(items.count == 3)
        for item in items { model.browserSelection.toggle(item.id) }
        let selection = model.browserSelection
        #expect(model.canOpenInNewTab(items))
        model.openInNewTab(items)
        #expect(names(f) == ["A"] + items.map { $0.entry == nil ? $0.name : "A" })
        #expect(f.coordinator.front.model === model && model.browserSelection == selection && model.viewMode == .browser)
        let tabs = f.coordinator.tabGroups[0]
        #expect(items.map(\.name) == ["book.cbz", "nested", "img003.png"])
        for tab in tabs.dropFirst() {
            tab.window.tabGroup?.selectedWindow = tab.window
            f.makeKey(tab.window)
            #expect(await f.shown())
        }
        #expect(await waitUntil { tabs[1].model.isArchiveSession })
        #expect(tabs[2].model.currentFolderURL?.lastPathComponent == "nested")
        #expect(tabs[3].model.session.currentEntry?.id == "img003.png" && tabs[3].model.viewMode == .singleImage)
        #expect(tabs[3].model.authorizedParentRootURL?.lastPathComponent == "A")
    }

    @Test("Ten items may open at once, more may not, and nothing opens while a prompt covers the tab")
    func limits() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        for index in 0..<11 { try GalleryFixtureBuilder.makeFolder("dir\(index)", in: f.files.a) }
        let model = try await browser(f).model
        let folders = model.browserItems.filter { $0.name.hasPrefix("dir") }
        #expect(folders.count == 11 && !model.canOpenInNewTab(folders) && !model.canOpenInNewTab([]))
        model.openInNewTab(folders)
        #expect(f.coordinator.controllers.count == 1)
        await model.requestBatchTrash(model.items("img001.png", "img002.png"))
        #expect(!model.canOpenInNewTab(Array(folders.prefix(1))))
        model.openInNewTab(Array(folders.prefix(1)))
        #expect(f.coordinator.controllers.count == 1)
        model.cancelBatchTrash()
        model.openInNewTab(Array(folders.prefix(10)))
        #expect(names(f) == ["A"] + folders.prefix(10).map(\.name))
    }

    @Test("Sidebar folders and favorites open in new tabs; a favorite keeps its own access")
    func sidebar() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let model = try await browser(f).model
        model.openTreeNodeInNewTab(f.files.nested, isArchive: false)
        model.openTreeNodeInNewTab(f.files.archive, isArchive: true)
        model.openTreeNodeInNewTab(f.files.b, isArchive: false)  // outside the allowed folder
        #expect(names(f) == ["A", "book.cbz", "nested"])
        model.openFavoriteInNewTab(id: UUID())
        #expect(await waitUntil { model.gallery.notice?.kind == .needsFolderAccess })
        #expect(names(f).count == 3 && model.gallery.notice?.kind == .needsFolderAccess)
        #expect(f.coordinator.front.model === model && model.currentFolderURL?.lastPathComponent == "A")
    }

    @Test("⌘-click and Shift-click keep their 018 meaning")
    func selectionClicks() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let model = try await browser(f).model
        let items = model.browserItems
        await model.browserClick(items[2], command: true, shift: false)
        await model.browserClick(items[4], command: false, shift: true)
        #expect(model.browserSelection.count == 3 && f.coordinator.controllers.count == 1)
    }

    private func mouse(_ type: CGEventType, button: Int64, at point: NSPoint, in window: NSWindow) throws -> NSEvent {
        let screen = window.convertPoint(toScreen: point)
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let event = try #require(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: screen.x, y: top - screen.y), mouseButton: .center))
        event.setIntegerValueField(.mouseEventButtonNumber, value: button)
        event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
        event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(window.windowNumber))
        return try #require(NSEvent(cgEvent: event))
    }

    private func areas(_ view: NSView?) -> [WheelClickArea.AreaView] {
        guard let view else { return [] }
        return ((view as? WheelClickArea.AreaView).map { [$0] } ?? []) + view.subviews.flatMap(areas)
    }

    @Test("A wheel click opens only the card under it, without selecting; empty space, single view, and a drag open nothing")
    func wheelClick() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let host = try await browser(f)
        let window = host.window
        #expect(await waitUntil { window.contentView?.layoutSubtreeIfNeeded(); return areas(window.contentView).count >= 4 })
        let cards = areas(window.contentView).sorted { a, b in
            let (p, q) = (a.convert(a.bounds, to: nil), b.convert(b.bounds, to: nil))
            return abs(p.maxY - q.maxY) > 5 ? p.maxY > q.maxY : p.minX < q.minX
        }
        func center(_ view: NSView) -> NSPoint { let r = view.convert(view.bounds, to: nil); return NSPoint(x: r.midX, y: r.midY) }
        /// Resolved through the same lookup as a real event; the event itself has no window in a test process.
        func click(_ down: NSPoint, _ up: NSPoint) {
            let first = WheelClickArea.area(at: down, in: window.contentView)
            if let first, first === WheelClickArea.area(at: up, in: window.contentView) { first.action() }
        }
        let first = host.model.browserItems[0]
        #expect(cards[0].hitTest(.zero) == nil, "other clicks go to the card")
        click(center(cards[0]), center(cards[0]))
        #expect(names(f) == ["A", first.name] && host.model.browserSelection.isEmpty && f.coordinator.front.model === host.model)
        // A card that is partly scrolled out does not reach beyond the list.
        let low = try #require(cards.first { $0.convert($0.bounds, to: nil).minY < 0 })
        #expect(WheelClickArea.area(at: NSPoint(x: center(low).x, y: -20), in: window.contentView) == nil)
        click(center(cards[0]), center(cards[1]))
        click(NSPoint(x: 2, y: 2), NSPoint(x: 2, y: 2))
        #expect(f.coordinator.controllers.count == 2)
        host.model.viewMode = .singleImage
        #expect(await waitUntil { window.contentView?.layoutSubtreeIfNeeded(); return areas(window.contentView).isEmpty })
        let event = try mouse(.otherMouseDown, button: 2, at: NSPoint(x: 200, y: 200), in: window)
        #expect(event.buttonNumber == 2 && !f.delegate.handleWheelClick(event))
    }

    @Test("The window of a hidden tab lets go of its canvas, whose screen buffers take 15 MB, and gets it back")
    func canvasOfHiddenTab() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        func canvases(_ view: NSView?) -> Int {
            guard let view else { return 0 }
            return (view is CanvasHostNSView ? 1 : 0) + view.subviews.reduce(0) { $0 + canvases($1) }
        }
        func count(_ controller: ViewerWindowController) -> Int {
            controller.window.contentView?.layoutSubtreeIfNeeded()
            return canvases(controller.window.contentView)
        }
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 1 })
        let first = try #require(c.controllers.first)
        #expect(await waitUntil { count(first) == 1 })
        c.newTab()
        let second = try #require(c.frontController)
        #expect(await waitUntil { count(first) == 0 && count(second) == 1 })
        first.window.tabGroup?.selectedWindow = first.window
        f.makeKey(first.window)
        #expect(await waitUntil { count(first) == 1 && count(second) == 0 })
    }

    @Test("Tab commands wait while a prompt is open in the front tab, and work without any window")
    func commands() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        #expect(c.front.allowsTabCommands && !c.front.hasClosedTabs)
        let host = try await browser(f)
        host.model.openInNewTab(host.model.items("nested"))
        c.tabGroups[0][1].window.close()
        #expect(c.front.hasClosedTabs)
        host.model.requestRename(host.model.items("img001.png").first?.entry)
        #expect(!c.front.allowsTabCommands)
        c.newTab()
        c.reopenClosedTab()
        #expect(c.controllers.count == 1 && c.front.hasClosedTabs)
        host.model.cancelRename()
        await f.reopen()
        #expect(names(f) == ["A", "nested"] && !c.front.hasClosedTabs)
        for controller in c.tabGroups[0] { controller.window.close() }
        #expect(!c.front.hasWindow && c.front.allowsTabCommands && c.front.hasClosedTabs)
        c.newTab()
        #expect(c.controllers.count == 1 && c.front.model?.place == nil)
        #expect(f.delegate.responds(to: #selector(NSResponder.newWindowForTab(_:))), "AppKit shows the + button")
    }
}
