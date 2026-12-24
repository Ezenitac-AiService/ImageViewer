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
    var onClose: (ViewerWindowController) -> Void = { _ in }
    private var titleUpdates: AnyCancellable?
    private var isEndingOperation = false

    init(model: MacViewerModel, window: NSWindow) {
        self.model = model
        self.window = window
        super.init()
        model.window = window
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        // Tabs come with their own rules for hidden sessions (`019` T049); until then the system
        // setting "Prefer tabs" must not join windows.
        window.tabbingMode = .disallowed
        window.acceptsMouseMovedEvents = true
        let content = NSHostingView(rootView: ViewerWindowRoot(model: model))
        content.sizingOptions = []  // the user sizes the window, not its content
        window.contentView = content
        window.contentMinSize = Self.minContentSize
        window.delegate = self
        titleUpdates = model.$session.map(Self.title).removeDuplicates().sink { [weak window] in window?.title = $0 }
    }

    /// The folder or archive and the current file, never the full path.
    static func title(for session: ViewerSession) -> String {
        let file = session.currentEntry.map { entry in
            entry.archiveDescriptor?.displayName ?? entry.url.lastPathComponent
        }
        let container: String?
        switch session.accessMode {
        case .folder(let url, _): container = url.path == "/" ? nil : url.lastPathComponent
        case .archive(let url, _): container = url.lastPathComponent
        case .singleFile: container = nil
        }
        let parts = [container, file].compactMap { $0 }.map { LogRedactor.sanitize($0) }
        return parts.isEmpty ? "ImageViewer" : parts.joined(separator: " — ")
    }

    // MARK: Closing

    /// A window that changes files ends its operation safely first and closes afterwards, so its
    /// progress and messages stay visible (`018` T099).
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.batchRunner.isRunning else { return true }
        guard !isEndingOperation else { return false }
        isEndingOperation = true
        Task {
            let ended = await model.endFileOperationsForQuit()
            isEndingOperation = false
            if ended { window.performClose(nil) }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        titleUpdates = nil
        model.endSession()
        onClose(self)
    }

    // MARK: Key window and fullscreen

    func windowDidBecomeKey(_ notification: Notification) { onBecomeKey(self) }

    /// AppKit applies these while this window's space is in front, and restores them afterwards.
    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposed: NSApplication.PresentationOptions) -> NSApplication.PresentationOptions {
        [.fullScreen, .autoHideMenuBar, .autoHideDock]
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        model.isFullscreen = true
        onFullscreenChange(self)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        model.isFullscreen = false
        model.isTopHovering = false
        onFullscreenChange(self)
    }
}

private struct ViewerWindowRoot: View {
    @ObservedObject var model: MacViewerModel

    var body: some View {
        MainViewerView(model: model)
            .environment(\.hoverTooltipsEnabled, model.settings.hoverTooltipsEnabled)
            .frame(minWidth: ViewerWindowController.minContentSize.width, maxWidth: .infinity,
                   minHeight: ViewerWindowController.minContentSize.height, maxHeight: .infinity)
    }
}
