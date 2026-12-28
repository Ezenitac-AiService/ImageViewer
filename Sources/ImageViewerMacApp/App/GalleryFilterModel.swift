import AppKit
import Foundation
import ImageViewerCore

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
    public func refreshFavoriteStates() {
        var updated = settings
        favoritesStore.refreshStates(in: &updated)
        if updated.favoriteFolders.map(\.bookmark) != settings.favoriteFolders.map(\.bookmark) {
            updateGallerySettings { $0 = updated }
        } else {
            settings.favoriteFolders = updated.favoriteFolders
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

    public func openFavorite(id: UUID) {
        guard let url = resolvedFavorite(id: id) else { return }
        let kept = carryOver
        guard let openingID = beginPlaceOpening(url: url, kind: .folder) else { return }
        let task = Task { @MainActor [weak self] () -> OpeningOutcome in
            guard let self else { return .givenUp }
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
        var updated = settings
        do {
            try favoritesStore.reauthorize(id: id, with: folder, in: &updated)
            updateGallerySettings { $0 = updated }
        } catch {
            gallery.post(.needsFolderAccess, .key("favorites.error.\(Self.favoritesErrorKey(error))"))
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
