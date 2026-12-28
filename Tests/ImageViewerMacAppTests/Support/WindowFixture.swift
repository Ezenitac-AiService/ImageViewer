import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// Real viewer windows for tests: off screen, never key by themselves, and without a saved frame.
@MainActor
final class WindowFixture {
    let files: SessionFixture
    let coordinator: WindowCoordinator
    let delegate = ImageViewerAppDelegate()

    init(organizer: FileOrganizing = SystemFileOrganizer(), trash: TrashFileOperator? = nil, allowsTabs: Bool = true,
         locations: LocationAccess = .direct, makeWindow: @escaping @MainActor () -> NSWindow = { OffscreenWindow() }) throws {
        let files = try SessionFixture.build(locations: locations)
        self.files = files
        coordinator = WindowCoordinator(
            context: files.context,
            makeModel: { files.session(organizer: organizer, trash: trash) },
            makeWindow: makeWindow,
            frameName: nil,
            allowsTabs: allowsTabs
        )
        delegate.coordinator = coordinator
    }

    /// The window that the app itself makes, off screen (`019` T188).
    static func appWindow() -> NSWindow {
        _ = PasswordAutoFill.isOff
        _ = OwnTabBarSetting.isOn
        let window = WindowCoordinator.standardWindow()
        window.setFrameOrigin(CGPoint(x: -6000, y: -6000))
        return window
    }

    /// What a click on the red button does, without `performClick`: its animation stops the main run loop of the test
    /// runner, which then exits with status 0 before the other tests.
    func pressCloseButton(of window: NSWindow) throws {
        let button = try #require(window.standardWindowButton(.closeButton))
        #expect(NSApplication.shared.sendAction(try #require(button.action), to: button.target, from: button))
    }

    /// Close Window (`⇧⌘W`): the item of macOS sends this action to the window, not `performClose:`.
    func chooseCloseWindow(of window: NSWindow) {
        #expect(NSApplication.shared.sendAction(Selector(("performCloseTabbedWindowGroup:")), to: window, from: nil))
    }

    /// Waits until the front tab of each window shows its location: it opens once that location has answered (T114).
    func shown() async -> Bool {
        await waitUntil { self.coordinator.sessions.allSatisfy { $0.isTabHidden || ($0.madeFor == nil && $0.archiveOpening == nil) } }
    }

    /// `⌘⇧T`, until the answer of the location is there.
    func reopen() async {
        coordinator.reopenClosedTab()
        await coordinator.reopening?.value
        #expect(await shown())
    }

    /// What AppKit posts when the user clicks a window.
    func makeKey(_ window: NSWindow) {
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
    }

    func cleanUp() {
        for controller in coordinator.controllers { controller.window.close() }
        files.cleanUp()
    }
}

final class OffscreenWindow: ViewerWindow {
    convenience init() {
        _ = PasswordAutoFill.isOff
        _ = OwnTabBarSetting.isOn
        self.init(contentRect: CGRect(x: -6000, y: -6000, width: 700, height: 480),
                  styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// The full run starts several test processes side by side, and all share the defaults of the runner. A tab bar that one of them shows
/// for a moment appeared in the windows of another one, so each process has a name of its own (`019` T192).
@MainActor
enum OwnTabBarSetting {
    static let isOn: Bool = {
        ViewerWindowController.tabbingIdentifier = "viewer-test-\(ProcessInfo.processInfo.processIdentifier)"
        return true
    }()
}
