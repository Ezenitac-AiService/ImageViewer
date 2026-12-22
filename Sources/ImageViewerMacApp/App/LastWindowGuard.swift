import AppKit
import Combine
import ImageViewerCore

/// Keeps the last viewer window open while a file operation runs, so its progress and messages stay
/// visible (`018` T099, spec Edge Case "Quitting during a batch"). Closing it then works like
/// quitting: the operation ends safely first, and the window closes afterwards.
///
/// The window's own delegate is replaced only while an operation runs, and every other delegate
/// call is forwarded to it. Windows opened meanwhile are held once they are on screen (T112). A
/// SwiftUI window closes only with its own delegate, so a window that may close gets it back first.
@MainActor
final class LastWindowGuard {
    private let windows: () -> [NSWindow]
    private weak var model: MacViewerModel?
    private var proxies: [WindowCloseProxy] = []
    private var observation: AnyCancellable?
    private var windowUpdates: AnyCancellable?
    private var isClosing = false
    /// The window that is closing with its own delegate in place.
    private weak var handedBack: NSWindow?

    init(model: MacViewerModel, windows: @escaping () -> [NSWindow] = { ViewerWindows.all }) {
        self.model = model
        self.windows = windows
        observation = model.batchRunner.$state
            .map(\.isRunning)
            .removeDuplicates()
            .sink { [weak self] running in
                if running { self?.hold() } else { self?.release() }
            }
    }

    private func hold() {
        release()
        windows().forEach(hold)
        // AppKit posts this for every window on each event pass. It also covers a delegate that
        // SwiftUI sets after the window is on screen.
        windowUpdates = NotificationCenter.default.publisher(for: NSWindow.didUpdateNotification)
            .sink { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self, let window = notification.object as? NSWindow, window.isVisible,
                          window !== self.handedBack, !(window.delegate is WindowCloseProxy),
                          self.windows().contains(where: { $0 === window }) else { return }
                    self.hold(window)
                }
            }
    }

    private func hold(_ window: NSWindow) {
        proxies.append(WindowCloseProxy(window: window) { [weak self] in self?.shouldClose($0) ?? true })
    }

    private func release() {
        windowUpdates = nil
        proxies.reversed().forEach { $0.restore() }
        proxies = []
    }

    private func shouldClose(_ window: NSWindow) -> Bool {
        guard let model, model.batchRunner.isRunning else { return true }
        guard !windows().contains(where: { $0 !== window && ($0.isVisible || $0.isMiniaturized) }) else {
            handBackAndClose(window)
            return false
        }
        guard !isClosing else { return false }
        isClosing = true
        Task { [weak self, weak window] in
            let ended = await model.endFileOperationsForQuit()
            self?.isClosing = false
            if ended { window?.performClose(nil) }
        }
        return false
    }

    private func handBackAndClose(_ window: NSWindow) {
        Task { [weak self, weak window] in
            guard let self, let window else { return }
            handedBack = window
            proxies.reversed().filter { $0.window === window }.forEach { $0.restore() }
            proxies.removeAll { $0.window === window }
            window.performClose(nil)
            handedBack = nil
        }
    }
}

/// Stands in for a window's delegate and decides only `windowShouldClose`.
@MainActor
private final class WindowCloseProxy: NSObject, NSWindowDelegate {
    private(set) weak var window: NSWindow?
    private let mayClose: (NSWindow) -> Bool
    /// Set once; the Objective-C runtime reads it while forwarding. Strong, because SwiftUI lets go
    /// of its delegate while another one is in its place.
    private nonisolated(unsafe) let original: (any NSWindowDelegate)?

    init(window: NSWindow, mayClose: @escaping (NSWindow) -> Bool) {
        self.window = window
        self.mayClose = mayClose
        self.original = window.delegate
        super.init()
        window.delegate = self
    }

    func restore() {
        if window?.delegate === self { window?.delegate = original }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        mayClose(sender) && (original?.windowShouldClose?(sender) ?? true)
    }

    nonisolated override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }

    nonisolated override func forwardingTarget(for aSelector: Selector!) -> Any? {
        original?.responds(to: aSelector) == true ? original : super.forwardingTarget(for: aSelector)
    }
}
