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
    /// The tabs of the last run whose locations are still being checked.
    var restoring: RestoringWindows?
    /// Background tabs from the last run waiting to be created after the front image renders (`019` T178).
    var pendingDeferredTabs: DeferredTabRestore?
    /// Items from Finder that came before the first restored windows were there.
    var waitingOpens: [[URL]] = []
    var hasLaunched = false
    private(set) var reopening: Task<Void, Never>?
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
        if restoring?.isInFirstStep == true { return waitingOpens.append(urls) }
        let targets = Self.targets(in: urls)
        for url in targets.prefix(Self.maxItemsPerRequest) {
            let opensTab = context.settings.settings.finderOpenTarget == .newTab
            let model = opensTab ? openTab(nil)?.model : openWindow()
            model?.wasOpenedByMacOS = true
            model?.openSelectedURL(url, acquireSecurityScope: true)
        }
        let left = targets.count - Self.maxItemsPerRequest
        if left > 0, let model = front.model {
            model.gallery.post(.openLimit, .openLimit(Self.maxItemsPerRequest, left: left))
        }
    }

    /// "Open…": replaces the front window's content.
    func openInFrontWindow(_ url: URL) {
        (front.model ?? openWindow()).openSelectedURL(url, acquireSecurityScope: true)
    }

    func openEmptyWindowIfNeeded() {
        if controllers.isEmpty, restoring == nil { openWindow() }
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

    /// A new window in front, or right behind `neighbor`.
    @discardableResult
    func openWindow(behind neighbor: ViewerWindowController? = nil) -> MacViewerModel {
        let controller = makeController()
        controller.loadContentIfNeeded()
        place(controller.window)
        controllers.append(controller)
        if let neighbor {
            controller.window.order(.below, relativeTo: neighbor.window.windowNumber)
        } else {
            setFront(controller.model)
            controller.window.makeKeyAndOrderFront(nil)
        }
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
            for controller in self?.controllers ?? [] { controller.applyLevel() }
            self?.onFullscreenChange()
        }
        controller.model.openTabs = { [weak self, weak controller] places in
            guard let self, let controller else { return }
            // Each one goes right behind this tab, so the last one first keeps their order.
            for place in places.reversed() { openBackgroundTab(place, behind: controller) }
        }
        controller.onBeforePerformClose = { [weak self] in self?.preparePerformClose($0) }
        controller.onBeforeWholeWindowCloses = { [weak self] in self?.giveUpWaitingTabs(of: $0) }
        controller.onStaysOpen = { [weak self] in self?.endLaunchAfterClosing() }
        controller.onBeforeAllWindowsClose = { [weak self] in self?.giveUpAllWaiting() }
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

    /// `⌘⇧T`: the tab that was closed last. One whose location cannot be opened is reported and opens nothing.
    /// Several requests are answered one after another, so the tabs return in their order.
    func reopenClosedTab() {
        guard front.allowsTabCommands else { return }
        let before = reopening
        reopening = Task { [weak self] in
            await before?.value
            await self?.reopenNewestClosedTab()
        }
    }

    private func reopenNewestClosedTab() async {
        guard front.allowsTabCommands, let record = closedTabs.takeNewest() else { return }
        switch await context.locations.answer(for: record, connectsVolume: true, within: LocationChecks.shownLimit) {
        case .available(let place):
            // A prompt may have opened meanwhile.
            guard front.allowsTabCommands else { return closedTabs.push(record) }
            openTab(place)
        case .missing(let reason, _):
            if reason == .noAnswer { closedTabs.keepAsOldest(record) }
            let model = front.model ?? openWindow()
            model.gallery.post(.closedTabUnavailable, .key(reason.textKey, name: LogRedactor.sanitize(record.url.lastPathComponent)))
        }
    }

    func rememberClosed(_ record: ClosedTabRecord) { closedTabs.push(record) }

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
        removeClosedControllerFromDeferredRestore(controller)
        promoteNextWaitingWindowIfLastOpen(closing: controller)
        saveFrame(of: controller)
        controllers.removeAll { $0 === controller }
        defer {
            updateVisibility()
            endLaunchAfterClosing()
        }
        guard front.model === controller.model else { return }
        // AppKit makes the next window key a moment later; menus must not describe a closed one.
        let next = NSApp?.orderedWindows.lazy.compactMap { window in self.controllers.first { $0.window === window } }.first
        setFront((next ?? controllers.last)?.model)
    }

    /// Not while other tabs of the same window still close: the notice about tabs not restored would go to one of them.
    private func endLaunchAfterClosing() {
        guard !controllers.isEmpty, !controllers.contains(where: \.isClosingWholeWindow) else { return }
        endLaunchIfRestored()
    }

    static func standardWindow() -> NSWindow {
        ViewerWindow(
            contentRect: CGRect(origin: .zero, size: defaultContentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
    }
}

/// Lets the controller tell closing this tab from closing the whole window or all windows. AppKit's own `performClose`
/// presses the red button, which closes the whole window here, so it is not used (`019` T188).
class ViewerWindow: NSWindow {
    private var controller: ViewerWindowController? { delegate as? ViewerWindowController }

    override func performClose(_ sender: Any?) {
        guard let controller else { return super.performClose(sender) }
        controller.performClose()
    }

    /// The action of the item Close Window (`⇧⌘W`) that macOS adds. Its own one does not know the tabs still to come.
    @objc(performCloseTabbedWindowGroup:) func closeWithAllTabs(_ sender: Any?) {
        controller?.closeWholeWindow()
    }

    /// Close All (`⌥⌘W`) reaches the front window before the app, which closes all windows but does not know what is
    /// still to come.
    @objc func closeAll(_ sender: Any?) {
        controller?.onBeforeAllWindowsClose()
        NSApplication.shared.sendAction(#selector(closeAll(_:)), to: NSApplication.shared, from: sender)
    }
}
