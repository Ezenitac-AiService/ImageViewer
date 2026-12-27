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
         locations: LocationAccess = LocationAccess()) throws {
        let files = try SessionFixture.build(locations: locations)
        self.files = files
        coordinator = WindowCoordinator(
            context: files.context,
            makeModel: { files.session(organizer: organizer, trash: trash) },
            makeWindow: { OffscreenWindow() },
            frameName: nil,
            allowsTabs: allowsTabs
        )
        delegate.coordinator = coordinator
    }

    /// Waits until the front tab of each window shows its location: it opens once that location has answered (T114).
    func shown() async -> Bool {
        await waitUntil { self.coordinator.sessions.allSatisfy { $0.isTabHidden || $0.madeFor == nil } }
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

final class OffscreenWindow: NSWindow {
    convenience init() {
        _ = PasswordAutoFill.isOff
        self.init(contentRect: CGRect(x: -6000, y: -6000, width: 700, height: 480),
                  styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    /// Closes like a click on the close button, without AppKit's button animation: that animation
    /// stops the test runner's main run loop, and the runner then exits with status 0 before the
    /// other tests.
    override func performClose(_ sender: Any?) {
        let controller = delegate as? ViewerWindowController
        let wholeWindow =
            (controller?.isClosingWholeWindow ?? false)
            || ViewerWindowController.isWholeWindowClose(sender: sender, in: self)
        controller?.isClosingWholeWindow = wholeWindow
        defer { controller?.isClosingWholeWindow = false }
        if wholeWindow, let group = tabGroup, group.windows.count >= 2 {
            let members = Array(group.windows)
            if !members.contains(where: { ($0.delegate as? ViewerWindowController)?.model.batchRunner.isRunning == true }) {
                for member in members { member.close() }
                return
            }
        }
        if delegate?.windowShouldClose?(self) ?? true { close() }
    }
}
