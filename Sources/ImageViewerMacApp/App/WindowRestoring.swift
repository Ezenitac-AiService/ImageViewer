import AppKit
import ImageViewerCore

/// Saves the open windows and tabs at a normal quit and opens them at the next start (`019` FR-008a, R9,
/// contract C6).
extension WindowCoordinator {
    /// The end of the launch. Items from Finder may already have been opened.
    func finishLaunching() {
        restoreSavedWindows()
        openEmptyWindowIfNeeded()
        guard notRestoredCount > 0, let model = front.model else { return }
        model.gallery.post(.tabsNotRestored, String(format: model.localized("tabs.notRestored"), notRestoredCount))
        notRestoredCount = 0
    }

    // MARK: Saving

    func saveWindows() {
        guard let store = context.savedWindows else { return }
        guard context.settings.settings.restoreWindowsAndTabs else {
            try? store.erase()
            return
        }
        var grants: [Data] = []
        var known: [String: Int] = [:]
        /// The place of the bookmark for `base`, or `-1`, which counts as not saved.
        func grantIndex(_ base: URL) -> Int {
            if let index = known[base.path] { return index }
            var index = -1
            if let bookmark = try? bookmarks.createBookmark(for: base) {
                index = grants.count
                grants.append(bookmark)
            }
            known[base.path] = index
            return index
        }
        func saved(_ controller: ViewerWindowController) -> SavedWindowList.Tab? {
            guard let place = controller.model.place else { return nil }
            let access = place.grant as? TabAccess
            let base = access?.root ?? access?.grant?.url ?? place.url
            let (path, basePath) = (ContainerLocation.canonicalize(place.url).path, ContainerLocation.canonicalize(base).path)
            let relative = path == basePath ? "" : path.hasPrefix(basePath + "/") ? String(path.dropFirst(basePath.count + 1)) : nil
            let kind: SavedWindowList.Tab.Kind = place.openedAsSingleFile ? .file : place.location.isArchive ? .archive : .folder
            return .init(grantIndex: relative == nil ? -1 : grantIndex(base), relativePath: relative ?? "", kind: kind,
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

    private var bookmarks: FolderBookmarkStoring { MacBookmarkStore() }

    // MARK: Restoring

    /// Opens what the last normal quit left, once. The list is emptied first, so that a file that crashes
    /// the app is not opened again. If that fails, nothing is restored.
    func restoreSavedWindows() {
        guard !hasRestored else { return }
        hasRestored = true
        guard context.settings.settings.restoreWindowsAndTabs, let store = context.savedWindows else { return }
        let list = store.load()
        guard (try? store.erase()) != nil else { return }
        notRestoredCount = list.omittedCount
        let folders = list.grants.map { grant -> URL? in
            // A bookmark follows its folder, also into the Trash, and there it counts as gone.
            guard let url = try? bookmarks.resolveBookmark(grant).url, !url.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) else { return nil }
            return url
        }
        // The front window comes last and stays in front.
        for window in list.windows.reversed() {
            var tabs = window.tabs.enumerated().compactMap { index, tab in
                place(tab, in: folders[tab.grantIndex]).map { (index, $0) }
            }
            notRestoredCount += window.tabs.count - tabs.count
            guard !tabs.isEmpty else { continue }
            let front = tabs.lastIndex { $0.0 <= window.frontTab } ?? 0
            let shown = tabs.remove(at: front).1
            let model = openWindow()
            model.madeFor = shown
            model.openMadeForPlace()
            guard let host = frontController else { continue }
            for (_, tab) in tabs.prefix(front) { _ = addTab(tab, behind: host, ordered: .below) }
            for (_, tab) in tabs.dropFirst(front).reversed() { _ = addTab(tab, behind: host) }
        }
        updateVisibility()
    }

    /// A checked saved tab, or `nil` when its location is gone or lies outside the allowed folder.
    private func place(_ tab: SavedWindowList.Tab, in allowed: URL?) -> ClosedTabRecord? {
        guard let allowed else { return nil }
        let grant = context.access.grant(for: allowed)  // the bookmark's own URL carries the access
        let root = ContainerLocation.canonicalize(allowed)
        guard let url = SavedWindowList.resolve(tab, root: root) else { return nil }
        let access = TabAccess(grant: grant, root: tab.relativePath.isEmpty && tab.kind != .folder ? nil : root)
        let folder = url.deletingLastPathComponent()
        switch tab.kind {
        case .folder: return ClosedTabRecord(location: .folder(url), currentItemID: tab.currentItemID, viewMode: tab.viewMode, grant: access)
        case .archive:
            return ClosedTabRecord(location: .archive(url, parentFolder: folder), currentItemID: tab.currentItemID, viewMode: tab.viewMode, grant: access)
        case .file:
            return ClosedTabRecord(location: .folder(folder), currentItemID: url.lastPathComponent, viewMode: tab.viewMode, grant: access,
                                   openedAsSingleFile: true)
        }
    }
}
