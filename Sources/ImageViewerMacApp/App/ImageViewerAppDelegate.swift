import AppKit
import Combine
import Foundation
import ImageViewerCore

/// Application delegate: opens what Finder and the Dock send, and routes keys and mouse buttons to
/// the window they belong to (`019` contract C2).
@MainActor
public final class ImageViewerAppDelegate: NSObject, NSApplicationDelegate {
    lazy var coordinator = WindowCoordinator(context: ViewerAppContext())
    /// The open sessions, to end their work before quitting (tests set their own).
    lazy var sessions: () -> [MacViewerModel] = { [unowned self] in coordinator.sessions }
    /// AppKit's answer channel for a delayed quit (tests record the reply instead).
    var replyToTerminate: @MainActor (Bool) -> Void = { NSApp.reply(toApplicationShouldTerminate: $0) }
    private var mouseMonitor: Any?
    private var keyMonitor: Any?
    private var moveMonitor: Any?
    private weak var pressedCard: WheelClickArea.AreaView?
    private let cursorHider = CursorAutoHider()
    private var standardMenus: StandardMenuTranslator?

    private func refreshCursorHider() {
        guard let model = coordinator.front.model else { return cursorHider.stop() }
        let suspended = model.shortcutContext.hasBlockingFocus
        cursorHider.update(isFullscreen: model.isFullscreen, isEnabled: model.settings.autoHideCursorInFullscreen, isSuspended: suspended)
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        coordinator.onFullscreenChange = { [weak self] in self?.refreshCursorHider() }
        standardMenus = StandardMenuTranslator(locale: coordinator.context.settings.$settings.map(\.locale).eraseToAnyPublisher())
        coordinator.finishLaunching()
        NSApp.activate(ignoringOtherApps: true)

        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .otherMouseUp]) { [weak self] event in
            if self?.handleWheelClick(event) == true { return nil }
            guard event.type == .otherMouseDown else { return event }
            guard let model = self?.coordinator.model(for: event.window) else { return event }
            if event.buttonNumber == 3 {
                Task { @MainActor in await model.handleSideButton(.previous) }
                return nil
            } else if event.buttonNumber == 4 {
                Task { @MainActor in await model.handleSideButton(.next) }
                return nil
            }
            return event
        }

        // Fullscreen cursor auto-hide restarts its 2 s idle timer on every movement (R11).
        moveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .keyDown, .leftMouseDown, .scrollWheel]) { [weak self] event in
            self?.refreshCursorHider()
            self?.followPointer(event)
            guard let model = self?.coordinator.model(for: event.window) else { return event }
            // FR-005: a key other than the confirming `←`/`→`, or a click, disarms the boundary hint.
            if event.type == .leftMouseDown {
                // An edge click is boundary input like `←`/`→` and keeps the hint armed (`018` C5).
                if CanvasHostNSView.edgeAction(for: event) == nil {
                    model.noteNonBoundaryInput()
                }
            } else if event.type == .keyDown {
                let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    .subtracting([.capsLock, .numericPad, .function])
                if !GalleryKeyMap.keepsBoundaryArmed(keyCode: event.keyCode, hasModifiers: !modifiers.isEmpty) {
                    model.noteNonBoundaryInput()
                }
            }
            return event
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyDown(event)
        }
    }

    /// The menu bar belongs to no window, and a fast pointer gets there without touching the top edge (`019` T197).
    func followPointer(_ event: NSEvent) {
        if event.type == .mouseMoved { coordinator.front.model?.followTopChrome() }
    }

    /// A click with the mouse wheel on a card opens it in a new tab. Pressed and released on the same card
    /// counts as a click; turning the wheel sends no button event at all (`019` FR-006).
    func handleWheelClick(_ event: NSEvent) -> Bool {
        guard event.buttonNumber == 2, let model = coordinator.model(for: event.window), model.viewMode == .browser else { return false }
        let card = WheelClickArea.area(at: event.locationInWindow, in: event.window?.contentView)
        if event.type == .otherMouseDown {
            pressedCard = card
            return card != nil
        }
        defer { pressedCard = nil }
        guard let card, card === pressedCard else { return false }
        card.action()
        return true
    }

    /// Keys of a viewer window that no menu item owns. `nil` means handled. Settings and panels keep
    /// their keys, and `A`/`D` (Q18) never act while a text field edits (`ShortcutGate`, FR-023).
    func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        if TextFieldUndo.handle(event, firstResponder: event.window?.firstResponder) { return nil }
        guard let model = coordinator.model(for: event.window) else { return event }
        if model.recognition != .idle, handleRecognitionKey(event, model) { return nil }
        // `018` C6: `⌘A` selects every visible card and `Esc` clears, browser only, through the gate.
        if model.viewMode == .browser, !(event.window?.firstResponder is NSText) {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
            if flags == .command, GalleryKeyMap.shortcutLetter(for: event) == "a" {
                return model.selectAllBrowserItems() ? nil : event
            }
            if flags.isEmpty, event.keyCode == 53, !model.shortcutContext.hasBlockingFocus {
                return model.clearBrowserSelection() ? nil : event
            }
        }
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function]).isEmpty,
              !(event.window?.firstResponder is NSText)
        else { return event }
        // Delete moves the shown target to the Trash, wherever the focus is in a viewer window (T082).
        if event.keyCode == 51, coordinator.isViewerWindow(event.window) {
            return model.handleDeleteKey() ? nil : event
        }
        // `↑`/`↓`: browser row selection, vertical pan when zoomed, or consistent spread navigation at fit zoom (`020`, FR-008).
        if let vertical = GalleryArrowKey.direction(forKeyCode: event.keyCode) {
            if model.viewMode == .browser {
                model.moveBrowserSelection(vertical)
                return nil
            }
            if ShortcutGate.allows(vertical == .up ? .panUp : .panDown, context: model.shortcutContext) {
                model.panVertically(vertical)
                return nil
            }
            if !model.shortcutContext.hasBlockingFocus, model.viewMode == .singleImage, model.session.canNavigateSiblings {
                Task { @MainActor in await model.navigateVertical(vertical == .up ? .up : .down) }
                return nil
            }
            return event
        }
        if let command = GalleryKeyMap.keyCommand(for: GalleryKeyMap.shortcutLetter(for: event)) {
            Task { @MainActor in await model.runInputCommand(command) }
            return nil
        }
        guard let direction = GalleryKeyMap.containerJumpDirection(for: GalleryKeyMap.shortcutLetter(for: event)) else { return event }
        Task { @MainActor in await model.jumpContainer(direction) }
        return nil
    }

    /// `Esc` ends a recognition or its result. While one is shown, `⌘A` and `⌘C` belong to it (`019` C8). A
    /// focused text field and an open prompt keep their keys.
    private func handleRecognitionKey(_ event: NSEvent, _ model: MacViewerModel) -> Bool {
        guard !(event.window?.firstResponder is NSText), !model.shortcutContext.hasBlockingFocus else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        if flags.isEmpty, event.keyCode == 53 { return model.endRecognition() }
        guard flags == .command, model.recognizedText != nil || model.chosenCode != nil else { return false }
        switch GalleryKeyMap.shortcutLetter(for: event) {
        case "a":
            model.selectAllRecognizedText()
            return true
        case "c":
            Task { await model.copyRecognized() }
            return true
        default:
            return false
        }
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        coordinator.open(urls)
    }

    /// The "+" button of the tab bar; AppKit shows it because this method exists (`019` FR-007).
    @objc public func newWindowForTab(_ sender: Any?) { coordinator.newTab() }

    /// Clicking the Dock icon while only Settings is open.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard coordinator.controllers.isEmpty else { return true }
        coordinator.openEmptyWindowIfNeeded()
        return false
    }

    /// A file operation always ends safely before the app quits (`018` T099, FR-015a).
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let working = sessions().filter(\.batchRunner.isRunning)
        guard !working.isEmpty else { return .terminateNow }
        Task {
            var ended = true
            for model in working where await !model.endFileOperationsForQuit() {
                ended = false
                model.window?.makeKeyAndOrderFront(nil)  // it shows what could not be put back
            }
            replyToTerminate(ended)
        }
        return .terminateLater
    }

    public func applicationWillTerminate(_ notification: Notification) {
        coordinator.saveFrontFrame()
        coordinator.saveWindows(beforeQueryingFolders: { [self] in coordinator.hideWindowsForQuit() })  // before the sessions let go of their folder access
        for session in sessions() { session.endSession() }
        if let monitor = mouseMonitor {
            NSEvent.removeMonitor(monitor)
            mouseMonitor = nil
        }
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if let monitor = moveMonitor {
            NSEvent.removeMonitor(monitor)
            moveMonitor = nil
        }
        cursorHider.stop()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
