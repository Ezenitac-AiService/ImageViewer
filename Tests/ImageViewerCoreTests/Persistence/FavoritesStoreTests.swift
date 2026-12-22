import Foundation
import Testing
@testable import ImageViewerCore

/// Contract-faithful bookmark boundary for tests (Principle IV: Security-Scoped Bookmark
/// persistence may sit behind a narrow protocol). Bookmarks encode the folder path; resolution
/// fails once the folder no longer exists, like a real bookmark to a deleted volume.
final class PathBookmarkStore: FolderBookmarkStoring, @unchecked Sendable {
    var padding = 0
    var stalePaths: Set<String> = []

    func createBookmark(for folderURL: URL) throws -> Data {
        Data(folderURL.standardizedFileURL.path.utf8) + Data(count: padding)
    }

    func resolveBookmark(_ data: Data) throws -> ResolvedFolderBookmark {
        let path = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ViewerError.sandboxAccessDenied
        }
        return ResolvedFolderBookmark(url: URL(fileURLWithPath: path), isStale: stalePaths.contains(path))
    }
}

@Suite("017 FavoritesStore (T054, Q5, Q9, Q26)")
struct FavoritesStoreTests {
    private func folders(_ count: Int) throws -> (URL, [URL]) {
        let root = try GalleryFixtureBuilder.makeTempRoot()
        let urls = try (0..<count).map { try GalleryFixtureBuilder.makeFolder("f\($0)", in: root) }
        return (root, urls)
    }

    @Test("Add, then duplicate, limit, not-a-folder and oversize bookmark are refused")
    func addErrors() throws {
        let (root, urls) = try folders(21)
        defer { try? FileManager.default.removeItem(at: root) }
        let bookmarks = PathBookmarkStore()
        let store = FavoritesStore(bookmarkStore: bookmarks)
        var settings = AppSettings()

        let first = try store.add(urls[0], to: &settings)
        #expect(first.displayName == "f0")
        #expect(throws: FavoritesError.duplicate) { try store.add(urls[0], to: &settings) }
        for url in urls[1..<20] { try store.add(url, to: &settings) }
        #expect(settings.favoriteFolders.count == 20)
        #expect(throws: FavoritesError.limitReached) { try store.add(urls[20], to: &settings) }

        var fresh = AppSettings()
        let file = try GalleryFixtureBuilder.writeImage("x.png", in: root)
        #expect(throws: FavoritesError.notAFolder) { try store.add(file, to: &fresh) }
        bookmarks.padding = FavoriteFolder.maxBookmarkBytes + 1
        #expect(throws: FavoritesError.bookmarkTooLarge) { try store.add(urls[1], to: &fresh) }
        #expect(fresh.favoriteFolders.isEmpty)
    }

    @Test("Adding past the encoded settings budget is refused before saving")
    func settingsBudget() throws {
        let (root, urls) = try folders(3)
        defer { try? FileManager.default.removeItem(at: root) }
        let bookmarks = PathBookmarkStore()
        bookmarks.padding = 3_000
        let store = FavoritesStore(bookmarkStore: bookmarks, maxSettingsBytes: 10_000)
        var settings = AppSettings()
        try store.add(urls[0], to: &settings)
        try store.add(urls[1], to: &settings)
        #expect(throws: FavoritesError.settingsBudgetExceeded) { try store.add(urls[2], to: &settings) }
        #expect(settings.favoriteFolders.count == 2)
    }

    @Test("Remove and move keep the order")
    func removeAndMove() throws {
        let (root, urls) = try folders(4)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = FavoritesStore(bookmarkStore: PathBookmarkStore())
        var settings = AppSettings()
        for url in urls { try store.add(url, to: &settings) }
        store.move(fromOffsets: IndexSet(integer: 0), toOffset: 3, in: &settings)
        #expect(settings.favoriteFolders.map(\.displayName) == ["f1", "f2", "f0", "f3"])
        store.remove(id: settings.favoriteFolders[1].id, from: &settings)
        #expect(settings.favoriteFolders.map(\.displayName) == ["f1", "f0", "f3"])
    }

    @Test("A stale bookmark is refreshed; an unresolvable favorite is kept and marked")
    func resolveStates() throws {
        let (root, urls) = try folders(2)
        defer { try? FileManager.default.removeItem(at: root) }
        let bookmarks = PathBookmarkStore()
        let store = FavoritesStore(bookmarkStore: bookmarks)
        var settings = AppSettings()
        try store.add(urls[0], to: &settings)
        try store.add(urls[1], to: &settings)

        bookmarks.stalePaths = [urls[0].standardizedFileURL.path]
        bookmarks.padding = 1
        let resolved = store.resolve(id: settings.favoriteFolders[0].id, in: &settings)
        #expect(resolved?.path == urls[0].standardizedFileURL.path)
        #expect(settings.favoriteFolders[0].bookmark.count == urls[0].standardizedFileURL.path.utf8.count + 1)

        try FileManager.default.removeItem(at: urls[1])
        #expect(store.resolve(id: settings.favoriteFolders[1].id, in: &settings) == nil)
        #expect(settings.favoriteFolders.count == 2)
        #expect(settings.favoriteFolders[1].state == .unresolvable)

        store.refreshStates(in: &settings)
        #expect(settings.favoriteFolders.map(\.state) == [.ok, .unresolvable])
    }

    @Test("Re-authorize replaces the bookmark of an unresolvable favorite in place")
    func reauthorize() throws {
        let (root, urls) = try folders(2)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = FavoritesStore(bookmarkStore: PathBookmarkStore())
        var settings = AppSettings()
        let favorite = try store.add(urls[0], to: &settings)
        try FileManager.default.removeItem(at: urls[0])
        store.refreshStates(in: &settings)
        try store.reauthorize(id: favorite.id, with: urls[1], in: &settings)
        #expect(settings.favoriteFolders.count == 1)
        #expect(settings.favoriteFolders[0].id == favorite.id)
        #expect(settings.favoriteFolders[0].state == .ok)
        #expect(settings.favoriteFolders[0].displayName == "f1")
    }
}
