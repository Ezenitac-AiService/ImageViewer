import AppKit
import Combine
import ImageViewerCore
import Synchronization

/// Result of a bounded `itemKind` lookup for an external entry point (`027` T017, C1).
enum ExternalItemLookup: Sendable {
    case exists(kind: DiskItemKind, canonicalPath: String)
    case missing
    case unknown
}

/// Checks up to `urls.count` items through `LocationAccess.itemKind`, at most `maxConcurrent` (`8`)
/// at a time, sharing one `deadline` (`200 ms`). Unanswered or unstarted items stay `.unknown`
/// and never block the main actor or Swift's shared thread pool (`027` T017, C1, R2).
func lookUpExternalItems(
    _ urls: [URL],
    access: LocationAccess,
    maxConcurrent: Int = 8,
    deadline: Duration = .milliseconds(200)
) async -> [ExternalItemLookup] {
    guard !urls.isEmpty else { return [] }
    struct State {
        var results: [ExternalItemLookup]
        var nextIndex = 0
        var inFlight = 0
        var finished = false
        var continuation: CheckedContinuation<[ExternalItemLookup], Never>?
    }
    let state = Mutex(State(results: Array(repeating: .unknown, count: urls.count)))

    @Sendable func launchNext() {
        while true {
            let next: (index: Int, url: URL)? = state.withLock { s in
                guard !s.finished, s.inFlight < maxConcurrent, s.nextIndex < urls.count else { return nil }
                let idx = s.nextIndex
                s.nextIndex += 1
                s.inFlight += 1
                return (idx, urls[idx])
            }
            guard let (idx, url) = next else { break }

            let thread = Thread {
                let complete: @Sendable (ExternalItemLookup) -> Void = { lookup in
                    let cont: CheckedContinuation<[ExternalItemLookup], Never>? = state.withLock { s in
                        s.results[idx] = lookup
                        s.inFlight -= 1
                        if !s.finished, s.inFlight == 0, s.nextIndex == urls.count {
                            s.finished = true
                            let c = s.continuation
                            s.continuation = nil
                            return c
                        }
                        return nil
                    }
                    if let cont {
                        cont.resume(returning: state.withLock { $0.results })
                    } else {
                        launchNext()
                    }
                }

                let bookmark: Data
                do {
                    bookmark = try access.plainBookmark(url)
                } catch {
                    let nsError = error as NSError
                    let isMissing = nsError.domain == NSCocoaErrorDomain
                        && (nsError.code == NSFileNoSuchFileError || nsError.code == NSFileReadNoSuchFileError)
                    complete(isMissing ? .missing : .unknown)
                    return
                }

                access.itemKind(bookmark, url.path) { result in
                    switch result {
                    case .success(let info):
                        complete(.exists(kind: info.kind, canonicalPath: info.canonicalPath))
                    case .failure(.notFound):
                        complete(.missing)
                    case .failure:
                        complete(.unknown)
                    }
                }
            }
            thread.name = "ExternalItemLookup"
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    return await withCheckedContinuation { continuation in
        state.withLock { s in
            s.continuation = continuation
        }
        launchNext()

        let checkImmediate: CheckedContinuation<[ExternalItemLookup], Never>? = state.withLock { s in
            if !s.finished, s.inFlight == 0, s.nextIndex == urls.count {
                s.finished = true
                let c = s.continuation
                s.continuation = nil
                return c
            }
            return nil
        }
        if let checkImmediate {
            checkImmediate.resume(returning: state.withLock { $0.results })
            return
        }

        Task {
            try? await Task.sleep(for: deadline)
            let cont: CheckedContinuation<[ExternalItemLookup], Never>? = state.withLock { s in
                guard !s.finished else { return nil }
                s.finished = true
                let c = s.continuation
                s.continuation = nil
                return c
            }
            if let cont {
                cont.resume(returning: state.withLock { $0.results })
            }
        }
    }
}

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
    /// Number of in-flight Finder `open(_:)` kind-lookup batches (`027` T017).
    private var pendingExternalOpens = 0
    var hasPendingExternalOpens: Bool { pendingExternalOpens > 0 }
    /// Deferred empty-window creation while a Finder launch waits for its `200 ms` kind lookup (`027` T017).
    private var wantsEmptyWindowIfNeeded = false
    var hasLaunched = false
    private(set) var reopening: Task<Void, Never>?
    private var reopenGeneration: UInt64 = 0
    private var activeReopenNotice: (model: MacViewerModel, openingID: UUID)?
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
    /// Looks up item kinds through `PlaceReader` (at most `8` at a time, `200 ms` total) before
    /// deduplicating and opening (`027` T017, C1, R2).
    func open(_ urls: [URL]) {
        restoreSavedWindows()  // what the user opens now comes to the front of it
        if restoring?.isInFirstStep == true { return waitingOpens.append(urls) }
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return }
        pendingExternalOpens += 1
        let access = context.locations.access
        Task { @MainActor [weak self] in
            let resolved = await Self.resolveTargets(in: fileURLs, access: access)
            guard let self else { return }
            self.pendingExternalOpens -= 1
            for target in resolved.prefix(Self.maxItemsPerRequest) {
                let opensTab = self.context.settings.settings.finderOpenTarget == .newTab
                let model = opensTab ? self.openTab(nil)?.model : self.openWindow()
                model?.wasOpenedByMacOS = true
                model?.openResolvedURL(target.url, kind: target.kind, acquireSecurityScope: true)
            }
            let left = resolved.count - Self.maxItemsPerRequest
            if left > 0, let model = self.front.model {
                model.gallery.post(.openLimit, .openLimit(Self.maxItemsPerRequest, left: left))
            }
            if self.wantsEmptyWindowIfNeeded, self.pendingExternalOpens == 0,
               self.controllers.isEmpty, self.restoring == nil {
                self.wantsEmptyWindowIfNeeded = false
                self.openWindow()
            }
        }
    }

    /// "Open…": replaces the front window's content.
    func openInFrontWindow(_ url: URL) {
        (front.model ?? openWindow()).openSelectedURL(url, acquireSecurityScope: true)
    }

    func openEmptyWindowIfNeeded() {
        guard controllers.isEmpty, restoring == nil else { return }
        if pendingExternalOpens > 0 {
            wantsEmptyWindowIfNeeded = true
            return
        }
        openWindow()
    }

    struct ResolvedTarget: Sendable {
        let url: URL
        let kind: DiskItemKind
    }

    /// Deduplicates `urls` using canonical paths from `LocationAccess.itemKind` (at most `8` at a time,
    /// `200 ms` total), falling back to the extension and the path as given when unanswered (`027` T017, R2, FR-005).
    static func resolveTargets(in urls: [URL], access: LocationAccess) async -> [ResolvedTarget] {
        let fileURLs = urls.filter(\.isFileURL)
        let lookups = await lookUpExternalItems(fileURLs, access: access)
        var seen = Set<String>()
        var targets: [ResolvedTarget] = []
        for (url, lookup) in zip(fileURLs, lookups) {
            let kind: DiskItemKind
            let pathForKey: String
            switch lookup {
            case .exists(let foundKind, let canonicalPath):
                kind = foundKind
                pathForKey = canonicalPath
            case .missing, .unknown:
                kind = MacViewerModel.fallbackItemKind(for: url)
                pathForKey = url.path
            }
            let isContainer = kind == .folder || kind == .archive
            let key: String
            if isContainer {
                key = "container:" + ContainerLocation.normalizeCanonicalPath(pathForKey)
            } else {
                let parentPath = URL(filePath: pathForKey, directoryHint: .notDirectory).deletingLastPathComponent().path
                key = "files:" + ContainerLocation.normalizeCanonicalPath(parentPath)
            }
            if seen.insert(key).inserted {
                targets.append(ResolvedTarget(url: url, kind: kind))
            }
        }
        return targets
    }

    static func targets(in urls: [URL]) -> [URL] {
        var seen = Set<String>()
        return urls.filter { url in
            guard url.isFileURL else { return false }
            let kind = MacViewerModel.fallbackItemKind(for: url)
            let isContainer = kind == .folder || kind == .archive
            let key: String
            if isContainer {
                key = "container:" + ContainerLocation.normalizeCanonicalPath(url.path)
            } else {
                key = "files:" + ContainerLocation.normalizeCanonicalPath(url.deletingLastPathComponent().path)
            }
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
        controller.onBeforePerformClose = { [weak self] in
            self?.clearReopenNotice(on: [$0])
            self?.preparePerformClose($0)
        }
        controller.onBeforeWholeWindowCloses = { [weak self] in
            self?.clearReopenNotice(on: $0)
            self?.giveUpWaitingTabs(of: $0)
        }
        controller.onStaysOpen = { [weak self] in self?.endLaunchIfRestored() }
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
            controller.model.followTopChrome()  // the title bar can be down over the tab, with the pointer at rest (`019` T197)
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
        let generation = reopenGeneration
        reopening = Task { [weak self] in
            await before?.value
            guard let self, self.reopenGeneration == generation else { return }
            await self.reopenNewestClosedTab(generation: generation)
        }
    }

    private func clearReopenNotice(on closingControllers: [ViewerWindowController]) {
        guard let active = activeReopenNotice,
              closingControllers.contains(where: { $0.model === active.model }) else { return }
        activeReopenNotice = nil
        if active.model.archiveOpening?.id == active.openingID {
            active.model.archiveOpening = nil
        }
    }

    private func clearActiveReopenNotice(openingID: UUID) {
        guard let active = activeReopenNotice, active.openingID == openingID else { return }
        activeReopenNotice = nil
        if active.model.archiveOpening?.id == openingID {
            active.model.archiveOpening = nil
        }
    }

    private func reopenNewestClosedTab(generation: UInt64) async {
        guard front.allowsTabCommands, let entry = closedTabs.newestEntry else { return }
        let entryID = entry.id
        let record = entry.record
        let openingID = UUID()
        let name = LogRedactor.sanitize(record.url.lastPathComponent)

        @MainActor
        final class ReopenCancelState {
            var isCancelled = false
            var wake: (() -> Void)?
        }
        let cancelState = ReopenCancelState()

        let noticeTask = Task { @MainActor [weak self] in
            try? await MacViewerModel.openingNoticeClock.sleep(LocationChecks.announcedAfter)
            guard !Task.isCancelled, !cancelState.isCancelled, let self,
                  self.reopenGeneration == generation,
                  let noticeModel = self.front.model,
                  noticeModel.archiveOpening == nil else { return }
            let opening = PlaceOpening(
                id: openingID,
                name: name,
                kind: .search,
                startedAt: MacViewerModel.openingNoticeClock.now(),
                watch: FileWatch(path: FolderChange.path(of: record.url)),
                isNoticeVisible: true,
                isWaitingAnnouncementPending: noticeModel.isTabHidden,
                cancelWait: { [weak self, weak noticeModel] in
                    // Defer by one turn so a direct `window.close()` (which calls `endSession()` synchronously
                    // before `didClose`) is distinguished from clicking Cancel (`027` T021).
                    Task { @MainActor in
                        guard let self, !cancelState.isCancelled,
                              let noticeModel,
                              self.controllers.contains(where: { $0.model === noticeModel }),
                              noticeModel.archiveOpening == nil,
                              !noticeModel.hasOpenPrompt else { return }
                        cancelState.isCancelled = true
                        self.reopenGeneration &+= 1
                        self.clearActiveReopenNotice(openingID: openingID)
                        cancelState.wake?()
                    }
                }
            )
            noticeModel.archiveOpening = opening
            self.activeReopenNotice = (model: noticeModel, openingID: openingID)
            if !noticeModel.isTabHidden, let text = noticeModel.archiveOpeningNotice {
                noticeModel.gallery.announce(text, .low)
            }
        }

        let answer: LocationChecks.Answer? = await withCheckedContinuation { continuation in
            let resolved = Mutex<Bool>(false)
            let finish: @Sendable (LocationChecks.Answer?) -> Void = { value in
                let shouldResume = resolved.withLock { done -> Bool in
                    guard !done else { return false }
                    done = true
                    return true
                }
                if shouldResume { continuation.resume(returning: value) }
            }
            cancelState.wake = { finish(nil) }
            Task { @MainActor [weak self] in
                guard let self else { finish(nil); return }
                let result = await self.context.locations.answer(
                    for: record,
                    connectsVolume: true,
                    within: LocationChecks.shownLimit
                )
                finish(result)
            }
        }

        noticeTask.cancel()
        clearActiveReopenNotice(openingID: openingID)

        guard let answer, !cancelState.isCancelled, reopenGeneration == generation else {
            return
        }

        switch answer {
        case .available(let place):
            // A prompt may have opened meanwhile.
            guard front.allowsTabCommands else { return }
            closedTabs.remove(id: entryID)
            openTab(place)
        case .missing(let reason, _):
            closedTabs.remove(id: entryID)
            if reason == .noAnswer { closedTabs.keepAsOldest(record) }
            let model = front.model ?? openWindow()
            model.gallery.post(.closedTabUnavailable, .key(reason.textKey, name: name))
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
            if !controllers.isEmpty { endLaunchIfRestored() }
        }
        guard front.model === controller.model else { return }
        // AppKit makes the next window key a moment later; menus must not describe a closed one.
        let next = NSApp?.orderedWindows.lazy.compactMap { window in self.controllers.first { $0.window === window } }.first
        setFront((next ?? controllers.last)?.model)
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
