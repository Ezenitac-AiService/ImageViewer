import AppKit
import Foundation
import ImageViewerCore
import Synchronization

public enum SidebarMode: String, CaseIterable, Sendable {
    case folders
    case files
}

/// `⌘F` filter, carry-over policy, and favorites orchestration (`017`, US3).
extension MacViewerModel {
    // MARK: Filter bar (FR-008)

    public func toggleFilterBar() {
        guard ShortcutGate.allows(.openFilter, context: shortcutContext) || isFilterBarVisible else { return }
        if isFilterBarVisible {
            closeFilterBar()
        } else {
            isFilterBarVisible = true
        }
    }

    /// `Esc`: clears the text first; a second `Esc` closes the bar (text focus ends).
    public func escapeFilterBar() {
        if !filterText.isEmpty {
            filterText = ""
        } else {
            closeFilterBar()
        }
    }

    public func closeFilterBar() {
        isFilterBarVisible = false
        isTextInputFocused = false
    }

    public func clearAllFilters() {
        filterText = ""
        filterKind = .all
        tagFilter = TagFilterState()
    }

    /// Recursive listing never applies inside an archive (FR-008).
    public var isRecursiveEffective: Bool {
        if case .archive = session.accessMode { return false }
        return deferredRecursiveListing ?? settings.recursiveSubfoldersEnabled
    }

    /// Q15 carry-over on every container change: filters and recursive mode either stay or reset.
    func applyCarryOverPolicy() {
        if !settings.keepFiltersAcrossFolders {
            clearAllFilters()
        }
        if !settings.keepRecursiveAcrossFolders, settings.recursiveSubfoldersEnabled {
            viewOptions.isRecursive = false  // this window only (`019` FR-001a)
        }
        foldedNameCache.removeAll(keepingCapacity: true)
    }

    /// What `applyCarryOverPolicy()` can change, to put it back when an opening fails (`019` T105).
    struct CarryOver {
        fileprivate let text: String
        fileprivate let kind: MediaKindFilter
        fileprivate let tags: TagFilterState
        fileprivate let isRecursive: Bool
        fileprivate let selection: BrowserSelection
    }

    var carryOver: CarryOver {
        get { CarryOver(text: filterText, kind: filterKind, tags: tagFilter, isRecursive: viewOptions.isRecursive, selection: browserSelection) }
        set {
            filterText = newValue.text
            filterKind = newValue.kind
            tagFilter = newValue.tags
            viewOptions.isRecursive = newValue.isRecursive
            browserSelection = newValue.selection  // a changed filter has cleared it
        }
    }

    // MARK: Favorites (FR-007, Q5, Q9, Q26)

    var favoritesStore: FavoritesStore { FavoritesStore(bookmarkStore: bookmarkStore) }

    public var currentFolderURL: URL? {
        if case .folder(let url, _) = session.accessMode { return url }
        return nil
    }

    public func addCurrentFolderToFavorites() {
        guard let folder = currentFolderURL else { return }
        addFolderToFavorites(folder)
    }

    /// Toolbar "Add Current Folder" and the `[Folders]` tree's "Add to Favorites" (Q26). Folders only;
    /// duplicates, archives and the 20-entry limit are refused with a localized notice.
    public func addFolderToFavorites(_ folder: URL) {
        var updated = settings
        do {
            try favoritesStore.add(folder, to: &updated)
            updateGallerySettings { $0 = updated }
        } catch {
            gallery.post(.needsFolderAccess, .key("favorites.error.\(Self.favoritesErrorKey(error))"))
        }
    }

    /// Off-main-actor favorite addition (`027` T019).
    /// Reuses `PlaceAccess.saved` when available for the current folder; otherwise creates the bookmark
    /// via `LocationAccess` on a dedicated background thread. Duplicate scanning runs with non-mounting
    /// resolution so a silent favorite never holds this call and responding duplicates are still found.
    /// Concurrent settings changes made while lookups run are preserved.
    public func addFolderToFavoritesAsync(_ folder: URL, timeout: Duration = .seconds(2)) async {
        let access = context.locations.access
        let readerAccess = context.placeReader.access
        let existingFavorites = settings.favoriteFolders
        let preCreatedBookmark: Data? = {
            if let current = currentFolderURL,
               ContainerLocation.normalizeCanonicalPath(current.path)
                   == ContainerLocation.normalizeCanonicalPath(folder.path),
               let saved = activeAccess?.placeAccess?.saved {
                return saved
            }
            return nil
        }()

        let existingPaths = await Self.scanExistingFavoritePaths(
            existingFavorites,
            access: access,
            timeout: timeout
        )

        let prepared: Result<(canonicalPath: String, displayName: String, bookmark: Data), FavoritesError> =
            await Self.runOnDedicatedThread(name: "Favorite add", timeout: timeout) {
                let normalizedURL = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(folder.path), isDirectory: true)
                let bookmark: Data
                if let preCreatedBookmark {
                    bookmark = preCreatedBookmark
                } else {
                    do {
                        bookmark = try access.bookmark(normalizedURL)
                    } catch {
                        return .failure(.notAFolder)
                    }
                }
                switch Self.queryItemKind(bookmark: bookmark, path: normalizedURL.path, access: readerAccess) {
                case .success(let info):
                    guard info.kind == .folder else { return .failure(.notAFolder) }
                    return .success((info.canonicalPath, URL(fileURLWithPath: info.canonicalPath).lastPathComponent, bookmark))
                case .failure(.bookmarkUnresolvable):
                    guard access.state(normalizedURL, .folder) == .available else {
                        return .failure(.notAFolder)
                    }
                    return .success((normalizedURL.path, normalizedURL.lastPathComponent, bookmark))
                case .failure:
                    return .failure(.notAFolder)
                }
            } ?? .failure(.notAFolder)

        switch prepared {
        case .failure(let error):
            gallery.post(.needsFolderAccess, .key("favorites.error.\(Self.favoritesErrorKey(error))"))
        case .success(let item):
            let store = favoritesStore
            var caught: FavoritesError?
            updateGallerySettings { current in
                do {
                    _ = try store.add(
                        canonicalPath: item.canonicalPath,
                        displayName: item.displayName,
                        bookmark: item.bookmark,
                        existingPaths: existingPaths,
                        to: &current
                    )
                } catch let error as FavoritesError {
                    caught = error
                } catch {
                    caught = .notAFolder
                }
            }
            if let caught {
                gallery.post(.needsFolderAccess, .key("favorites.error.\(Self.favoritesErrorKey(caught))"))
            }
        }
    }

    public var isFavoritesLimitReached: Bool {
        settings.favoriteFolders.count >= AppSettings.maxFavoriteFolders
    }

    /// Shown next to the disabled Add controls at the limit (FR-007).
    public var favoritesLimitNotice: String? {
        isFavoritesLimitReached ? localized("favorites.error.limit") : nil
    }

    public func removeFavorite(id: UUID) {
        updateGallerySettings { settings in favoritesStore.remove(id: id, from: &settings) }
    }

    public func moveFavorites(fromOffsets source: IndexSet, toOffset destination: Int) {
        updateGallerySettings { settings in favoritesStore.move(fromOffsets: source, toOffset: destination, in: &settings) }
    }

    /// Re-checks every favorite (on launch and when the sidebar appears); never deletes any.
    /// Runs off the main actor with non-mounting resolution and never calls `createBookmark`.
    public func refreshFavoriteStates() {
        Task { @MainActor [weak self] in
            await self?.refreshFavoriteStates(timeout: .seconds(2))
        }
    }

    /// Async, bounded refresh of favorite states (`027` T019).
    /// - Uses non-mounting resolution (`connectsVolume: false`).
    /// - NEVER calls `createBookmark` (neither security-scoped nor plain), even for stale bookmarks.
    /// - A silent favorite that times out keeps its existing state instead of becoming `.unresolvable`.
    /// - Concurrent changes to other settings or favorites are preserved.
    public func refreshFavoriteStates(timeout: Duration) async {
        let access = context.locations.access
        let snapshot = settings.favoriteFolders
        guard !snapshot.isEmpty else { return }

        let updates = await withTaskGroup(of: (UUID, FavoriteFolder.State?).self) { group in
            for favorite in snapshot {
                group.addTask {
                    let state = await Self.runOnDedicatedThread(name: "Favorite refresh", timeout: timeout) { () -> FavoriteFolder.State in
                        guard let resolved = try? access.resolveFavorite(favorite.bookmark, false),
                              access.state(resolved.url, .folder) == .available else {
                            return .unresolvable
                        }
                        return .ok
                    }
                    return (favorite.id, state)
                }
            }
            var collected: [UUID: FavoriteFolder.State] = [:]
            for await (id, state) in group {
                if let state {
                    collected[id] = state
                }
            }
            return collected
        }

        guard !updates.isEmpty else { return }
        let store = favoritesStore
        var didChange = false
        for favorite in settings.favoriteFolders {
            if let next = updates[favorite.id], next != favorite.state {
                didChange = true
                break
            }
        }
        guard didChange else { return }
        updateGallerySettings { current in
            store.applyStateUpdates(updates, to: &current)
        }
    }

    /// The folder of a favorite, or `nil` with a notice when it cannot be found.
    func resolvedFavorite(id: UUID) -> URL? {
        var updated = settings
        guard let url = favoritesStore.resolve(id: id, in: &updated) else {
            settings.favoriteFolders = updated.favoriteFolders  // marks `.unresolvable`, keeps it
            gallery.post(.needsFolderAccess, .key("favorites.unresolvable"))
            return nil
        }
        if updated.favoriteFolders.map(\.bookmark) != settings.favoriteFolders.map(\.bookmark) {
            updateGallerySettings { $0 = updated }
        }
        return url
    }

    /// Explicit user open of a favorite (`027` T019).
    /// Allows volume mounting (`connectsVolume: true`), runs off the main actor, refreshes a stale
    /// bookmark only here, and preserves concurrent settings changes.
    func resolvedFavoriteAsync(id: UUID, timeout: Duration = .seconds(5)) async -> URL? {
        guard let favorite = settings.favoriteFolders.first(where: { $0.id == id }) else {
            gallery.post(.needsFolderAccess, .key("favorites.unresolvable"))
            return nil
        }
        let access = context.locations.access
        let resolution: FavoriteResolution = await Self.runOnDedicatedThread(name: "Favorite open", timeout: timeout) {
            guard let resolved = try? access.resolveFavorite(favorite.bookmark, true),
                  access.state(resolved.url, .folder) == .available else {
                return .unresolvable
            }
            let fresh: Data? = resolved.isStale ? (try? access.bookmark(resolved.url)) : nil
            return .ok(url: resolved.url, isStale: resolved.isStale, refreshedBookmark: fresh)
        } ?? .noAnswer

        let store = favoritesStore
        switch resolution {
        case .ok(let url, _, let refreshedBookmark):
            if refreshedBookmark != nil {
                updateGallerySettings { current in
                    store.applyResolution(id: id, result: resolution, to: &current)
                }
            } else {
                store.applyResolution(id: id, result: resolution, to: &settings)
            }
            return url
        case .unresolvable:
            store.applyResolution(id: id, result: .unresolvable, to: &settings)
            gallery.post(.needsFolderAccess, .key("favorites.unresolvable"))
            return nil
        case .noAnswer:
            gallery.post(.needsFolderAccess, .key("missing.noAnswer", name: favorite.displayName))
            return nil
        }
    }

    public func openFavorite(id: UUID) {
        let kept = carryOver
        let task = Task { @MainActor [weak self] () -> OpeningOutcome in
            guard let self else { return .givenUp }
            guard let url = await self.resolvedFavoriteAsync(id: id) else { return .failed }
            guard let openingID = self.beginPlaceOpening(url: url, kind: .folder) else { return .givenUp }
            let outcome = await self.readFolder(
                openingID,
                url: url,
                persistBookmark: false,
                acquireSecurityScope: true,
                authorizedParentRoot: nil,
                willLeave: { self.applyCarryOverPolicy() }
            )
            if outcome == .opened {
                if let current = self.currentContainer {
                    self.gallery.history.push(HistoryEntry(location: current))
                }
            } else {
                self.carryOver = kept
            }
            return outcome
        }
        folderOpeningTask = task
    }

    public func reauthorizeFavorite(id: UUID) {
        guard let folder = filePanel?.chooseParentFolder(suggestedURL: nil) else { return }
        Task { @MainActor [weak self] in
            await self?.reauthorizeFavoriteAsync(id: id, with: folder)
        }
    }

    /// Off-main-actor favorite reauthorization (`027` T019).
    /// Creates the bookmark on a dedicated thread without scanning other (possibly silent) favorites,
    /// then updates only the targeted entry while preserving concurrent settings changes.
    public func reauthorizeFavoriteAsync(id: UUID, with folder: URL, timeout: Duration = .seconds(2)) async {
        guard settings.favoriteFolders.contains(where: { $0.id == id }) else {
            gallery.post(.needsFolderAccess, .key("favorites.error.\(Self.favoritesErrorKey(FavoritesError.notFound))"))
            return
        }
        let access = context.locations.access
        let readerAccess = context.placeReader.access
        let prepared: Result<(displayName: String, bookmark: Data), FavoritesError> =
            await Self.runOnDedicatedThread(name: "Favorite reauthorize", timeout: timeout) {
                let normalizedURL = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(folder.path), isDirectory: true)
                let bookmark: Data
                do {
                    bookmark = try access.bookmark(normalizedURL)
                } catch {
                    return .failure(.notAFolder)
                }
                switch Self.queryItemKind(bookmark: bookmark, path: normalizedURL.path, access: readerAccess) {
                case .success(let info):
                    guard info.kind == .folder else { return .failure(.notAFolder) }
                    return .success((URL(fileURLWithPath: info.canonicalPath).lastPathComponent, bookmark))
                case .failure(.bookmarkUnresolvable):
                    guard access.state(normalizedURL, .folder) == .available else {
                        return .failure(.notAFolder)
                    }
                    return .success((normalizedURL.lastPathComponent, bookmark))
                case .failure:
                    return .failure(.notAFolder)
                }
            } ?? .failure(.notAFolder)

        switch prepared {
        case .failure(let error):
            gallery.post(.needsFolderAccess, .key("favorites.error.\(Self.favoritesErrorKey(error))"))
        case .success(let item):
            let store = favoritesStore
            var caught: FavoritesError?
            updateGallerySettings { current in
                do {
                    try store.reauthorize(
                        id: id,
                        displayName: item.displayName,
                        bookmark: item.bookmark,
                        to: &current
                    )
                } catch let error as FavoritesError {
                    caught = error
                } catch {
                    caught = .notAFolder
                }
            }
            if let caught {
                gallery.post(.needsFolderAccess, .key("favorites.error.\(Self.favoritesErrorKey(caught))"))
            }
        }
    }

    // MARK: Bounded background helpers (`027` T019)

    private static func scanExistingFavoritePaths(
        _ favorites: [FavoriteFolder],
        access: LocationAccess,
        timeout: Duration
    ) async -> Set<String> {
        guard !favorites.isEmpty else { return [] }
        return await withTaskGroup(of: String?.self) { group in
            for favorite in favorites {
                group.addTask {
                    await runOnDedicatedThread(name: "Favorite duplicate scan", timeout: timeout) { () -> String? in
                        guard let resolved = try? access.resolveFavorite(favorite.bookmark, false) else {
                            return nil
                        }
                        return ContainerLocation.normalizeCanonicalPath(resolved.url.path)
                    } ?? nil
                }
            }
            var paths = Set<String>()
            for await path in group {
                if let path { paths.insert(path) }
            }
            return paths
        }
    }

    private nonisolated static func queryItemKind(
        bookmark: Data,
        path: String,
        access: LocationAccess
    ) -> Result<(kind: DiskItemKind, canonicalPath: String, canonicalRoot: String), DiskReadingError> {
        let done = DispatchSemaphore(value: 0)
        let box = Mutex<Result<(kind: DiskItemKind, canonicalPath: String, canonicalRoot: String), DiskReadingError>?>(nil)
        access.itemKind(bookmark, path) { result in
            box.withLock { $0 = result }
            done.signal()
        }
        done.wait()
        return box.withLock { $0 } ?? .failure(.readFailed)
    }

    private static func runOnDedicatedThread<T: Sendable>(
        name: String,
        timeout: Duration,
        work: @escaping @Sendable () -> T
    ) async -> T? {
        await withCheckedContinuation { continuation in
            let done = Mutex(false)
            @Sendable func finish(_ value: T?) {
                let shouldResume = done.withLock { finished in
                    if finished { return false }
                    finished = true
                    return true
                }
                if shouldResume {
                    continuation.resume(returning: value)
                }
            }
            let thread = Thread {
                finish(work())
            }
            thread.name = name
            thread.qualityOfService = .userInitiated
            thread.start()
            Task {
                try? await Task.sleep(for: timeout)
                finish(nil)
            }
        }
    }

    static func favoritesErrorKey(_ error: Error) -> String {
        switch error as? FavoritesError {
        case .duplicate: return "duplicate"
        case .limitReached: return "limit"
        case .bookmarkTooLarge, .settingsBudgetExceeded: return "tooLarge"
        case .notAFolder, .notFound, .none: return "notAFolder"
        }
    }
}
