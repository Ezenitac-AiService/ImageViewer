import AppKit
import Combine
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
    let allowsTabs: Bool
    private var restoreSetting: AnyCancellable?
    var hasRestored = false
    var notRestoredCount = 0
    /// The tabs closed in this run (FR-008).
    private(set) var closedTabs = ClosedTabStack() {
        didSet { front.hasClosedTabs = !closedTabs.isEmpty }
    }

    init(
        context: ViewerAppContext,
        makeModel: (@MainActor () -> MacViewerModel)? = nil,
        makeWindow: @escaping @MainActor () -> NSWindow = WindowCoordinator.standardWindow,
        frameName: String? = "ViewerWindow",
        allowsTabs: Bool = true
    ) {
        self.context = context
        self.makeModel = makeModel ?? { MacViewerModel(context: context, filePanel: MacFilePanel()) }
        self.makeWindow = makeWindow
        self.frameName = frameName
        self.allowsTabs = allowsTabs
        NSWindow.allowsAutomaticWindowTabbing = allowsTabs
        // The list exists only while the setting is on (FR-008a).
        restoreSetting = context.settings.$settings.map(\.restoreWindowsAndTabs).removeDuplicates()
            .sink { isOn in if !isOn { try? context.savedWindows?.erase() } }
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

    /// Opens every folder and archive in its own window or tab, and the images of one folder in one.
    func open(_ urls: [URL]) {
        restoreSavedWindows()  // what the user opens now comes to the front of it
        let targets = Self.targets(in: urls)
        for url in targets.prefix(Self.maxItemsPerRequest) {
            let opensTab = context.settings.settings.finderOpenTarget == .newTab
            let model = opensTab ? openTab(nil)?.model : openWindow()
            model?.openSelectedURL(url, acquireSecurityScope: true)
        }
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
    func openWindow() -> MacViewerModel {
        let controller = makeController()
        controller.loadContentIfNeeded()
        place(controller.window)
        controllers.append(controller)
        setFront(controller.model)
        controller.window.makeKeyAndOrderFront(nil)
        return controller.model
    }

    private func makeController() -> ViewerWindowController {
        let controller = ViewerWindowController(model: makeModel(), window: makeWindow(), allowsTabs: allowsTabs)
        controller.onBecomeKey = { [weak self] controller in
            self?.setFront(controller.model)
            self?.updateVisibility()
        }
        controller.onTabsChange = { [weak self] in self?.updateVisibility() }
        controller.onFullscreenChange = { [weak self] _ in
            self?.controllers.forEach { $0.applyLevel() }
            self?.onFullscreenChange()
        }
        controller.model.openTabs = { [weak self, weak controller] places in
            guard let self, let controller else { return }
            // Each one goes right behind this tab, so the last one first keeps their order.
            for place in places.reversed() { openBackgroundTab(place, behind: controller) }
        }
        controller.onClose = { [weak self] in self?.didClose($0, record: $1) }
        return controller
    }

    /// The selected tab of every window is shown, the others are hidden (FR-011).
    func updateVisibility() {
        shareAlwaysOnTop()
        func isFront(_ controller: ViewerWindowController) -> Bool {
            controller.window.tabGroup?.selectedWindow.map { $0 === controller.window } ?? true
        }
        // What is hidden lets go of its memory first.
        for controller in controllers where !isFront(controller) { controller.model.hideTab() }
        for controller in controllers where isFront(controller) {
            controller.loadContentIfNeeded()
            controller.model.showTab()
        }
    }

    // MARK: Tabs (FR-007, FR-008, contract C5)

    var frontController: ViewerWindowController? { controllers.first { $0.model === front.model } }

    /// A tab for `place` right behind the front one, which stays in front. It loads when it is first shown.
    @discardableResult
    func openBackgroundTab(_ place: ClosedTabRecord, behind host: ViewerWindowController? = nil) -> ViewerWindowController? {
        guard allowsTabs, let host = host ?? frontController else { return openTab(place) }
        return addTab(place, behind: host)
    }

    /// A tab right behind the front one that comes to the front, or a window when there is none.
    @discardableResult
    func openTab(_ place: ClosedTabRecord?) -> ViewerWindowController? {
        guard allowsTabs, let host = frontController else {
            let model = openWindow()
            model.madeFor = place
            model.openMadeForPlace()
            return frontController
        }
        let controller = addTab(place, behind: host)
        setFront(controller.model)
        controller.window.makeKeyAndOrderFront(nil)
        updateVisibility()
        return controller
    }

    func addTab(_ place: ClosedTabRecord?, behind host: ViewerWindowController, ordered: NSWindow.OrderingMode = .above) -> ViewerWindowController {
        let controller = makeController()
        controller.model.madeFor = place
        controller.model.isTabHidden = true
        controller.isAlwaysOnTop = host.isAlwaysOnTop
        controllers.append(controller)
        host.window.addTabbedWindow(controller.window, ordered: ordered)
        return controller
    }

    /// `⌘T`: the place of the front tab again, or an empty start view.
    func newTab() {
        guard front.allowsTabCommands else { return }
        openTab(front.model?.place)
    }

    /// `⌘⇧T`: the tab that was closed last. One whose location is gone is reported and opens nothing.
    func reopenClosedTab() {
        guard front.allowsTabCommands else { return }
        switch closedTabs.popFirstAvailable() {
        case .available(let record): openTab(record)
        case .unavailable(let record):
            let model = front.model ?? openWindow()
            model.gallery.post(.closedTabUnavailable, String(format: model.localized("tab.unavailable"), LogRedactor.sanitize(record.url.lastPathComponent)))
        case nil: break
        }
    }

    // MARK: Always on Top (FR-022, contract C10)

    func toggleAlwaysOnTop() {
        guard let front = frontController, let group = tabGroups.first else { return }
        let isOn = !front.isAlwaysOnTop
        for controller in group { controller.isAlwaysOnTop = isOn }
        self.front.isAlwaysOnTop = isOn
    }

    /// A tab that joined a window takes its state. One that left keeps its own.
    private func shareAlwaysOnTop() {
        for group in tabGroups {
            let tabGroup = group[0].window.tabGroup
            if Set(group.map(\.isAlwaysOnTop)).count > 1 {
                let isOn = (group.first { $0.knownTabGroup != nil && $0.knownTabGroup === tabGroup } ?? group[0]).isAlwaysOnTop
                for controller in group { controller.isAlwaysOnTop = isOn }
            }
            for controller in group { controller.knownTabGroup = tabGroup }
        }
        front.isAlwaysOnTop = frontController?.isAlwaysOnTop ?? false
    }

    /// The tabs of each window in their order, the front window first.
    var tabGroups: [[ViewerWindowController]] {
        var groups: [[ViewerWindowController]] = []
        for controller in [frontController].compactMap({ $0 }) + controllers where !groups.joined().contains(where: { $0 === controller }) {
            let windows = controller.window.tabGroup?.windows ?? [controller.window]
            let group = windows.compactMap { window in controllers.first { $0.window === window } }
            groups.append(group.isEmpty ? [controller] : group)
        }
        return groups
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
        front.isAlwaysOnTop = frontController?.isAlwaysOnTop ?? false
        context.settings.messageTarget = model
    }

    private func didClose(_ controller: ViewerWindowController, record: ClosedTabRecord?) {
        if let record { closedTabs.push(record) }
        saveFrame(of: controller)
        controllers.removeAll { $0 === controller }
        defer { updateVisibility() }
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
