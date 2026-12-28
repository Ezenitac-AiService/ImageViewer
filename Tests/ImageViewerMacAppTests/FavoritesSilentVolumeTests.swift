import Foundation
import Synchronization
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// Records every bookmark create/resolve call and lets specific favorite names stay silent until `answer()`.
private final class SpyBookmarkGate: Sendable {
    struct ResolveCall: Sendable {
        let name: String
        let connectsVolume: Bool
    }

    struct State {
        var silent: Set<String> = []
        var stale: Set<String> = []
        var missing: Set<String> = []
        var resolveCalls: [ResolveCall] = []
        var createSavedCalls: [String] = []
        var createSavedOnMainThread: [Bool] = []
        var createPlainCalls: [String] = []
        var onResolveStarted: (@Sendable (String) -> Void)?
        var onCreateStarted: (@Sendable (String) -> Void)?
    }

    private let condition = NSCondition()
    private let state = Mutex(State())

    func silence(_ names: Set<String>) { state.withLock { $0.silent = names } }
    func markStale(_ names: Set<String>) { state.withLock { $0.stale = names } }
    func markMissing(_ names: Set<String>) { state.withLock { $0.missing = names } }

    func onResolveStarted(_ handler: (@Sendable (String) -> Void)?) {
        state.withLock { $0.onResolveStarted = handler }
    }

    func onCreateStarted(_ handler: (@Sendable (String) -> Void)?) {
        state.withLock { $0.onCreateStarted = handler }
    }

    var resolveCalls: [ResolveCall] { state.withLock { $0.resolveCalls } }
    var createSavedCalls: [String] { state.withLock { $0.createSavedCalls } }
    var createSavedOnMainThread: [Bool] { state.withLock { $0.createSavedOnMainThread } }
    var createPlainCalls: [String] { state.withLock { $0.createPlainCalls } }

    func answer() {
        state.withLock { $0.silent = [] }
        condition.withLock { condition.broadcast() }
    }

    func makeBookmark(for url: URL) -> Data {
        Data(url.path.utf8)
    }

    private func path(of data: Data) -> String {
        String(decoding: data, as: UTF8.self)
    }

    private func waitIfSilent(_ name: String) {
        condition.withLock {
            while state.withLock({ $0.silent.contains(name) }) {
                condition.wait()
            }
        }
    }

    func makeLocationAccess() -> LocationAccess {
        var access = LocationAccess.direct
        access.resolveFavorite = { [self] data, connectsVolume in
            let p = path(of: data)
            let url = URL(fileURLWithPath: p, isDirectory: true)
            let name = url.lastPathComponent
            let hook = state.withLock { s -> (@Sendable (String) -> Void)? in
                s.resolveCalls.append(ResolveCall(name: name, connectsVolume: connectsVolume))
                return s.onResolveStarted
            }
            hook?(name)
            waitIfSilent(name)
            if state.withLock({ $0.missing.contains(name) }) {
                throw ViewerError.bookmarkInvalidated
            }
            let isStale = state.withLock { $0.stale.contains(name) }
            return ResolvedFolderBookmark(url: url, isStale: isStale)
        }
        access.bookmark = { [self] url in
            let name = url.lastPathComponent
            let isMain = Thread.isMainThread
            let hook = state.withLock { s -> (@Sendable (String) -> Void)? in
                s.createSavedCalls.append(name)
                s.createSavedOnMainThread.append(isMain)
                return s.onCreateStarted
            }
            hook?(name)
            waitIfSilent(name)
            return makeBookmark(for: url)
        }
        access.plainBookmark = { [self] url in
            let name = url.lastPathComponent
            state.withLock { $0.createPlainCalls.append(name) }
            waitIfSilent(name)
            return makeBookmark(for: url)
        }
        access.canonicalize = { [self] url in
            waitIfSilent(url.lastPathComponent)
            return ContainerLocation.canonicalize(url)
        }
        access.state = { [self] url, kind in
            let name = url.lastPathComponent
            waitIfSilent(name)
            if state.withLock({ $0.missing.contains(name) }) { return .notFound }
            return .of(url, isFolder: kind == .folder)
        }
        return access
    }
}

@Suite("027 T019 Favorites on silent volume", .serialized)
@MainActor
struct FavoritesSilentVolumeTests {
    private func makeModel(
        settingsDir: URL,
        gate: SpyBookmarkGate
    ) -> MacViewerModel {
        let context = ViewerAppContext(
            settingsStore: SettingsStore(fileURL: settingsDir.appendingPathComponent("settings.json")),
            access: FolderAccessRegistry(),
            locationAccess: gate.makeLocationAccess()
        )
        return MacViewerModel(context: context)
    }

    @Test("MacBookmarkStore uses withoutUI and withoutMounting for non-explicit resolution")
    func macBookmarkStoreResolutionOptions() {
        #expect(
            MacBookmarkStore.resolutionOptions(connectsVolume: false)
                == [.withSecurityScope, .withoutUI, .withoutMounting]
        )
        #expect(
            MacBookmarkStore.resolutionOptions(connectsVolume: true)
                == [.withSecurityScope]
        )
    }

    @Test("Silent favorite is not marked unresolvable and refreshStates never calls createBookmark even when stale")
    func refreshSilentAndStale() async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let healthy = try GalleryFixtureBuilder.makeFolder("healthy", in: root)
        let stale = try GalleryFixtureBuilder.makeFolder("stale", in: root)
        let silent = try GalleryFixtureBuilder.makeFolder("silent", in: root)
        let missing = try GalleryFixtureBuilder.makeFolder("missing", in: root)

        let gate = SpyBookmarkGate()
        gate.silence(["silent"])
        gate.markStale(["stale"])
        gate.markMissing(["missing"])
        defer { gate.answer() }

        let model = makeModel(settingsDir: root, gate: gate)
        let favHealthy = FavoriteFolder(bookmark: gate.makeBookmark(for: healthy), displayName: "healthy", state: .ok)
        let favStale = FavoriteFolder(bookmark: gate.makeBookmark(for: stale), displayName: "stale", state: .ok)
        let favSilent = FavoriteFolder(bookmark: gate.makeBookmark(for: silent), displayName: "silent", state: .ok)
        let favMissing = FavoriteFolder(bookmark: gate.makeBookmark(for: missing), displayName: "missing", state: .ok)
        model.updateGallerySettings {
            $0.favoriteFolders = [favHealthy, favStale, favSilent, favMissing]
        }

        await model.refreshFavoriteStates(timeout: .milliseconds(150))

        let states = Dictionary(uniqueKeysWithValues: model.settings.favoriteFolders.map { ($0.displayName, $0.state) })
        #expect(states["healthy"] == .ok)
        #expect(states["stale"] == .ok)
        #expect(states["silent"] == .ok)
        #expect(states["missing"] == .unresolvable)

        // refreshStates NEVER calls createBookmark (neither security-scoped nor plain)
        #expect(gate.createSavedCalls.isEmpty)
        #expect(gate.createPlainCalls.isEmpty)

        // Every resolve during refresh uses connectsVolume == false (non-mounting)
        #expect(!gate.resolveCalls.isEmpty)
        #expect(gate.resolveCalls.allSatisfy { !$0.connectsVolume })
    }

    @Test("FavoritesStore.refreshStates never calls createBookmark even for a stale bookmark")
    func coreRefreshStatesNeverCreatesBookmark() throws {
        final class CountingStore: FolderBookmarkStoring, @unchecked Sendable {
            var createCalls = 0
            func createBookmark(for folderURL: URL) throws -> Data {
                createCalls += 1
                return Data(folderURL.path.utf8)
            }
            func resolveBookmark(_ data: Data) throws -> ResolvedFolderBookmark {
                let path = String(decoding: data, as: UTF8.self)
                return ResolvedFolderBookmark(url: URL(fileURLWithPath: path, isDirectory: true), isStale: true)
            }
        }

        let root = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try GalleryFixtureBuilder.makeFolder("staleFolder", in: root)
        let spy = CountingStore()
        let store = FavoritesStore(bookmarkStore: spy)
        var settings = AppSettings()
        settings.favoriteFolders = [FavoriteFolder(bookmark: Data(folder.path.utf8), displayName: "staleFolder")]

        store.refreshStates(in: &settings)

        #expect(spy.createCalls == 0)
        #expect(settings.favoriteFolders[0].state == .ok)
    }

    @Test("Adding a healthy folder while another favorite is silent holds nothing and still finds duplicates that answer")
    func addWhileAnotherFavoriteIsSilent() async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let silent = try GalleryFixtureBuilder.makeFolder("silent", in: root)
        let existing = try GalleryFixtureBuilder.makeFolder("existing", in: root)
        let candidate = try GalleryFixtureBuilder.makeFolder("candidate", in: root)

        let gate = SpyBookmarkGate()
        gate.silence(["silent"])
        defer { gate.answer() }

        let model = makeModel(settingsDir: root, gate: gate)
        model.updateGallerySettings {
            $0.favoriteFolders = [
                FavoriteFolder(bookmark: gate.makeBookmark(for: silent), displayName: "silent"),
                FavoriteFolder(bookmark: gate.makeBookmark(for: existing), displayName: "existing"),
            ]
        }

        // Healthy folder succeeds without waiting for silent favorite
        await model.addFolderToFavoritesAsync(candidate, timeout: .milliseconds(150))
        #expect(model.settings.favoriteFolders.map(\.displayName) == ["silent", "existing", "candidate"])

        // Duplicate among responding favorites is still detected
        await model.addFolderToFavoritesAsync(existing, timeout: .milliseconds(150))
        #expect(model.settings.favoriteFolders.count == 3)
        #expect(model.gallery.notice?.text == model.localized("favorites.error.duplicate"))

        // Duplicate scan used non-mounting resolution
        #expect(gate.resolveCalls.allSatisfy { !$0.connectsVolume })
    }

    @Test("Reauthorizing a favorite while another favorite is silent holds nothing and updates in place")
    func reauthorizeWhileAnotherFavoriteIsSilent() async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let silent = try GalleryFixtureBuilder.makeFolder("silent", in: root)
        let oldFolder = try GalleryFixtureBuilder.makeFolder("oldFolder", in: root)
        let newFolder = try GalleryFixtureBuilder.makeFolder("newFolder", in: root)

        let gate = SpyBookmarkGate()
        gate.silence(["silent"])
        defer { gate.answer() }

        let model = makeModel(settingsDir: root, gate: gate)
        let targetID = UUID()
        model.updateGallerySettings {
            $0.favoriteFolders = [
                FavoriteFolder(bookmark: gate.makeBookmark(for: silent), displayName: "silent", state: .ok),
                FavoriteFolder(id: targetID, bookmark: gate.makeBookmark(for: oldFolder), displayName: "oldFolder", state: .unresolvable),
            ]
        }

        await model.reauthorizeFavoriteAsync(id: targetID, with: newFolder, timeout: .milliseconds(150))

        #expect(model.settings.favoriteFolders.count == 2)
        #expect(model.settings.favoriteFolders[0].displayName == "silent")
        #expect(model.settings.favoriteFolders[1].id == targetID)
        #expect(model.settings.favoriteFolders[1].displayName == "newFolder")
        #expect(model.settings.favoriteFolders[1].state == .ok)
    }

    @Test("Adding a subfolder favorite creates bookmark off the main actor")
    func addSubfolderRunsOffMainActor() async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let subfolder = try GalleryFixtureBuilder.makeFolder("sub", in: root)

        let gate = SpyBookmarkGate()
        let model = makeModel(settingsDir: root, gate: gate)

        await model.addFolderToFavoritesAsync(subfolder, timeout: .milliseconds(200))

        #expect(model.settings.favoriteFolders.map(\.displayName) == ["sub"])
        #expect(gate.createSavedCalls == ["sub"])
        #expect(gate.createSavedOnMainThread == [false])
    }

    @Test("Concurrent settings change during favorite refresh or add is preserved")
    func concurrentSettingsChangePreserved() async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try GalleryFixtureBuilder.makeFolder("slowFav", in: root)

        let gate = SpyBookmarkGate()
        gate.silence(["slowFav"])
        let started = AsyncStream<Void>.makeStream()
        gate.onResolveStarted { name in
            if name == "slowFav" { started.continuation.yield() }
        }

        let model = makeModel(settingsDir: root, gate: gate)
        model.updateGallerySettings {
            $0.locale = .en
            $0.favoriteFolders = [
                FavoriteFolder(bookmark: gate.makeBookmark(for: folder), displayName: "slowFav", state: .unresolvable),
            ]
        }

        let refreshTask = Task {
            await model.refreshFavoriteStates(timeout: .seconds(2))
        }
        for await _ in started.stream { break }

        // Concurrent settings change while refresh is awaiting disk lookup
        model.updateGallerySettings { $0.locale = .ko }
        gate.answer()
        await refreshTask.value

        #expect(model.settings.locale == .ko)
        #expect(model.settings.favoriteFolders[0].state == .ok)
    }

    @Test("Explicit resolvedFavoriteAsync allows mounting (connectsVolume == true)")
    func explicitFavoriteOpenAllowsMounting() async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try GalleryFixtureBuilder.makeFolder("nas", in: root)

        let gate = SpyBookmarkGate()
        let model = makeModel(settingsDir: root, gate: gate)
        let favID = UUID()
        model.updateGallerySettings {
            $0.favoriteFolders = [FavoriteFolder(id: favID, bookmark: gate.makeBookmark(for: folder), displayName: "nas")]
        }

        let resolved = await model.resolvedFavoriteAsync(id: favID, timeout: .milliseconds(200))
        #expect(resolved?.lastPathComponent == "nas")
        #expect(gate.resolveCalls.contains(where: { $0.name == "nas" && $0.connectsVolume }))
    }
}
