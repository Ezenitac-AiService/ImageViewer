import AppKit
import ImageViewerCore

/// Opens and tracks the viewer windows (`019` contracts C2 and C3, FR-003).
@MainActor
final class WindowCoordinator {
    static let maxItemsPerRequest = 10
    static let defaultContentSize = CGSize(width: 1000, height: 700)

    let context: ViewerAppContext
    let front = FrontSession()
    private(set) var controllers: [ViewerWindowController] = []
    var onFullscreenChange: () -> Void = {}
    private let makeModel: @MainActor () -> MacViewerModel
    private let makeWindow: @MainActor () -> NSWindow
    private let frameName: String?

    init(
        context: ViewerAppContext,
        makeModel: (@MainActor () -> MacViewerModel)? = nil,
        makeWindow: @escaping @MainActor () -> NSWindow = WindowCoordinator.standardWindow,
        frameName: String? = "ViewerWindow"
    ) {
        self.context = context
        self.makeModel = makeModel ?? { MacViewerModel(context: context, filePanel: MacFilePanel()) }
        self.makeWindow = makeWindow
        self.frameName = frameName
        NSWindow.allowsAutomaticWindowTabbing = false  // until `019` T049
    }

    var sessions: [MacViewerModel] { controllers.map(\.model) }

    /// The session of an event's window. A popover or a sheet belongs to the window it is attached to.
    func model(for window: NSWindow?) -> MacViewerModel? {
        var current = window
        while let candidate = current {
            if let controller = controllers.first(where: { $0.window === candidate }) { return controller.model }
            current = candidate.sheetParent ?? candidate.parent
        }
        return nil
    }

    func isViewerWindow(_ window: NSWindow?) -> Bool {
        controllers.contains { $0.window === window }
    }

    // MARK: Opening

    /// Opens every folder and archive in its own window, and the images of one folder in one window.
    func open(_ urls: [URL]) {
        let targets = Self.targets(in: urls)
        for url in targets.prefix(Self.maxItemsPerRequest) { openWindow().openSelectedURL(url, acquireSecurityScope: true) }
        let left = targets.count - Self.maxItemsPerRequest
        if left > 0, let model = front.model {
            model.gallery.post(.openLimit, String(format: model.localized("open.limit"), Self.maxItemsPerRequest, left))
        }
    }

    /// "Open…": replaces the front window's content.
    func openInFrontWindow(_ url: URL) {
        (front.model ?? openWindow()).openSelectedURL(url, acquireSecurityScope: true)
    }

    func openEmptyWindowIfNeeded() {
        if controllers.isEmpty { openWindow() }
    }

    static func targets(in urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { url in
            guard url.isFileURL else { return false }
            var isFolder: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
            let isContainer = (exists && isFolder.boolValue) || DirectoryEnumerator.archiveExtensions.contains(url.pathExtension.lowercased())
            let key = isContainer ? "container:" + url.standardizedFileURL.path
                : "files:" + url.deletingLastPathComponent().standardizedFileURL.path
            return seen.insert(key).inserted
        }
    }

    @discardableResult
    private func openWindow() -> MacViewerModel {
        let window = makeWindow()
        let controller = ViewerWindowController(model: makeModel(), window: window)
        controller.onBecomeKey = { [weak self] in self?.setFront($0.model) }
        controller.onFullscreenChange = { [weak self] _ in self?.onFullscreenChange() }
        controller.onClose = { [weak self] in self?.didClose($0) }
        place(window)
        controllers.append(controller)
        setFront(controller.model)
        window.makeKeyAndOrderFront(nil)
        return controller.model
    }

    /// The first window appears where the last one was, and each further one a step beside it.
    private func place(_ window: NSWindow) {
        guard let frameName else { return }
        let open = controllers.filter { !$0.model.isFullscreen }.map(\.window)
        if let last = open.last, let screen = last.screen ?? NSScreen.main {
            window.setFrame(Self.cascadedFrame(after: open.map(\.frame), on: screen.visibleFrame), display: false)
        } else if !window.setFrameUsingName(frameName) {
            window.center()
        }
    }

    /// Remembers where the front window is, for the next start.
    func saveFrontFrame() {
        if let controller = controllers.first(where: { $0.model === front.model }) { saveFrame(of: controller) }
    }

    private func saveFrame(of controller: ViewerWindowController) {
        guard let frameName, !controller.model.isFullscreen else { return }
        controller.window.saveFrame(usingName: frameName)
    }

    /// One step beside the last window. AppKit's own cascade puts every further window on the same
    /// spot once it reaches the edge of the screen, so this one starts a new diagonal instead.
    static func cascadedFrame(after frames: [CGRect], on screen: CGRect) -> CGRect {
        let step: CGFloat = 28
        guard let last = frames.last else { return screen }
        func isFree(_ frame: CGRect) -> Bool {
            !frames.contains { abs($0.minX - frame.minX) < step / 2 && abs($0.maxY - frame.maxY) < step / 2 }
        }
        let next = last.offsetBy(dx: step, dy: -step)
        if screen.contains(next), isFree(next) { return next }
        let corner = CGRect(x: screen.minX, y: screen.maxY - last.height, width: last.width, height: last.height)
        for diagonal in 0..<20 {
            for index in 0..<20 {
                let frame = corner.offsetBy(dx: CGFloat(diagonal + index) * step, dy: -CGFloat(index) * step)
                if index > 0, !screen.contains(frame) { break }
                if frame.minX <= screen.maxX - 200, isFree(frame) { return frame }
            }
        }
        return next
    }

    private func setFront(_ model: MacViewerModel?) {
        front.change(to: model)
        context.settings.messageTarget = model
    }

    private func didClose(_ controller: ViewerWindowController) {
        saveFrame(of: controller)
        controllers.removeAll { $0 === controller }
        guard front.model === controller.model else { return }
        // AppKit makes the next window key a moment later; menus must not describe a closed one.
        let next = NSApp?.orderedWindows.lazy.compactMap { window in self.controllers.first { $0.window === window } }.first
        setFront((next ?? controllers.last)?.model)
    }

    static func standardWindow() -> NSWindow {
        NSWindow(contentRect: CGRect(origin: .zero, size: defaultContentSize),
                 styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    }
}
