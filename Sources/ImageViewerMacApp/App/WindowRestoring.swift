import AppKit
import Combine
import ImageViewerCore

/// Background tabs from a restored run waiting to be created asynchronously after the front image renders (`019` T178).
struct DeferredTabRestore {
    struct PendingTab {
        let host: ViewerWindowController
        let front: Int
        let index: Int
        let place: ClosedTabRecord
    }

    var remaining: [PendingTab]
    var surfaceObserver: AnyCancellable?
    var fallbackTask: Task<Void, Never>?
    var dripTask: Task<Void, Never>?
}

/// The windows and tabs of the last run while their locations are checked (`019` data-model §3).
struct RestoringWindows {
    struct Window {
        let frontTab: Int
        /// As they were saved, before anybody knows whether they can be opened.
        let places: [ClosedTabRecord]
        var answers: [LocationChecks.Answer?]
        var host: (controller: ViewerWindowController, tab: Int)?

        /// The tab to show and what is known about it: the saved front tab, or the nearest one that is not gone. It
        /// waits for no other location. `nil` while that is open, or when no tab is left.
        func front(isFinal: Bool) -> Int? {
            for index in Array((0...frontTab).reversed()) + Array((frontTab + 1)..<max(places.count, frontTab + 1)) {
                switch answers[index] {
                case .available: return index
                case .missing(.noAnswer, _): return index
                case .missing: continue
                case nil: return isFinal ? index : nil
                }
            }
            return nil
        }

        /// The tab at `index`, or `nil` when it cannot be opened. Without an answer it stays as it was saved.
        func place(_ index: Int) -> (place: ClosedTabRecord, isKnown: Bool)? {
            switch answers[index] {
            case .available(let place): (place, true)
            case .missing(.noAnswer, _), nil: (places[index], false)
            case .missing: nil
            }
        }
    }

    /// The front window first.
    var windows: [Window]
    /// Where all locations answer at once, all windows open in one step and in their order.
    var isInFirstStep = true
    var areAllAnswered: Bool { windows.allSatisfy { $0.answers.allSatisfy { $0 != nil } } }
}

/// Saves the open windows and tabs at a normal quit and opens them at the next start (`019` FR-008a, R9,
/// contract C6).
extension WindowCoordinator {
    /// The end of the launch. Items from Finder may already have been opened.
    func finishLaunching() {
        hasLaunched = true
        restoreSavedWindows()
        endLaunchIfRestored()
    }

    private func endLaunchIfRestored() {
        guard hasLaunched, restoring == nil else { return }
        openEmptyWindowIfNeeded()
        guard pendingDeferredTabs == nil else { return }
        guard notRestoredCount > 0, let model = front.model else { return }
        model.gallery.post(.tabsNotRestored, .tabsNotRestored(notRestoredCount))
        notRestoredCount = 0
    }

    // MARK: Saving

    func saveWindows() {
        guard let store = context.savedWindows else { return }
        guard context.settings.settings.restoreWindowsAndTabs else {
            try? store.erase()
            return
        }
        placeRestored(isFinal: true)  // a quit right after the start
        flushDeferredTabsSynchronously()
        var grants: [Data] = []
        var known: [String: Int] = [:]
        // Nothing here may ask a volume on the main actor: one that does not answer would hold the end of the app (T173).
        func place(_ controller: ViewerWindowController) -> ClosedTabRecord? { controller.model.place(canonicalize: { $0 }) }
        func base(_ place: ClosedTabRecord) -> URL { (place.grant as? TabAccess).flatMap { $0.root ?? $0.grant?.url } ?? place.url }
        let folders = context.locations.savedFolders(of: controllers.compactMap(place).filter { ($0.grant as? TabAccess)?.stored == nil }.map { (base($0), $0) })
        /// The place of the bookmark for `folder`, or `-1`, which counts as not saved.
        func grantIndex(_ folder: URL) -> Int {
            if let index = known[folder.path] { return index }
            var index = -1
            if let bookmark = folders[folder.path]?.bookmark {
                index = grants.count
                grants.append(bookmark)
            }
            known[folder.path] = index
            return index
        }
        func saved(_ controller: ViewerWindowController) -> SavedWindowList.Tab? {
            guard let place = place(controller) else { return nil }
            let access = place.grant as? TabAccess
            if var tab = access?.stored?.tab, let bookmark = access?.stored?.bookmark {
                // Nobody knows whether it exists, and asking could take any time.
                tab.grantIndex = grants.firstIndex(of: bookmark) ?? grants.count
                if tab.grantIndex == grants.count { grants.append(bookmark) }
                return tab
            }
            let base = base(place)
            guard let folder = folders[base.path] else { return nil }
            let (path, basePath) = (folder.items[place.url.path] ?? place.url.path, folder.path)
            let relative = path == basePath ? "" : path.hasPrefix(basePath + "/") ? String(path.dropFirst(basePath.count + 1)) : nil
            return .init(grantIndex: relative == nil ? -1 : grantIndex(base), relativePath: relative ?? "", kind: place.kind,
                         currentItemID: place.currentItemID, viewMode: place.viewMode)
        }
        let windows = groupsFromFront.compactMap { group -> SavedWindowList.Window? in
            // An empty tab has nothing to return to.
            let tabs = group.compactMap { controller in saved(controller).map { (controller, $0) } }
            guard !tabs.isEmpty else { return nil }
            let selected = group.firstIndex { $0.window.tabGroup?.selectedWindow === $0.window } ?? 0
            let before = group.prefix(selected + 1).filter { controller in tabs.contains { $0.0 === controller } }.count
            return .init(frontTab: max(0, before - 1), tabs: tabs.map(\.1))
        }
        try? store.save(.fitting(windows: windows, grants: grants))
    }

    /// The windows as they lie on the screen, the front one first.
    private var groupsFromFront: [[ViewerWindowController]] {
        let order = NSApp?.orderedWindows ?? []
        func depth(_ group: [ViewerWindowController]) -> Int {
            order.firstIndex { window in group.contains { $0.window === window } } ?? .max
        }
        let groups = tabGroups
        return Array(groups.prefix(1)) + groups.dropFirst().sorted { depth($0) < depth($1) }
    }

    // MARK: Restoring

    /// How long the windows wait for each other, so that they open in the usual order where all locations answer.
    private static let firstStep = Duration.milliseconds(30)

    /// Opens what the last normal quit left, once. The list is emptied first, so that a file that crashes
    /// the app is not opened again. If that fails, nothing is restored. All locations are checked side by side, and
    /// no volume is connected for it.
    func restoreSavedWindows() {
        guard !hasRestored else { return }
        hasRestored = true
        guard context.settings.settings.restoreWindowsAndTabs, let store = context.savedWindows else { return }
        let list = store.load()
        guard (try? store.erase()) != nil else { return }
        notRestoredCount = list.omittedCount
        guard list.tabCount > 0 else { return }
        let names = list.grants.map { MacBookmarkStore.expectedURL(of: $0) ?? URL(fileURLWithPath: "/-") }
        restoring = RestoringWindows(windows: list.windows.map { window in
            let places = window.tabs.map { tab in
                ClosedTabRecord(url: SavedWindowList.expectedURL(tab, root: names[tab.grantIndex]) ?? names[tab.grantIndex], kind: tab.kind,
                                currentItemID: tab.currentItemID, viewMode: tab.viewMode,
                                grant: TabAccess(grant: nil, root: nil, stored: StoredTab(bookmark: list.grants[tab.grantIndex], tab: tab)))
            }
            return .init(frontTab: window.frontTab, places: places, answers: places.map { _ in nil })
        })
        let folders = list.grants.map { _ in SharedFolder() }
        for (index, window) in list.windows.enumerated() {
            for (position, tab) in window.tabs.enumerated() {
                guard SavedWindowList.expectedURL(tab, root: names[tab.grantIndex]) != nil else {
                    restoring?.windows[index].answers[position] = .missing(.notFound, nearestParent: nil)  // not from this app
                    continue
                }
                guard let place = restoring?.windows[index].places[position] else { continue }
                context.locations.check(place, connectsVolume: false, folder: folders[tab.grantIndex]) { [weak self] answer in
                    guard let self, restoring != nil else { return }
                    restoring?.windows[index].answers[position] = answer
                    placeRestored()
                }
            }
        }
        placeRestored()
        Task {
            try? await Task.sleep(for: Self.firstStep)
            restoring?.isInFirstStep = false
            placeRestored()
            try? await Task.sleep(for: LocationChecks.startLimit - Self.firstStep)
            placeRestored(isFinal: true)
        }
    }

    /// Opens the windows whose front tab is known, and all other tabs as soon as every location has answered or the
    /// time is up.
    private func placeRestored(isFinal: Bool = false) {
        guard var current = restoring else { return }
        let isFinal = isFinal || current.areAllAnswered
        guard isFinal || !current.isInFirstStep else { return }
        current.isInFirstStep = false
        restoring = current
        // The front window comes last and stays in front.
        for index in current.windows.indices.reversed() where current.windows[index].host == nil {
            let window = current.windows[index]
            guard let front = window.front(isFinal: isFinal), let shown = window.place(front) else { continue }
            let model = openWindow(behind: neighbor(ofWindow: index, in: current))
            model.madeFor = shown.place
            if shown.isKnown { model.showPlace(shown.place) } else { model.openMadeForPlace() }
            guard let host = controllers.last else { continue }
            current.windows[index].host = (host, front)
            restoring = current
        }
        if isFinal {
            restoring = nil
            deferTabs(for: current.windows)
        }
        updateVisibility()
        let opens = waitingOpens
        waitingOpens = []
        for urls in opens { open(urls) }
        endLaunchIfRestored()
    }

    /// Synchronously creates any background tabs still waiting to be restored, canceling pending observers and tasks.
    func flushDeferredTabsSynchronously() {
        guard let pending = pendingDeferredTabs else { return }
        pendingDeferredTabs = nil
        pending.surfaceObserver?.cancel()
        pending.fallbackTask?.cancel()
        pending.dripTask?.cancel()
        for item in pending.remaining { addDeferredTab(item) }
    }

    private func deferTabs(for windows: [RestoringWindows.Window]) {
        var remaining: [DeferredTabRestore.PendingTab] = []
        for window in windows {
            let tabs = window.places.indices.compactMap { index in window.place(index).map { (index, $0.place) } }
            notRestoredCount = SavedWindowList.omitted(notRestoredCount, and: window.places.count - tabs.count)
            guard let (host, front) = window.host else { continue }
            guard controllers.contains(where: { $0 === host }) else {
                // The user has closed the window meanwhile.
                for (index, tab) in tabs where index != front { rememberClosed(tab) }
                continue
            }
            for (index, tab) in tabs where index < front {
                remaining.append(.init(host: host, front: front, index: index, place: tab))
            }
            for (index, tab) in tabs.reversed() where index > front {
                remaining.append(.init(host: host, front: front, index: index, place: tab))
            }
        }
        guard !remaining.isEmpty else { return }
        pendingDeferredTabs = DeferredTabRestore(remaining: remaining)
        let model = front.model
        let shouldStartNow = model?.currentSurface != nil
            || model?.viewMode != .singleImage
            || (model?.madeFor == nil && model?.session.entries.isEmpty == true)
        if shouldStartNow {
            startDeferredTabDrip()
            return
        }
        pendingDeferredTabs?.surfaceObserver = model?.$currentSurface
            .first { $0 != nil }
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.startDeferredTabDrip()
                }
            }
        pendingDeferredTabs?.fallbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.startDeferredTabDrip()
        }
    }

    private func startDeferredTabDrip() {
        guard pendingDeferredTabs != nil, pendingDeferredTabs?.dripTask == nil else { return }
        pendingDeferredTabs?.surfaceObserver?.cancel()
        pendingDeferredTabs?.surfaceObserver = nil
        pendingDeferredTabs?.fallbackTask?.cancel()
        pendingDeferredTabs?.fallbackTask = nil
        pendingDeferredTabs?.dripTask = Task { @MainActor [weak self] in
            await Task.yield()
            while let self, !Task.isCancelled, var state = self.pendingDeferredTabs, !state.remaining.isEmpty {
                let next = state.remaining.removeFirst()
                self.pendingDeferredTabs = state
                self.addDeferredTab(next)
                await Task.yield()
            }
            if self?.pendingDeferredTabs?.remaining.isEmpty == true {
                self?.pendingDeferredTabs = nil
                self?.endLaunchIfRestored()
            }
        }
    }

    private func addDeferredTab(_ item: DeferredTabRestore.PendingTab) {
        guard controllers.contains(where: { $0 === item.host }) else {
            // The user has closed the window meanwhile.
            rememberClosed(item.place)
            return
        }
        let ordering: NSWindow.OrderingMode = item.index < item.front ? .below : .above
        _ = addTab(item.place, behind: item.host, ordered: ordering)
    }

    /// The window that a late one belongs behind: the restored one before it, or what the user has opened meanwhile.
    /// `nil` when it belongs in front.
    private func neighbor(ofWindow index: Int, in restoring: RestoringWindows) -> ViewerWindowController? {
        let hosts = restoring.windows.map { $0.host?.controller }
        if let before = hosts.prefix(index).compactMap({ $0 }).last { return before }
        return controllers.last { controller in !hosts.contains { $0 === controller } }
    }
}
