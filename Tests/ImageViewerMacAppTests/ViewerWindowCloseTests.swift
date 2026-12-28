import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T020: closing a window during its own file operation. Replaces the `LastWindowGuard` tests
/// of `018` T099 and T112 with the same guarantees.
@Suite("019 Closing a viewer window (T020)", .serialized)
@MainActor
struct ViewerWindowCloseTests {
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    enum CloseAction: CaseIterable, Sendable { case closeButton, closeWindowItem, closeItem, noSender }

    @Test("The app's own window: the close button and Close Window close all its tabs, Close closes one (T188)",
          arguments: CloseAction.allCases, [1, 3])
    func appWindowCloses(action: CloseAction, tabs: Int) async throws {
        let f = try WindowFixture(makeWindow: WindowFixture.appWindow)
        defer { f.cleanUp() }
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        #expect(await f.shown())
        let host = try #require(f.coordinator.controllers.first)
        for _ in 1..<tabs { f.coordinator.openBackgroundTab(try #require(host.model.place), behind: host) }
        #expect(f.coordinator.controllers.count == tabs && f.coordinator.tabGroups.count == 1)
        #expect(host.window is ViewerWindow)
        let item = NSMenuItem(title: "", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        switch action {
        case .closeButton: try f.pressCloseButton(of: host.window)
        case .closeWindowItem: f.chooseCloseWindow(of: host.window)
        case .closeItem: host.window.performClose(item)
        case .noSender: host.window.performClose(nil)
        }
        let closesAll = action == .closeButton || action == .closeWindowItem
        #expect(f.coordinator.controllers.count == (closesAll ? 0 : tabs - 1))
        #expect(!f.coordinator.controllers.contains { $0 === host })
    }

    @Test("After the whole window has closed, its tabs return in their order, the front one first (T188)", arguments: [false, true], [3, 12])
    func wholeWindowReturnsInOrder(byButton: Bool, tabs: Int) async throws {
        let f = try WindowFixture(makeWindow: WindowFixture.appWindow)
        defer { f.cleanUp() }
        let folders = try (0..<tabs).map { try GalleryFixtureBuilder.makeFolder("k\($0)", in: f.files.root) }
        for folder in folders { try GalleryFixtureBuilder.writeImage("x.png", in: folder) }
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        f.coordinator.open([folders[0]])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 2 })
        #expect(await f.shown())
        let host = try #require(f.coordinator.controllers.last)
        for folder in folders.dropFirst().reversed() {
            f.coordinator.openBackgroundTab(.init(url: folder, kind: .folder, currentItemID: nil, viewMode: .singleImage, grant: nil), behind: host)
        }
        let hidden = f.coordinator.controllers.filter { $0 !== host && $0.model.isTabHidden }
        #expect(hidden.count == tabs - 1)
        if byButton { try f.pressCloseButton(of: host.window) } else { f.chooseCloseWindow(of: host.window) }
        #expect(f.coordinator.controllers.count == 1)
        #expect(hidden.allSatisfy { $0.model.isTabHidden }, "no hidden tab is shown on the way")
        #expect(f.coordinator.closedTabs.records.map(\.url.lastPathComponent) == (0..<min(tabs, 10)).map { "k\($0)" })
    }

    @Test("The close button of a window with a running operation in one tab closes the others and waits for that one (T188)")
    func closeButtonWaitsForOperation() async throws {
        let organizer = BlockingOrganizer()
        let f = try WindowFixture(organizer: organizer, makeWindow: WindowFixture.appWindow)
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.files.root)
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        #expect(await f.shown())
        let host = try #require(f.coordinator.controllers.first)
        for _ in 0..<2 { f.coordinator.openBackgroundTab(try #require(host.model.place), behind: host) }
        let items = host.model.browserItems.filter { $0.entry != nil }
        let batch = Task { await host.model.copyItems(items, to: dest) }
        #expect(await waitUntil { organizer.hasStarted })
        try f.pressCloseButton(of: host.window)
        #expect(f.coordinator.controllers.count == 1 && f.coordinator.controllers.first === host)
        organizer.release.signal()
        #expect(await waitUntil { f.coordinator.controllers.isEmpty })
        await batch.value
    }

    @Test("A press of the close button counts also when Close waits for an operation already (T188)")
    func closeButtonAfterClose() async throws {
        let organizer = BlockingOrganizer()
        let f = try WindowFixture(organizer: organizer, makeWindow: WindowFixture.appWindow)
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.files.root)
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        #expect(await f.shown())
        let host = try #require(f.coordinator.controllers.first)
        // Stands for a waiting tab, which would come when only this tab closes.
        var tabCloses = 0
        host.onBeforePerformClose = { _ in tabCloses += 1 }
        let items = host.model.browserItems.filter { $0.entry != nil }
        let batch = Task { await host.model.copyItems(items, to: dest) }
        #expect(await waitUntil { organizer.hasStarted })
        host.window.performClose(nil)
        try f.pressCloseButton(of: host.window)
        #expect(f.coordinator.controllers.count == 1)
        organizer.release.signal()
        #expect(await waitUntil { f.coordinator.controllers.isEmpty })
        await batch.value
        #expect(tabCloses == 0)
    }

    @Test("Close All waits for the tab with a running operation and closes the others (T188)")
    func closeAllWaitsForOperation() async throws {
        let organizer = BlockingOrganizer()
        let f = try WindowFixture(organizer: organizer, makeWindow: WindowFixture.appWindow)
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.files.root)
        f.coordinator.open([f.files.b])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 2 })
        #expect(await f.shown())
        let host = try #require(f.coordinator.controllers.last)
        f.coordinator.openBackgroundTab(try #require(host.model.place), behind: host)
        let items = host.model.browserItems.filter { $0.entry != nil }
        let batch = Task { await host.model.copyItems(items, to: dest) }
        #expect(await waitUntil { organizer.hasStarted })
        #expect(host.window.tryToPerform(#selector(ViewerWindow.closeAll(_:)), with: nil))
        #expect(await waitUntil { f.coordinator.controllers.count == 1 })
        #expect(f.coordinator.controllers.first === host && host.model.batchRunner.isRunning)
        organizer.release.signal()
        #expect(await waitUntil { f.coordinator.controllers.isEmpty })
        await batch.value
    }

    @Test("A sheet in any tab keeps the whole window open (T188)")
    func sheetKeepsWholeWindow() async throws {
        final class SheetWindow: ViewerWindow {
            var openSheet: NSWindow?
            override var attachedSheet: NSWindow? { openSheet }
        }
        let f = try WindowFixture(makeWindow: {
            SheetWindow(contentRect: CGRect(x: -6000, y: -6000, width: 800, height: 600), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        })
        defer { f.cleanUp() }
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        #expect(await f.shown())
        let host = try #require(f.coordinator.controllers.first)
        f.coordinator.openBackgroundTab(try #require(host.model.place), behind: host)
        let hidden = try #require(f.coordinator.controllers.last?.window as? SheetWindow)
        hidden.openSheet = NSWindow()
        try f.pressCloseButton(of: host.window)
        #expect(f.coordinator.controllers.count == 2)
        hidden.openSheet = nil
        try f.pressCloseButton(of: host.window)
        #expect(f.coordinator.controllers.isEmpty)
    }

    @Test("Only a click with Option on the close button asks for all windows, not the keys of VoiceOver (T188)")
    func optionClickAsksForAllWindows() throws {
        func click(_ flags: NSEvent.ModifierFlags) -> NSEvent? {
            NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
        }
        let space = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option], timestamp: 0, windowNumber: 0,
                                     context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)
        #expect(ViewerWindowController.asksForAllWindows(try #require(click(.option))))
        #expect(!ViewerWindowController.asksForAllWindows(try #require(click([]))))
        #expect(!ViewerWindowController.asksForAllWindows(try #require(space)))
        #expect(!ViewerWindowController.asksForAllWindows(nil))
    }

    @Test("The last viewer window stays open while its operation runs, then closes")
    func lastWindowWaits() async throws {
        let organizer = BlockingOrganizer()
        let f = try WindowFixture(organizer: organizer)
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.files.root)
        f.coordinator.open([f.files.a, f.files.b])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 2 })
        #expect(await f.shown())
        let (first, second) = (f.coordinator.controllers[0], f.coordinator.controllers[1])
        let model = first.model
        let items = model.browserItems.filter { $0.entry != nil }
        let batch = Task { await model.copyItems(items, to: dest) }
        #expect(await waitUntil { organizer.hasStarted })
        second.window.performClose(nil)
        #expect(!second.window.isVisible)
        #expect(model.batchRunner.isRunning)
        first.window.performClose(nil)
        #expect(first.window.isVisible)
        first.window.performClose(nil)  // asking again changes nothing
        #expect(first.window.isVisible)
        #expect(f.coordinator.controllers.count == 1)
        organizer.release.signal()
        #expect(await waitUntil { !first.window.isVisible })
        await batch.value
        #expect(f.coordinator.controllers.isEmpty)
        #expect(first.window.delegate === first)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
        #expect(f.files.context.fileLock.owner == nil)
        for name in SessionFixture.names { #expect(exists(f.files.a.appendingPathComponent(name))) }
    }

    @Test("A window opened during an operation closes at once; the owner ends its operation first")
    func windowOpenedMidBatch() async throws {
        let organizer = BlockingOrganizer()
        let f = try WindowFixture(organizer: organizer)
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.files.root)
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        #expect(await f.shown())
        let owner = f.coordinator.controllers[0]
        let items = owner.model.browserItems.filter { $0.entry != nil }
        let batch = Task { await owner.model.copyItems(items, to: dest) }
        #expect(await waitUntil { organizer.hasStarted })
        f.coordinator.open([f.files.b, f.files.nested])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 3 })
        #expect(await f.shown())
        let (late, other) = (f.coordinator.controllers[1], f.coordinator.controllers[2])
        #expect(!late.model.canPerform(.trash))
        late.window.performClose(nil)
        #expect(!late.window.isVisible)
        #expect(owner.model.batchRunner.isRunning)
        owner.window.performClose(nil)
        #expect(owner.window.isVisible)
        for _ in items { organizer.release.signal() }
        #expect(await waitUntil { !owner.window.isVisible })
        await batch.value
        #expect(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
        #expect(other.window.isVisible)
        #expect(f.files.context.fileLock.owner == nil)
        #expect(f.coordinator.front.model === other.model)
    }

    @Test("When the rollback fails, the window stays open and shows the message")
    func staysOpenAfterFailedRollback() async throws {
        let organizer = BlockingOrganizer()
        let trash = FolderTrashOperator(trash: FileManager.default.temporaryDirectory)
        trash.failOn("img001.png")
        let f = try WindowFixture(organizer: organizer, trash: trash)
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.files.root)
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        #expect(await f.shown())
        let owner = f.coordinator.controllers[0]
        let items = owner.model.browserItems.filter { $0.entry != nil }
        let batch = Task { await owner.model.copyItems(items, to: dest) }
        #expect(await waitUntil { organizer.hasStarted })
        owner.window.performClose(nil)
        organizer.release.signal()
        await batch.value
        #expect(await waitUntil { owner.model.fileActionMessage?.contains("img001.png") == true })
        #expect(owner.window.isVisible)
        owner.window.performClose(nil)
        #expect(!owner.window.isVisible)
    }

    @Test("Quitting ends the operation of the window that runs it")
    func quit() async throws {
        let organizer = BlockingOrganizer()
        let f = try WindowFixture(organizer: organizer)
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.files.root)
        f.coordinator.open([f.files.a, f.files.b])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 2 })
        #expect(await f.shown())
        let owner = f.coordinator.controllers[0].model
        var replies: [Bool] = []
        f.delegate.replyToTerminate = { replies.append($0) }
        #expect(f.delegate.applicationShouldTerminate(NSApplication.shared) == .terminateNow)
        let items = owner.browserItems.filter { $0.entry != nil }
        let batch = Task { await owner.copyItems(items, to: dest) }
        #expect(await waitUntil { organizer.hasStarted })
        #expect(f.delegate.applicationShouldTerminate(NSApplication.shared) == .terminateLater)
        organizer.release.signal()
        #expect(await waitUntil { replies == [true] })
        await batch.value
        #expect(try FileManager.default.contentsOfDirectory(atPath: dest.path).isEmpty)
    }

    @Test("A closed window lets go of its model, and saves the locks it was about to save")
    func closedWindowEnds() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.coordinator.open([f.files.a, f.files.b])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 2 })
        weak var model: MacViewerModel?
        do {
            let controller = f.coordinator.controllers[0]
            model = controller.model
            controller.model.toggleZoomLock()
            controller.model.zoomBy(factor: 2)
            let scale = controller.model.settings.lockedZoomScale
            controller.model.toggleSlideshow()
            controller.window.performClose(nil)
            #expect(!controller.model.session.isSlideshowActive)
            #expect(f.files.store.load().settings.lockedZoomScale == scale)
        }
        #expect(f.files.context.settings.allSessions.count == 1)
        #expect(await waitUntil { model == nil })
    }
}
