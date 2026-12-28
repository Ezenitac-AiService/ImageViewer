import Foundation

/// A favorited authorized folder (`017`, Q5/Q26; data-model §5 `FavoriteFolder`).
/// Only `id`, `bookmark`, and `displayName` are persisted; `state` is runtime-only.
public struct FavoriteFolder: Codable, Equatable, Identifiable, Sendable {
    public enum State: Equatable, Sendable {
        case ok
        case unresolvable
    }

    public static let maxBookmarkBytes = 4 * 1024

    public let id: UUID
    public var bookmark: Data
    public var displayName: String
    public var state: State

    public init(id: UUID = UUID(), bookmark: Data, displayName: String, state: State = .ok) {
        self.id = id
        self.bookmark = bookmark
        self.displayName = LogRedactor.sanitize(displayName)
        self.state = state
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case bookmark
        case displayName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            bookmark: try c.decode(Data.self, forKey: .bookmark),
            displayName: try c.decode(String.self, forKey: .displayName)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(bookmark, forKey: .bookmark)
        try c.encode(displayName, forKey: .displayName)
    }

    /// Equality ignores the runtime-only `state`.
    public static func == (lhs: FavoriteFolder, rhs: FavoriteFolder) -> Bool {
        lhs.id == rhs.id && lhs.bookmark == rhs.bookmark && lhs.displayName == rhs.displayName
    }
}

public enum FavoritesError: Error, Equatable, Sendable {
    case duplicate
    case limitReached
    case bookmarkTooLarge
    case notAFolder
    case settingsBudgetExceeded
    case notFound
}

/// Outcome of resolving a single favorite folder off the main actor.
public enum FavoriteResolution: Equatable, Sendable {
    case ok(url: URL, isStale: Bool, refreshedBookmark: Data?)
    case unresolvable
    /// The lookup did not answer in time; existing favorite state must stay unchanged.
    case noAnswer
}

/// Favorites list rules over `AppSettings.favoriteFolders` (`017`, FR-007, research R12, contract C5).
/// The caller persists the mutated settings; every check runs before anything is saved.
public struct FavoritesStore: Sendable {
    public let bookmarkStore: FolderBookmarkStoring
    public let maxSettingsBytes: Int

    public init(bookmarkStore: FolderBookmarkStoring, maxSettingsBytes: Int = ResourceLimits.defaultMaxSettingsBytes) {
        self.bookmarkStore = bookmarkStore
        self.maxSettingsBytes = maxSettingsBytes
    }

    @discardableResult
    public func add(_ folderURL: URL, to settings: inout AppSettings) throws(FavoritesError) -> FavoriteFolder {
        let folder = ContainerLocation.canonicalize(folderURL)
        guard Self.isDirectory(folder) else { throw .notAFolder }
        guard !settings.favoriteFolders.contains(where: { resolvedPath(of: $0) == folder.path }) else { throw .duplicate }
        guard settings.favoriteFolders.count < AppSettings.maxFavoriteFolders else { throw .limitReached }
        let favorite = try makeFavorite(for: folder, id: UUID())
        var candidate = settings
        candidate.favoriteFolders.append(favorite)
        try checkBudget(candidate)
        settings = candidate
        return favorite
    }

    /// Inserts a favorite using a pre-created bookmark `Data` and already-resolved duplicate paths.
    /// Performs no disk I/O, preserving concurrent changes to other settings.
    @discardableResult
    public func add(
        canonicalPath: String,
        displayName: String,
        bookmark: Data,
        existingPaths: Set<String>,
        to settings: inout AppSettings
    ) throws(FavoritesError) -> FavoriteFolder {
        guard !existingPaths.contains(canonicalPath) else { throw .duplicate }
        guard settings.favoriteFolders.count < AppSettings.maxFavoriteFolders else { throw .limitReached }
        guard bookmark.count <= FavoriteFolder.maxBookmarkBytes else { throw .bookmarkTooLarge }
        let favorite = FavoriteFolder(id: UUID(), bookmark: bookmark, displayName: displayName)
        var candidate = settings
        candidate.favoriteFolders.append(favorite)
        try checkBudget(candidate)
        settings = candidate
        return favorite
    }

    public func remove(id: UUID, from settings: inout AppSettings) {
        settings.favoriteFolders.removeAll { $0.id == id }
    }

    /// Drag-to-reorder (`List.onMove` semantics).
    public func move(fromOffsets source: IndexSet, toOffset destination: Int, in settings: inout AppSettings) {
        var list = settings.favoriteFolders
        let moving = source.sorted().map { list[$0] }
        for index in source.sorted(by: >) { list.remove(at: index) }
        let insertAt = destination - source.filter { $0 < destination }.count
        list.insert(contentsOf: moving, at: min(max(insertAt, 0), list.count))
        settings.favoriteFolders = list
    }

    /// Resolves a favorite; refreshes a stale bookmark; marks failures `.unresolvable` but never
    /// deletes them (Q9).
    public func resolve(id: UUID, in settings: inout AppSettings) -> URL? {
        guard let index = settings.favoriteFolders.firstIndex(where: { $0.id == id }) else { return nil }
        guard let resolved = try? bookmarkStore.resolveBookmark(settings.favoriteFolders[index].bookmark),
              Self.isDirectory(resolved.url) else {
            settings.favoriteFolders[index].state = .unresolvable
            return nil
        }
        settings.favoriteFolders[index].state = .ok
        if resolved.isStale, let fresh = try? bookmarkStore.createBookmark(for: resolved.url),
           fresh.count <= FavoriteFolder.maxBookmarkBytes {
            settings.favoriteFolders[index].bookmark = fresh
        }
        return resolved.url
    }

    /// Checks a single favorite's state without mutating settings.
    /// NEVER calls `createBookmark`, even when the bookmark is stale (`027` T019, FR-004).
    public func lookupState(of favorite: FavoriteFolder) -> FavoriteFolder.State {
        guard let resolved = try? bookmarkStore.resolveBookmark(favorite.bookmark),
              Self.isDirectory(resolved.url) else {
            return .unresolvable
        }
        return .ok
    }

    /// Disk lookup phase for `refreshStates`: resolves each favorite without mutating settings
    /// and without calling `createBookmark`, even for stale bookmarks.
    public func lookupStates(for favorites: [FavoriteFolder]) -> [UUID: FavoriteFolder.State] {
        var updates: [UUID: FavoriteFolder.State] = [:]
        updates.reserveCapacity(favorites.count)
        for favorite in favorites {
            updates[favorite.id] = lookupState(of: favorite)
        }
        return updates
    }

    /// Applies pre-computed state updates to `settings`, preserving concurrent changes to other
    /// settings and to favorites added, removed, or reordered meanwhile.
    public func applyStateUpdates(_ updates: [UUID: FavoriteFolder.State], to settings: inout AppSettings) {
        for index in settings.favoriteFolders.indices {
            let id = settings.favoriteFolders[index].id
            if let state = updates[id] {
                settings.favoriteFolders[index].state = state
            }
        }
    }

    /// Applies the result of resolving a favorite off the main actor.
    /// Refreshes the bookmark only when `refreshedBookmark` is provided and within the size limit.
    public func applyResolution(
        id: UUID,
        result: FavoriteResolution,
        to settings: inout AppSettings
    ) {
        guard let index = settings.favoriteFolders.firstIndex(where: { $0.id == id }) else { return }
        switch result {
        case .ok(_, _, let refreshedBookmark):
            settings.favoriteFolders[index].state = .ok
            if let fresh = refreshedBookmark, fresh.count <= FavoriteFolder.maxBookmarkBytes {
                settings.favoriteFolders[index].bookmark = fresh
            }
        case .unresolvable:
            settings.favoriteFolders[index].state = .unresolvable
        case .noAnswer:
            break
        }
    }

    /// Refreshes favorite states without ever calling `createBookmark` (stale bookmarks are refreshed
    /// only on explicit open or reauthorize).
    public func refreshStates(in settings: inout AppSettings) {
        let updates = lookupStates(for: settings.favoriteFolders)
        applyStateUpdates(updates, to: &settings)
    }

    /// Re-authorize: a new folder grant replaces the bookmark, keeping the entry's place and id.
    public func reauthorize(id: UUID, with folderURL: URL, in settings: inout AppSettings) throws(FavoritesError) {
        guard let index = settings.favoriteFolders.firstIndex(where: { $0.id == id }) else { throw .notFound }
        let folder = ContainerLocation.canonicalize(folderURL)
        guard Self.isDirectory(folder) else { throw .notAFolder }
        var candidate = settings
        candidate.favoriteFolders[index] = try makeFavorite(for: folder, id: id)
        try checkBudget(candidate)
        settings = candidate
    }

    /// Replaces an existing favorite's bookmark using pre-created bookmark `Data`.
    /// Performs no disk I/O, preserving concurrent changes to other settings.
    public func reauthorize(
        id: UUID,
        displayName: String,
        bookmark: Data,
        to settings: inout AppSettings
    ) throws(FavoritesError) {
        guard let index = settings.favoriteFolders.firstIndex(where: { $0.id == id }) else { throw .notFound }
        guard bookmark.count <= FavoriteFolder.maxBookmarkBytes else { throw .bookmarkTooLarge }
        var candidate = settings
        candidate.favoriteFolders[index] = FavoriteFolder(id: id, bookmark: bookmark, displayName: displayName)
        try checkBudget(candidate)
        settings = candidate
    }

    private func makeFavorite(for folder: URL, id: UUID) throws(FavoritesError) -> FavoriteFolder {
        let bookmark: Data
        do {
            bookmark = try bookmarkStore.createBookmark(for: folder)
        } catch {
            throw .notAFolder
        }
        guard bookmark.count <= FavoriteFolder.maxBookmarkBytes else { throw .bookmarkTooLarge }
        return FavoriteFolder(id: id, bookmark: bookmark, displayName: folder.lastPathComponent)
    }

    private func checkBudget(_ settings: AppSettings) throws(FavoritesError) {
        guard let encoded = try? JSONEncoder().encode(settings.normalized()), encoded.count <= maxSettingsBytes else {
            throw .settingsBudgetExceeded
        }
    }

    private func resolvedPath(of favorite: FavoriteFolder) -> String? {
        (try? bookmarkStore.resolveBookmark(favorite.bookmark)).map { ContainerLocation.canonicalize($0.url).path }
    }

    static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }
}
