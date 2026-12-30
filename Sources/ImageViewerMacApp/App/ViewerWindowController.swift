import AppKit
import Combine
import ImageViewerCore
import SwiftUI

/// One viewer window and its own model (`019` R2, data-model §2 `ViewerTab`).
@MainActor
final class ViewerWindowController: NSObject, NSWindowDelegate {
    static let minContentSize = CGSize(width: 640, height: 420)

    let window: NSWindow
    let model: MacViewerModel
    var onBecomeKey: (ViewerWindowController) -> Void = { _ in }
    var onFullscreenChange: (ViewerWindowController) -> Void = { _ in }
    /// Called before `performClose` closes this tab (e.g. `⌘W`), distinct from explicit `window.close()`.
    var onBeforePerformClose: (ViewerWindowController) -> Void = { _ in }
    /// Called with all open tabs of a window before they close together.
    var onBeforeWholeWindowCloses: ([ViewerWindowController]) -> Void = { _ in }
    /// Called when this window stays because its operation could not be ended.
    var onStaysOpen: () -> Void = {}
    /// Called before all windows close.
    var onBeforeAllWindowsClose: () -> Void = {}
    /// The record is taken before the session lets go of everything.
    var onClose: (ViewerWindowController, ClosedTabRecord?) -> Void = { _, _ in }
    var onTabsChange: () -> Void = {}
    /// Switched off while hiding windows at quit so AppKit notifications start no new reading (`027` T058).
    private(set) var callbacksEnabled = true

    func disableCallbacks() {
        callbacksEnabled = false
        displayMonitor?.stop()
    }
    /// macOS remembers under this name, for all processes of the app, whether the tab bar is shown. Only the tests change it.
    static var tabbingIdentifier = "viewer"
    /// "Always on Top" (FR-022). The coordinator keeps all tabs of a window the same.
    var isAlwaysOnTop = false {
        didSet { applyLevel() }
    }
    /// The window closes with all its tabs, so no waiting tab takes the place of this one.
    private var isClosingWholeWindow = false
    /// The tab group at the last look, which tells who joined whom.
    weak var knownTabGroup: NSWindowTabGroup?
    private var titleUpdates: AnyCancellable?
    private var displayMonitor: DisplayCapabilityMonitor?
    private var isEndingOperation = false
    /// Maximum wait before asking the user to keep waiting or close anyway (`028` FR-008a).
    var quitWait: Duration = .seconds(2)
    /// Prompt shown when an active file command outlives `quitWait` (tests inject a non-blocking closure).
    var quitPrompt: @MainActor (QuitPromptKind, AppLocale, NSWindow?) async -> QuitDecision = { kind, locale, window in
        await ImageViewerAppDelegate.presentQuitPrompt(kind: kind, locale: locale, over: window)
    }
    /// Set once the user explicitly chooses "Close Anyway" so the immediate follow-up close bypasses the wait.
    private var forceCloseConfirmed = false
    /// Last decision resolved by `windowShouldClose(_:)` (useful for tests/diagnostics).
    private(set) var lastQuitDecision: QuitDecision?
    /// It closes in this step, or once its running operation has ended.
    var isAboutToClose: Bool { isClosingWholeWindow || isEndingOperation }

    init(model: MacViewerModel, window: NSWindow, allowsTabs: Bool = false) {
        self.model = model
        self.window = window
        super.init()
        model.window = window
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = allowsTabs ? .automatic : .disallowed
        window.tabbingIdentifier = Self.tabbingIdentifier
        window.acceptsMouseMovedEvents = true
        window.collectionBehavior.insert([.managed, .fullScreenPrimary])  // also at the floating level
        window.contentMinSize = Self.minContentSize
        window.delegate = self
        if let closeButton = window.standardWindowButton(.closeButton) {
            closeButton.target = self
            closeButton.action = #selector(closeButtonPressed(_:))
        }
        titleUpdates = model.$session.combineLatest(model.$viewMode, model.$madeFor)
            .map { Self.title(for: $0, viewMode: $1, madeFor: $2) }
            .removeDuplicates()
            .sink { [weak window] in window?.title = $0 }
        let monitor = DisplayCapabilityMonitor(window: window) { [weak self] snapshot in
            guard let self, self.callbacksEnabled else { return }
            self.model.updateDisplayCapability(snapshot)
        }
        monitor.start()
        if let initial = monitor.lastSnapshot {
            model.displayCapability = initial
        }
        displayMonitor = monitor
    }

    /// Builds the views when the tab is first shown. Many tabs open at once, and each would take a moment
    /// for something that nobody sees yet (SC-004a).
    func loadContentIfNeeded() {
        guard !(window.contentView is NSHostingView<ViewerWindowRoot>) else { return }
        let content = NSHostingView(rootView: ViewerWindowRoot(model: model))
        content.sizingOptions = [.minSize]  // preserve minimum size without resizing the window to its content
        window.contentView = content
    }

    /// The folder or archive, in single view with the current file, never the full path (FR-010).
    static func title(for session: ViewerSession, viewMode: BrowserViewMode, madeFor place: ClosedTabRecord? = nil) -> String {
        if let place { return LogRedactor.sanitize(place.url.lastPathComponent) }
        var file = session.currentEntry.map { entry in
            entry.archiveDescriptor?.displayName ?? entry.url.lastPathComponent
        }
        if viewMode == .browser, case .singleFile = session.accessMode {} else if viewMode == .browser { file = nil }
        let container: String?
        switch session.accessMode {
        case .folder(let url, _): container = url.path == "/" ? nil : url.lastPathComponent
        case .archive(let url, _): container = url.lastPathComponent
        case .singleFile: container = nil
        }
        let parts = [container, file].compactMap { $0 }.map { LogRedactor.sanitize($0) }
        return parts.isEmpty ? "ImageViewer" : parts.joined(separator: " — ")
    }

    /// Every tab is a window of its own with its own level (R14).
    func applyLevel() {
        let level: NSWindow.Level = isAlwaysOnTop ? .floating : .normal
        if window.level != level { window.level = level }
    }

    // MARK: Closing

    /// The red button closes the window with all its tabs, with `⌥` all windows, as macOS does.
    @objc private func closeButtonPressed(_ sender: NSButton) {
        if Self.asksForAllWindows(NSApp?.currentEvent), let window = window as? ViewerWindow {
            window.closeAll(sender)
        } else {
            closeWholeWindow()
        }
    }

    /// Only a click counts: VoiceOver presses the button with `⌃⌥Space`.
    static func asksForAllWindows(_ event: NSEvent?) -> Bool {
        event?.type == .leftMouseUp && event?.modifierFlags.contains(.option) == true
    }

    /// Closes only this tab (`⌘W`).
    func performClose() {
        guard window.attachedSheet == nil else { return NSSound.beep() }
        if windowShouldClose(window) { window.close() }
    }

    /// Closes every tab, also those still to come. One with a running operation ends that first and closes afterwards.
    func closeWholeWindow() {
        let front = window.tabGroup?.selectedWindow ?? window
        let others = (window.tabGroup?.windows ?? []).filter { $0 !== front }
        // The front tab closes last, as macOS does it: no hidden tab is shown on the way, and it is reopened first.
        let tabs = others.reversed() + [front]
        guard tabs.allSatisfy({ $0.attachedSheet == nil }) else { return NSSound.beep() }
        let controllers = tabs.compactMap { $0.delegate as? ViewerWindowController }
        onBeforeWholeWindowCloses(controllers)
        for controller in controllers { controller.isClosingWholeWindow = true }
        for controller in controllers { controller.closeWithWholeWindow() }
    }

    private func closeWithWholeWindow() {
        isClosingWholeWindow = true
        if windowShouldClose(window) { window.close() }
    }

    /// A window that changes files ends its operation safely first and closes afterwards, so its
    /// progress and messages stay visible (`018` T099; `028` FR-008a).
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if forceCloseConfirmed {
            forceCloseConfirmed = false
            if !isClosingWholeWindow {
                onBeforePerformClose(self)
            }
            return true
        }
        if model.hasActiveFileCommand {
            guard !isEndingOperation else { return false }
            isEndingOperation = true
            // Request cancel synchronously before the async Task hop so callers/tests releasing
            // an in-flight item immediately after `windowShouldClose` always enter rollback (`019` T188).
            model.batchRunner.cancel()
            let waitDuration = quitWait
            let prompt = quitPrompt
            Task {
                let outcome = await ImageViewerAppDelegate.waitForQuitOperations(timeout: waitDuration) {
                    await self.model.endFileOperationsForQuit()
                }
                // The user may have asked for the whole window meanwhile.
                let wholeWindow = isClosingWholeWindow
                switch outcome {
                case .finished(let ended):
                    isEndingOperation = false
                    isClosingWholeWindow = false
                    lastQuitDecision = .finishedCleanly
                    guard ended else { return onStaysOpen() }
                    if wholeWindow { closeWithWholeWindow() } else { window.performClose(nil) }
                case .timedOut:
                    let decision = await prompt(.closeWindow, model.settings.locale, window)
                    isEndingOperation = false
                    isClosingWholeWindow = false
                    lastQuitDecision = decision
                    switch decision {
                    case .keepWaiting:
                        window.makeKeyAndOrderFront(nil)
                        onStaysOpen()
                    case .quitAnyway, .finishedCleanly:
                        forceCloseConfirmed = true
                        if wholeWindow { closeWithWholeWindow() } else { window.performClose(nil) }
                    }
                }
            }
            return false
        }
        if !isClosingWholeWindow {
            onBeforePerformClose(self)
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        titleUpdates = nil
        // Never fall back to `ContainerLocation.canonicalize` on close or quit (`027` T058, R1).
        let record = model.shownPlace != nil ? model.place : model.place(canonicalize: { $0 })
        displayMonitor?.stop()
        model.endSession()
        onClose(self, record)
    }

    // MARK: Key window and fullscreen

    func windowDidBecomeKey(_ notification: Notification) {
        guard callbacksEnabled else { return }
        onBecomeKey(self)
    }

    /// Joining and separating windows shows or hides tabs without making them key.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard callbacksEnabled else { return }
        onTabsChange()
    }

    /// AppKit applies these while this window's space is in front, and restores them afterwards.
    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposed: NSApplication.PresentationOptions) -> NSApplication.PresentationOptions {
        [.fullScreen, .autoHideMenuBar, .autoHideDock]
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        guard callbacksEnabled else { return }
        model.isFullscreen = true
        onFullscreenChange(self)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        guard callbacksEnabled else { return }
        model.isFullscreen = false
        model.isTopHovering = false
        onFullscreenChange(self)
    }
}

struct ViewerWindowRoot: View {
    @ObservedObject var model: MacViewerModel

    var body: some View {
        MainViewerView(model: model)
            .environment(\.hoverTooltipsEnabled, model.settings.hoverTooltipsEnabled)
            .environment(\.wasOpenedByMacOS, model.wasOpenedByMacOS)
            .frame(minWidth: ViewerWindowController.minContentSize.width, maxWidth: .infinity,
                   minHeight: ViewerWindowController.minContentSize.height, maxHeight: .infinity)
    }
}
