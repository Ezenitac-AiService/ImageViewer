import AppKit
import Combine
import ImageViewerCore

/// Background tabs and non-front windows from a restored run waiting to be created asynchronously after the front
/// image renders (`019` T178, T181, T182).
struct DeferredTabRestore {
    struct PendingWindow {
        let windowID: UUID
        let front: Int
        let place: ClosedTabRecord
        let isKnown: Bool
        let isMultiTab: Bool
        let behindWindowIDs: [UUID]
    }

    struct PendingTab {
        let windowID: UUID
        let front: Int
        let index: Int
        let place: ClosedTabRecord
    }

    enum PendingItem {
        case window(PendingWindow)
        case tab(PendingTab)

        var windowID: UUID {
            switch self {
            case .window(let window): window.windowID
            case .tab(let tab): tab.windowID
            }
        }
    }

    struct RestoredWindowState {
        var placed: [(index: Int, controller: ViewerWindowController)]
    }

    var windows: [UUID: RestoredWindowState]
    var remaining: [PendingItem]
    var didPreShowTabBar = false
    var surfaceObserver: AnyCancellable?
    var fallbackTask: Task<Void, Never>?
    var dripTask: Task<Void, Never>?
}

/// The windows and tabs of the last run while their locations are checked (`019` data-model §3).
struct RestoringWindows {
    struct Window {
        let id = UUID()
        let frontTab: Int
        /// As they were saved, before anybody knows whether they can be opened.
        let places: [ClosedTabRecord]
        var answers: [LocationChecks.Answer?]
        var host: (controller: ViewerWindowController, tab: Int)?
        /// Tabs promoted before `deferTabs(for:)` ran (e.g. `⌘W` during location checks).
        var earlyPlaced: [(index: Int, controller: ViewerWindowController)] = []
        /// Indices closed before `deferTabs(for:)` ran so they are neither resurrected nor duplicated in `closedTabs`.
        var closedIndices: Set<Int> = []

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
    /// Whether `toggleTabBar(nil)` was called before the first image rendered (`019` T182).
    var didPreShowTabBar = false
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

    /// The notice waits until no window is about to close, or it could go to that one (`T188`). `didClose` asks again.
    func endLaunchIfRestored() {
        guard hasLaunched, restoring == nil else { return }
        openEmptyWindowIfNeeded()
        guard pendingDeferredTabs == nil else { return }
        guard notRestoredCount > 0, !controllers.contains(where: \.isAboutToClose), let model = front.model else { return }
        model.gallery.post(.tabsNotRestored, .tabsNotRestored(notRestoredCount))
        notRestoredCount = 0
    }

    // MARK: Saving

    /// Switches off window callbacks and hides all viewer windows before any folder check runs (`027` T058, R6).
    func hideWindowsForQuit() {
        for controller in controllers {
            controller.disableCallbacks()
        }
        for controller in controllers {
            controller.window.orderOut(nil)
        }
    }

    func saveWindows(beforeQueryingFolders: (@MainActor () -> Void)? = nil) {
        guard let store = context.savedWindows else {
            beforeQueryingFolders?()
            return
        }
        guard context.settings.settings.restoreWindowsAndTabs else {
            beforeQueryingFolders?()
            try? store.erase()
            return
        }
        placeRestored(isFinal: true)  // a quit right after the start
        flushDeferredTabsSynchronously()
        // Record tab groups, selected tabs, and open places before hiding windows changes AppKit ordering (`027` T058).
        let orderedGroups = groupsFromFront.map { group -> (tabs: [ViewerWindowController], selected: Int) in
            let selected = group.firstIndex { $0.window.tabGroup?.selectedWindow === $0.window } ?? 0
            return (group, selected)
        }
        var grants: [Data] = []
        var known: [String: Int] = [:]
        // Nothing here may ask a volume on the main actor: one that does not answer would hold the end of the app (T173).
        func place(_ controller: ViewerWindowController) -> ClosedTabRecord? { controller.model.place(canonicalize: { $0 }) }
        func base(_ place: ClosedTabRecord) -> URL { (place.grant as? TabAccess).flatMap { $0.root ?? $0.grant?.url } ?? place.url }
        let openPlaces = controllers.compactMap(place).filter { ($0.grant as? TabAccess)?.stored == nil }.map { (base($0), $0) }
        beforeQueryingFolders?()
        let folders = context.locations.savedFolders(of: openPlaces)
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
        let windows = orderedGroups.compactMap { entry -> SavedWindowList.Window? in
            // An empty tab has nothing to return to.
            let tabs = entry.tabs.compactMap { controller in saved(controller).map { (controller, $0) } }
            guard !tabs.isEmpty else { return nil }
            let before = entry.tabs.prefix(entry.selected + 1).filter { controller in tabs.contains { $0.0 === controller } }.count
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
        let names = list.grants.map { MacBookmarkStore.expectedURL(of: $0) ?? URL(fileURLWithPath: "/-", isDirectory: true) }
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
        // Open only the frontmost ready window synchronously so a single main-actor turn creates at most one
        // `NSHostingView` (`<= 100 ms`). Remaining windows and background tabs are created one per yield.
        if !current.windows.contains(where: { $0.host != nil }) {
            for index in current.windows.indices {
                let window = current.windows[index]
                guard let front = window.front(isFinal: isFinal), let shown = window.place(front) else { continue }
                let model = openWindow(behind: neighbor(ofWindow: index, in: current))
                guard let host = controllers.last else { continue }
                let isMultiTab = window.places.indices.filter({ window.place($0) != nil }).count >= 2
                if allowsTabs, isMultiTab, !current.didPreShowTabBar, host.window.tabGroup?.isTabBarVisible == false {
                    host.window.toggleTabBar(nil)
                    current.didPreShowTabBar = true
                }
                model.madeFor = shown.place
                if shown.isKnown { model.showPlace(shown.place) } else { model.openMadeForPlace() }
                current.windows[index].host = (host, front)
                restoring = current
                break
            }
        }
        if isFinal {
            let didPreShowTabBar = current.didPreShowTabBar
            restoring = nil
            deferTabs(for: current.windows, didPreShowTabBar: didPreShowTabBar)
        }
        updateVisibility()
        let opens = waitingOpens
        waitingOpens = []
        for urls in opens { open(urls) }
        endLaunchIfRestored()
    }

    /// Synchronously creates any background tabs and non-front windows still waiting to be restored, canceling
    /// pending observers and tasks.
    func flushDeferredTabsSynchronously() {
        guard var pending = pendingDeferredTabs else { return }
        pendingDeferredTabs = nil
        pending.surfaceObserver?.cancel()
        pending.fallbackTask?.cancel()
        pending.dripTask?.cancel()
        for item in pending.remaining {
            let controller = addDeferredItem(item, into: &pending.windows, didPreShowTabBar: &pending.didPreShowTabBar)
            if pending.didPreShowTabBar, let controller, (controller.window.tabGroup?.windows.count ?? 0) >= 2 {
                (controller.window.tabGroup?.selectedWindow ?? controller.window).toggleTabBar(nil)
                pending.didPreShowTabBar = false
            }
        }
        resetPreShownTabBarIfNeeded(pending.didPreShowTabBar)
    }

    /// Clears AppKit's process-wide `NSWindowTabbingShoudShowTabBarKey-viewer` flag if we toggled it on during restore.
    private func resetPreShownTabBarIfNeeded(_ didPreShowTabBar: Bool) {
        guard didPreShowTabBar else { return }
        if let multiHost = controllers.first(where: { ($0.window.tabGroup?.windows.count ?? 0) >= 2 }) {
            (multiHost.window.tabGroup?.selectedWindow ?? multiHost.window).toggleTabBar(nil)
        } else if let visibleHost = controllers.first(where: { $0.window.tabGroup?.isTabBarVisible == true }) {
            (visibleHost.window.tabGroup?.selectedWindow ?? visibleHost.window).toggleTabBar(nil)
        }
    }

    /// For `⌘W` / `performClose` when only 1 tab is currently placed for a restored window that still has pending
    /// deferred tabs, promotes 1 pending tab into the window's tab group before closing so the remaining tabs survive.
    func preparePerformClose(_ controller: ViewerWindowController) {
        guard (controller.window.tabGroup?.windows.count ?? 1) <= 1 else { return }
        if var pending = pendingDeferredTabs,
            let windowID = pending.windows.first(where: { $0.value.placed.contains { $0.controller === controller } })?.key,
            let nextIndex = pending.remaining.enumerated()
                .compactMap({ offset, item -> (offset: Int, distance: Int)? in
                    guard case .tab(let tab) = item, tab.windowID == windowID else { return nil }
                    return (offset, abs(tab.index - tab.front))
                })
                .min(by: { $0.distance < $1.distance })?.offset,
            case .tab(let item) = pending.remaining[nextIndex]
        {
            pending.remaining.remove(at: nextIndex)
            let promoted = addDeferredTab(item, into: &pending.windows)
            if pending.didPreShowTabBar, let promoted, (promoted.window.tabGroup?.windows.count ?? 0) >= 2 {
                (promoted.window.tabGroup?.selectedWindow ?? promoted.window).toggleTabBar(nil)
                pending.didPreShowTabBar = false
            }
            if pending.remaining.isEmpty {
                pending.surfaceObserver?.cancel()
                pending.fallbackTask?.cancel()
                pending.dripTask?.cancel()
                resetPreShownTabBarIfNeeded(pending.didPreShowTabBar)
                pendingDeferredTabs = nil
            } else {
                pendingDeferredTabs = pending
            }
            return
        }
        guard var current = restoring,
            let wIndex = current.windows.firstIndex(where: {
                $0.host?.controller === controller || $0.earlyPlaced.contains { $0.controller === controller }
            }),
            let front = current.windows[wIndex].host?.tab
        else { return }
        let window = current.windows[wIndex]
        let alreadyHandled = Set([front] + window.earlyPlaced.map(\.index)).union(window.closedIndices)
        guard let nextTab = window.places.indices
            .filter({ !alreadyHandled.contains($0) && window.place($0) != nil })
            .min(by: { abs($0 - front) < abs($1 - front) }),
            let shown = window.place(nextTab)
        else { return }
        let live = ([(index: front, controller: controller)] + window.earlyPlaced)
            .filter { entry in controllers.contains { $0 === entry.controller } }
        guard let anchor = Self.deferredTabAnchor(for: nextTab, in: live) else { return }
        let promoted = addTab(shown.place, behind: anchor.controller, ordered: anchor.ordering)
        current.windows[wIndex].earlyPlaced.append((index: nextTab, controller: promoted))
        restoring = current
    }

    /// When the last open viewer window is closing while other restored windows are still waiting (either in
    /// `pendingDeferredTabs` or `restoring`), open the next waiting window before removing the closing one so
    /// `controllers` never drops to `0` (`019` T187).
    func promoteNextWaitingWindowIfLastOpen(closing controller: ViewerWindowController) {
        guard controllers.count == 1, controllers[0] === controller else { return }
        if var pending = pendingDeferredTabs,
            let nextIndex = pending.remaining.firstIndex(where: {
                if case .window = $0 { return true }
                return false
            })
        {
            let next = pending.remaining.remove(at: nextIndex)
            let promoted = addDeferredItem(next, into: &pending.windows, didPreShowTabBar: &pending.didPreShowTabBar)
            if pending.didPreShowTabBar, let promoted, (promoted.window.tabGroup?.windows.count ?? 0) >= 2 {
                (promoted.window.tabGroup?.selectedWindow ?? promoted.window).toggleTabBar(nil)
                pending.didPreShowTabBar = false
            }
            if pending.remaining.isEmpty {
                pending.surfaceObserver?.cancel()
                pending.fallbackTask?.cancel()
                pending.dripTask?.cancel()
                resetPreShownTabBarIfNeeded(pending.didPreShowTabBar)
                pendingDeferredTabs = nil
            } else {
                pendingDeferredTabs = pending
            }
            return
        }
        guard var current = restoring,
            let index = current.windows.firstIndex(where: { $0.host == nil && $0.front(isFinal: true) != nil }),
            let front = current.windows[index].front(isFinal: true),
            let shown = current.windows[index].place(front)
        else { return }
        let model = openWindow(behind: nil)
        guard let host = controllers.last else { return }
        let isMultiTab = current.windows[index].places.indices.filter({ current.windows[index].place($0) != nil }).count >= 2
        if allowsTabs, isMultiTab, !current.didPreShowTabBar, host.window.tabGroup?.isTabBarVisible == false {
            host.window.toggleTabBar(nil)
            current.didPreShowTabBar = true
        }
        model.madeFor = shown.place
        if shown.isKnown { model.showPlace(shown.place) } else { model.openMadeForPlace() }
        current.windows[index].host = (host, front)
        restoring = current
    }

    /// A window closes with all its tabs: those still to come go to the closed tabs before the open ones, so that the
    /// front tab is reopened first (`019` T188). While another tab of the restored window is open elsewhere, because one
    /// of them was dragged out, they still come there.
    func giveUpWaitingTabs(of tabs: [ViewerWindowController]) {
        func areAllClosing(_ placed: [ViewerWindowController]) -> Bool {
            let open = placed.filter { entry in controllers.contains { $0 === entry } }
            return !open.isEmpty && open.allSatisfy { entry in tabs.contains { $0 === entry } }
        }
        if let pending = pendingDeferredTabs {
            let ids = pending.windows.filter { areAllClosing($0.value.placed.map(\.controller)) }.keys
            giveUpDeferredItems { ids.contains($0.windowID) }
        }
        guard var current = restoring else { return }
        for index in current.windows.indices {
            let window = current.windows[index]
            let open = window.earlyPlaced + (window.host.map { [(index: $0.tab, controller: $0.controller)] } ?? [])
            guard areAllClosing(open.map(\.controller)) else { continue }
            let handled = window.closedIndices.union(open.map(\.index))
            for tab in window.places.indices.reversed() where !handled.contains(tab) {
                guard let place = window.place(tab)?.place else { continue }
                rememberClosed(place)
                current.windows[index].closedIndices.insert(tab)
            }
        }
        restoring = current
    }

    /// All windows close: everything still to come goes to the closed tabs (`019` T188).
    func giveUpAllWaiting() {
        placeRestored(isFinal: true)
        giveUpDeferredItems { _ in true }
    }

    private func giveUpDeferredItems(where isGivenUp: (DeferredTabRestore.PendingItem) -> Bool) {
        guard var pending = pendingDeferredTabs else { return }
        // The last pushed is reopened first: the front window before the others, in each its front tab, then from the left.
        var tabs: [DeferredTabRestore.PendingTab] = []
        var fronts: [DeferredTabRestore.PendingWindow] = []
        for item in pending.remaining where isGivenUp(item) {
            switch item {
            case .window(let window): fronts.append(window)
            case .tab(let tab): tabs.append(tab)
            }
        }
        tabs.sort { $0.index > $1.index }
        for front in fronts.reversed() {
            for tab in tabs where tab.windowID == front.windowID { rememberClosed(tab.place) }
            rememberClosed(front.place)
        }
        for tab in tabs where !fronts.contains(where: { $0.windowID == tab.windowID }) { rememberClosed(tab.place) }
        pending.remaining.removeAll(where: isGivenUp)
        guard pending.remaining.isEmpty else {
            pendingDeferredTabs = pending
            return
        }
        pending.surfaceObserver?.cancel()
        pending.fallbackTask?.cancel()
        pending.dripTask?.cancel()
        resetPreShownTabBarIfNeeded(pending.didPreShowTabBar)
        pendingDeferredTabs = nil
    }

    /// Removes a closed controller from deferred-restore tracking; only remembers pending deferred tabs as closed when
    /// the last open tab of that restored window closes.
    func removeClosedControllerFromDeferredRestore(_ controller: ViewerWindowController) {
        if var pending = pendingDeferredTabs {
            var affected: [UUID] = []
            for (windowID, var state) in pending.windows {
                let before = state.placed.count
                state.placed.removeAll { $0.controller === controller }
                if state.placed.count != before {
                    pending.windows[windowID] = state
                    affected.append(windowID)
                }
            }
            for windowID in affected where pending.windows[windowID]?.placed.isEmpty == true {
                pending.windows.removeValue(forKey: windowID)
                let orphaned = pending.remaining.filter { $0.windowID == windowID }
                pending.remaining.removeAll { $0.windowID == windowID }
                for item in orphaned {
                    if case .tab(let tab) = item { rememberClosed(tab.place) }
                }
            }
            if !affected.isEmpty {
                if pending.remaining.isEmpty {
                    pending.surfaceObserver?.cancel()
                    pending.fallbackTask?.cancel()
                    pending.dripTask?.cancel()
                    resetPreShownTabBarIfNeeded(pending.didPreShowTabBar)
                    pendingDeferredTabs = nil
                } else {
                    pendingDeferredTabs = pending
                }
            }
        }
        if var current = restoring {
            var changed = false
            for index in current.windows.indices {
                if let host = current.windows[index].host, host.controller === controller {
                    current.windows[index].closedIndices.insert(host.tab)
                    changed = true
                }
                for entry in current.windows[index].earlyPlaced where entry.controller === controller {
                    current.windows[index].closedIndices.insert(entry.index)
                    changed = true
                }
                let before = current.windows[index].earlyPlaced.count
                current.windows[index].earlyPlaced.removeAll { $0.controller === controller }
                if current.windows[index].earlyPlaced.count != before { changed = true }
            }
            // The last restored window takes the tab bar with it that was shown for it, or macOS keeps it on for every
            // later window, also after the next start.
            let isAnyOpen = current.windows.contains { window in
                let placed = window.earlyPlaced.map(\.controller) + (window.host.map { [$0.controller] } ?? [])
                return placed.contains { entry in entry !== controller && controllers.contains { $0 === entry } }
            }
            if changed, current.didPreShowTabBar, !isAnyOpen {
                resetPreShownTabBarIfNeeded(true)
                current.didPreShowTabBar = false
            }
            if changed { restoring = current }
        }
    }

    private func deferTabs(for windows: [RestoringWindows.Window], didPreShowTabBar: Bool = false) {
        var remainingWindows: [DeferredTabRestore.PendingItem] = []
        var remainingTabs: [DeferredTabRestore.PendingItem] = []
        var windowStates: [UUID: DeferredTabRestore.RestoredWindowState] = [:]
        var anyMultiTabHost: ViewerWindowController?
        var anySingleTabHost: ViewerWindowController?
        var previousWindowIDs: [UUID] = []
        for window in windows {
            let tabs = window.places.indices.compactMap { index in window.place(index).map { (index, $0.place) } }
            notRestoredCount = SavedWindowList.omitted(notRestoredCount, and: window.places.indices.filter { window.place($0) == nil && !window.closedIndices.contains($0) }.count)
            guard let front = window.host?.tab ?? window.front(isFinal: true) else { continue }
            guard let shownFront = window.place(front) else { continue }
            let placed: [(index: Int, controller: ViewerWindowController)]
            let placedIndices: Set<Int>
            if let host = window.host?.controller {
                placed = ([(index: front, controller: host)] + window.earlyPlaced)
                    .filter { entry in controllers.contains { $0 === entry.controller } }
                if tabs.count >= 2 { anyMultiTabHost = anyMultiTabHost ?? host } else { anySingleTabHost = anySingleTabHost ?? host }
                placedIndices = Set(placed.map(\.index)).union(window.closedIndices)
                guard !placed.isEmpty else {
                    // The user has closed the whole window meanwhile.
                    for (index, tab) in tabs where !placedIndices.contains(index) && index != front { rememberClosed(tab) }
                    continue
                }
            } else {
                // Non-front window deferred from `placeRestored` to stay within the `100 ms` main-actor limit.
                remainingWindows.append(.window(.init(
                    windowID: window.id,
                    front: front,
                    place: shownFront.place,
                    isKnown: shownFront.isKnown,
                    isMultiTab: tabs.count >= 2,
                    behindWindowIDs: previousWindowIDs
                )))
                placed = []
                placedIndices = Set([front]).union(window.closedIndices)
            }
            var hasPending = false
            for (index, tab) in tabs where index < front && !placedIndices.contains(index) {
                remainingTabs.append(.tab(.init(windowID: window.id, front: front, index: index, place: tab)))
                hasPending = true
            }
            for (index, tab) in tabs.reversed() where index > front && !placedIndices.contains(index) {
                remainingTabs.append(.tab(.init(windowID: window.id, front: front, index: index, place: tab)))
                hasPending = true
            }
            if hasPending || window.host == nil || windows.contains(where: { $0.host == nil }) {
                windowStates[window.id] = .init(placed: placed)
            }
            previousWindowIDs.append(window.id)
        }
        let remaining = remainingWindows + remainingTabs
        guard !remaining.isEmpty else {
            // AppKit remembers `toggleTabBar(nil)` process-wide; restore it once no pending deferred tab remains.
            if didPreShowTabBar, let host = anyMultiTabHost ?? anySingleTabHost ?? controllers.first {
                let hasMultiple = (host.window.tabGroup?.windows.count ?? 0) >= 2
                if hasMultiple || host.window.tabGroup?.isTabBarVisible == true {
                    host.window.toggleTabBar(nil)
                }
            }
            return
        }
        pendingDeferredTabs = DeferredTabRestore(windows: windowStates, remaining: remaining, didPreShowTabBar: didPreShowTabBar)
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
                let controller = self.addDeferredItem(next, into: &state.windows, didPreShowTabBar: &state.didPreShowTabBar)
                if state.didPreShowTabBar, let controller, (controller.window.tabGroup?.windows.count ?? 0) >= 2 {
                    (controller.window.tabGroup?.selectedWindow ?? controller.window).toggleTabBar(nil)
                    state.didPreShowTabBar = false
                }
                self.pendingDeferredTabs = state
                await Task.yield()
            }
            if self?.pendingDeferredTabs?.remaining.isEmpty == true {
                let didPreShowTabBar = self?.pendingDeferredTabs?.didPreShowTabBar ?? false
                self?.resetPreShownTabBarIfNeeded(didPreShowTabBar)
                self?.pendingDeferredTabs = nil
                self?.endLaunchIfRestored()
            }
        }
    }

    @discardableResult
    private func addDeferredItem(
        _ item: DeferredTabRestore.PendingItem,
        into windows: inout [UUID: DeferredTabRestore.RestoredWindowState],
        didPreShowTabBar: inout Bool
    ) -> ViewerWindowController? {
        switch item {
        case .window(let pending):
            var earlierNeighbor: ViewerWindowController?
            for windowID in pending.behindWindowIDs.reversed() {
                if let candidate = windows[windowID]?.placed.first?.controller,
                    controllers.contains(where: { $0 === candidate })
                {
                    earlierNeighbor = candidate
                    break
                }
            }
            let neighbor = earlierNeighbor ?? controllers.last { controller in
                !isRestoredController(controller, in: windows)
            }
            let model = openWindow(behind: neighbor)
            guard let host = controllers.last else { return nil }
            if allowsTabs, pending.isMultiTab, !didPreShowTabBar, host.window.tabGroup?.isTabBarVisible == false {
                host.window.toggleTabBar(nil)
                didPreShowTabBar = true
            } else if allowsTabs, !pending.isMultiTab, didPreShowTabBar, host.window.tabGroup?.isTabBarVisible == true {
                host.window.toggleTabBar(nil)
                didPreShowTabBar = false
            }
            model.madeFor = pending.place
            if pending.isKnown { model.showPlace(pending.place) } else { model.openMadeForPlace() }
            windows[pending.windowID] = .init(placed: [(index: pending.front, controller: host)])
            return host
        case .tab(let tab):
            return addDeferredTab(tab, into: &windows)
        }
    }

    @discardableResult
    private func addDeferredTab(
        _ item: DeferredTabRestore.PendingTab,
        into windows: inout [UUID: DeferredTabRestore.RestoredWindowState]
    ) -> ViewerWindowController? {
        let live = (windows[item.windowID]?.placed ?? []).filter { entry in controllers.contains { $0 === entry.controller } }
        guard let anchor = Self.deferredTabAnchor(for: item.index, in: live) else {
            // The user has closed the whole window meanwhile.
            windows.removeValue(forKey: item.windowID)
            rememberClosed(item.place)
            return nil
        }
        let controller = addTab(item.place, behind: anchor.controller, ordered: anchor.ordering)
        windows[item.windowID]?.placed = live + [(index: item.index, controller: controller)]
        return controller
    }

    private static func deferredTabAnchor(
        for index: Int,
        in placed: [(index: Int, controller: ViewerWindowController)]
    ) -> (controller: ViewerWindowController, ordering: NSWindow.OrderingMode)? {
        if let before = placed.filter({ $0.index < index }).max(by: { $0.index < $1.index }) {
            return (before.controller, .above)
        }
        if let after = placed.filter({ $0.index > index }).min(by: { $0.index < $1.index }) {
            return (after.controller, .below)
        }
        return nil
    }

    private func isRestoredController(
        _ controller: ViewerWindowController,
        in windows: [UUID: DeferredTabRestore.RestoredWindowState]
    ) -> Bool {
        windows.values.contains { state in state.placed.contains { $0.controller === controller } }
    }

    /// The window that a late one belongs behind: the restored one before it, or what the user has opened meanwhile.
    /// `nil` when it belongs in front.
    private func neighbor(ofWindow index: Int, in restoring: RestoringWindows) -> ViewerWindowController? {
        let hosts = restoring.windows.map { $0.host?.controller }
        if let before = hosts.prefix(index).compactMap({ $0 }).last { return before }
        return controllers.last { controller in !hosts.contains { $0 === controller } }
    }
}
