import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T019 (contracts C2 and C3, FR-002, FR-003).
@Suite("019 Window routing and opening (T019)", .serialized)
@MainActor
struct WindowRoutingTests {
    // MARK: C3 — opening

    @Test("Each folder, archive, or image opens its own window and leaves the others alone")
    func opensWindows() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 1 })
        c.open([f.files.b])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 2 })
        #expect(await f.shown())
        #expect(c.controllers[0].model.currentFolderURL == f.files.a)
        #expect(c.controllers[1].model.currentFolderURL == f.files.b)
        #expect(c.front.model === c.controllers[1].model)
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 3 })
        c.open([f.files.archive, f.files.nested])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 5 })
        #expect(c.controllers.allSatisfy(\.window.isVisible) && c.tabGroups.count == 5)
        for controller in c.controllers {
            #expect(!controller.window.title.contains("/"))
        }
        #expect(await waitUntil { c.controllers[1].window.title == "B — img001.png" })
        c.controllers[1].model.selectEntry(at: 1)
        #expect(await waitUntil { c.controllers[1].window.title == "B — img002.png" })
    }

    @Test("At most 10 items open at once, and a notice gives the rest")
    func openLimit() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let folders = try (1...13).map { try GalleryFixtureBuilder.makeFolder("many\($0)", in: f.files.root) }
        f.coordinator.open(folders)
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 10 })
        let notices = f.coordinator.controllers.compactMap(\.model.gallery.notice)
        #expect(notices.count == 1)
        #expect(notices.first?.kind == .openLimit)
        #expect(notices.first?.text.contains("3") == true)
        #expect(f.coordinator.front.model?.gallery.notice?.kind == .openLimit)
    }

    @Test("With \"New Tab\" each item from Finder opens a tab in front, at most 10, and a window when there is none (T052)")
    func opensTabs() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        f.files.context.settings.update { $0.finderOpenTarget = .newTab }
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 1 })
        c.open([f.files.b, f.files.nested])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 3 })
        #expect(await f.shown())
        #expect(await waitUntil { c.tabGroups.map { $0.map(\.model.currentFolderURL?.lastPathComponent) } == [["A", "B", "nested"]] })
        #expect(c.front.model?.currentFolderURL == f.files.nested && c.front.model?.isTabHidden == false)
        #expect(c.controllers[0].model.isTabHidden)
        c.open(try (1...13).map { try GalleryFixtureBuilder.makeFolder("many\($0)", in: f.files.root) })
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 13 })
        #expect(c.tabGroups.count == 1 && c.controllers.count == 13)
        #expect(c.front.model?.gallery.notice?.kind == .openLimit)
        c.openInFrontWindow(f.files.a)
        #expect(await waitUntil { c.front.model?.currentFolderURL == f.files.a })
        #expect(c.controllers.count == 13)
        f.files.context.settings.update { $0.finderOpenTarget = .newWindow }
        c.open([f.files.b])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.tabGroups.count == 2 })
    }

    @Test("New windows never cover each other exactly, and stay on the screen", arguments: [CGSize(width: 1000, height: 732), CGSize(width: 1400, height: 840)])
    func cascade(size: CGSize) {
        let screen = CGRect(x: 0, y: 40, width: 1408, height: 850)
        var frames = [CGRect(origin: CGPoint(x: 204, y: 100), size: size)]
        for _ in 1..<16 { frames.append(WindowCoordinator.cascadedFrame(after: frames, on: screen)) }
        #expect(Set(frames.map { "\($0.minX),\($0.maxY)" }).count == 16)
        #expect(frames.allSatisfy { $0.size == size })
        // The title bar of every new window can be reached.
        for frame in frames.dropFirst() {
            #expect(frame.maxY <= screen.maxY && frame.maxY >= screen.minY + 100)
            #expect(frame.minX >= screen.minX && frame.minX <= screen.maxX - 200)
        }
    }

    @Test("Several images of one folder open one window, in single-file mode without their neighbors")
    func images() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let a = SessionFixture.names.map { f.files.a.appendingPathComponent($0) }
        f.coordinator.open([a[2], a[3], a[4], f.files.b.appendingPathComponent("img001.png")])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 2 })
        let model = f.coordinator.controllers[0].model
        #expect(await waitUntil { model.session.accessMode == .singleFile(url: a[2]) })
        #expect(model.entryNames == ["img003.png"])
        #expect(f.coordinator.controllers.allSatisfy { $0.model.gallery.notice == nil })
    }

    @Test("The app starts with the requested windows only, or with one empty window")
    func launch() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.coordinator.openEmptyWindowIfNeeded()
        #expect(f.coordinator.controllers.count == 1)
        #expect(f.coordinator.controllers[0].model.session.entries.isEmpty)
        f.coordinator.openEmptyWindowIfNeeded()
        #expect(f.coordinator.controllers.count == 1)
        let g = try WindowFixture()
        defer { g.cleanUp() }
        g.delegate.application(NSApplication.shared, open: [g.files.a, g.files.b])
        g.coordinator.openEmptyWindowIfNeeded()
        #expect(await waitUntil { !g.coordinator.hasPendingExternalOpens && g.coordinator.controllers.count == 2 })
    }

    @Test("Open… replaces the front window's content, or opens a window when there is none")
    func openPanel() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.coordinator.openInFrontWindow(f.files.a)
        #expect(await waitUntil { f.coordinator.controllers.count == 1 && f.coordinator.front.model?.currentFolderURL == f.files.a })
        f.coordinator.openInFrontWindow(f.files.b)
        #expect(f.coordinator.controllers.count == 1)
        #expect(await waitUntil { f.coordinator.front.model?.currentFolderURL == f.files.b })
        #expect(await f.shown())
        #expect(f.coordinator.front.model?.currentFolderURL == f.files.b)
    }

    // MARK: C2 — routing

    @Test("The front session follows the key viewer window, not Settings or a panel")
    func frontSession() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let c = f.coordinator
        #expect(c.front.model == nil)
        #expect(!c.front.hasWindow)
        c.open([f.files.a, f.files.b])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.controllers.count == 2 })
        let (one, two) = (c.controllers[0], c.controllers[1])
        f.makeKey(one.window)
        #expect(c.front.model === one.model)
        let settings = OffscreenWindow()
        settings.isReleasedWhenClosed = false
        f.makeKey(settings)
        #expect(c.front.model === one.model)
        var changes = 0
        let watch = c.front.objectWillChange.sink { changes += 1 }
        one.model.toggleInfoHUD()
        #expect(changes > 0)
        changes = 0
        two.model.toggleInfoHUD()
        #expect(changes == 0)
        withExtendedLifetime(watch) {}
        one.window.close()
        #expect(c.front.model === two.model)
        two.window.close()
        #expect(c.front.model == nil)
        #expect(c.controllers.isEmpty)
    }

    @Test("Keys and mouse buttons reach the window of the event only")
    func events() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.coordinator.open([f.files.a, f.files.b])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 2 })
        #expect(await f.shown())
        let (one, two) = (f.coordinator.controllers[0], f.coordinator.controllers[1])
        for controller in [one, two] { controller.model.viewMode = .browser }
        func key(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = [], in window: NSWindow) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                          windowNumber: window.windowNumber, context: nil, characters: text,
                                          charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
        }
        #expect(f.delegate.handleKeyDown(try key(0, "a", .command, in: one.window)) == nil)
        #expect(!one.model.browserSelection.isEmpty)
        #expect(two.model.browserSelection.isEmpty)
        // Settings and panels keep their keys.
        let settings = OffscreenWindow()
        settings.isReleasedWhenClosed = false
        settings.orderFront(nil)
        defer { settings.close() }
        for event in [try key(0, "a", .command, in: settings), try key(51, "\u{7f}", in: settings), try key(125, "", in: settings)] {
            #expect(f.delegate.handleKeyDown(event) === event)
        }
        #expect(!one.model.isTrashConfirmationPresented && !two.model.isTrashConfirmationPresented)
        // A popover belongs to its window.
        let popover = OffscreenWindow()
        popover.isReleasedWhenClosed = false
        two.window.addChildWindow(popover, ordered: .above)
        #expect(f.coordinator.model(for: popover) === two.model)
        #expect(f.coordinator.model(for: settings) == nil)
        two.window.removeChildWindow(popover)
        popover.close()
    }

    @Test("Fullscreen belongs to one window")
    func fullscreen() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.coordinator.open([f.files.a, f.files.b])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 2 })
        #expect(await f.shown())
        let (one, two) = (f.coordinator.controllers[0], f.coordinator.controllers[1])
        NotificationCenter.default.post(name: NSWindow.didEnterFullScreenNotification, object: one.window)
        #expect(one.model.isFullscreen && !two.model.isFullscreen)
        NotificationCenter.default.post(name: NSWindow.didEnterFullScreenNotification, object: two.window)
        NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: one.window)
        #expect(!one.model.isFullscreen && two.model.isFullscreen)
        #expect(one.model.window === one.window && two.model.window === two.window)
    }

    @Test("A window's content has the minimum size and does not resize the window")
    func contentSize() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        let window = f.coordinator.controllers[0].window
        #expect(window.contentMinSize == CGSize(width: 640, height: 420))
        window.setContentSize(CGSize(width: 1100, height: 760))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(window.contentView?.frame.size == CGSize(width: 1100, height: 760))
    }
}
