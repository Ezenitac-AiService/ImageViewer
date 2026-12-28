import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T054 (FR-022, contract C10, research R14).
@Suite("019 Always on Top (T054)", .serialized)
@MainActor
struct AlwaysOnTopTests {
    private func levels(_ group: [ViewerWindowController]) -> Set<Int> { Set(group.map(\.window.level.rawValue)) }
    private let onTop: Set<Int> = [NSWindow.Level.floating.rawValue]
    private let normal: Set<Int> = [NSWindow.Level.normal.rawValue]

    private func twoWindows(_ f: WindowFixture) async -> (first: ViewerWindowController, second: ViewerWindowController) {
        f.coordinator.open([f.files.a, f.files.b])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 2 })
        #expect(await f.shown())
        for controller in f.coordinator.controllers { f.coordinator.openBackgroundTab(controller.model.place!, behind: controller) }
        return (f.coordinator.controllers[0], f.coordinator.controllers[1])
    }

    private func group(of controller: ViewerWindowController, _ c: WindowCoordinator) -> [ViewerWindowController] {
        c.tabGroups.first { $0.contains { $0 === controller } } ?? []
    }

    @Test("It applies to every tab of the front window only, with a check mark, and turns off again")
    func perWindow() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        c.toggleAlwaysOnTop()
        #expect(!c.front.isAlwaysOnTop)
        let (first, second) = await twoWindows(f)
        #expect(c.controllers.allSatisfy { $0.window.level == .normal && $0.window.collectionBehavior.contains(.fullScreenPrimary) })
        f.makeKey(first.window)
        c.toggleAlwaysOnTop()
        #expect(c.front.isAlwaysOnTop && levels(group(of: first, c)) == onTop && levels(group(of: second, c)) == normal)
        f.makeKey(second.window)
        #expect(!c.front.isAlwaysOnTop)
        f.makeKey(first.window)
        #expect(c.front.isAlwaysOnTop)
        c.toggleAlwaysOnTop()
        #expect(!c.front.isAlwaysOnTop && levels(c.controllers) == normal)
    }

    @Test("New and reopened tabs take the state of their window, and new windows start with it off")
    func newTabs() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 1 })
        #expect(await f.shown())
        c.toggleAlwaysOnTop()
        c.newTab()
        c.front.model?.window?.close()
        await f.reopen()
        c.openBackgroundTab(try #require(c.front.model?.place))
        #expect(c.tabGroups.count == 1 && c.tabGroups[0].count == 3 && levels(c.controllers) == onTop && c.front.isAlwaysOnTop)
        c.open([f.files.b])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 4 })
        #expect(c.front.model?.window?.level == .normal && !c.front.isAlwaysOnTop)
    }

    @Test("A tab dragged out keeps the state, and a tab that joins a window takes its state", arguments: [true, false])
    func dragging(startsOnTop: Bool) async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        let (first, second) = await twoWindows(f)
        f.makeKey(startsOnTop ? first.window : second.window)
        c.toggleAlwaysOnTop()
        let moved = try #require(group(of: first, c).last)
        moved.window.moveTabToNewWindow(nil)
        c.updateVisibility()
        #expect(c.tabGroups.count == 3 && (moved.window.level == .floating) == startsOnTop)
        second.window.addTabbedWindow(moved.window, ordered: .above)
        c.updateVisibility()
        #expect(group(of: second, c).count == 3 && levels(group(of: second, c)) == (startsOnTop ? normal : onTop))
        #expect(levels(group(of: first, c)) == (startsOnTop ? onTop : normal))
    }

    @Test("The window that is joined decides, also when both had one tab and the new tab comes first", arguments: [true, false], [true, false])
    func joinedFromTheLeft(joinerIsOnTop: Bool, targetHasTabs: Bool) async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        c.open([f.files.a, f.files.b])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 2 })
        #expect(await f.shown())
        let (target, joiner) = (c.controllers[0], c.controllers[1])
        if targetHasTabs { c.openBackgroundTab(try #require(target.model.place), behind: target) }
        f.makeKey(joinerIsOnTop ? joiner.window : target.window)
        c.toggleAlwaysOnTop()
        c.updateVisibility()
        print("GROUPS", target.window.tabGroup.map { ObjectIdentifier($0).debugDescription } ?? "nil", joiner.window.tabGroup.map { ObjectIdentifier($0).debugDescription } ?? "nil")
        target.window.addTabbedWindow(joiner.window, ordered: .below)
        print("AFTER", target.window.tabGroup.map { ObjectIdentifier($0).debugDescription } ?? "nil")
        f.makeKey(joiner.window)
        #expect(c.tabGroups.count == 1 && c.tabGroups[0].first === joiner)
        #expect(levels(c.controllers) == (joinerIsOnTop ? normal : onTop))
    }

    @Test("It is still there after fullscreen")
    func fullscreen() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        let (first, _) = await twoWindows(f)
        f.makeKey(first.window)
        c.toggleAlwaysOnTop()
        for tab in group(of: first, c) { tab.window.level = .normal }  // what AppKit may leave behind
        NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: first.window)
        #expect(levels(group(of: first, c)) == onTop)
    }
}
