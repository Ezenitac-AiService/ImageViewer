import Foundation
import ImageViewerCore
import Synchronization

/// How the app looks at locations. Tests put a volume that never answers here.
struct LocationAccess: Sendable {
    /// The folder of a stored bookmark; the flag allows connecting its volume.
    var folder: @Sendable (Data, Bool) -> StoredFolder = { MacBookmarkStore().folder(of: $0, connectsVolume: $1) }
    /// The item of a saved tab below that folder.
    var item: @Sendable (SavedWindowList.Tab, URL) -> (url: URL?, state: LocationState) = { SavedWindowList.resolve($0, root: $1) }
    /// A location that the app knows already.
    var state: @Sendable (URL, SavedWindowList.Tab.Kind) -> LocationState = { .of($0, isFolder: $1 == .folder) }
    /// App-side bookmark creation (security-scoped for saving, plain for handing to `FileReaderService.xpc`),
    /// and canonicalization (`027` contract C4).
    var bookmark: @Sendable (URL) throws -> Data = { try MacBookmarkStore().createBookmark(for: $0) }
    var plainBookmark: @Sendable (URL) throws -> Data = {
        try $0.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }
    var canonicalize: @Sendable (URL) -> URL = { ContainerLocation.canonicalize($0) }
    /// App-side favorite resolution and security-scope start/end (`027` contract C4, research R3).
    var resolveFavorite: @Sendable (Data, Bool) throws -> ResolvedFolderBookmark = { data, connectsVolume in
        let options: URL.BookmarkResolutionOptions = connectsVolume
            ? [.withSecurityScope]
            : [.withSecurityScope, .withoutUI, .withoutMounting]
        var isStale = false
        let url = try URL(resolvingBookmarkData: data, options: options, relativeTo: nil, bookmarkDataIsStale: &isStale)
        return ResolvedFolderBookmark(url: url, isStale: isStale)
    }
    var startAccess: @Sendable (URL) -> Bool = { $0.startAccessingSecurityScopedResource() }
    var stopAccess: @Sendable (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }

    /// Reader questions routed to `FileReaderService.xpc` (`027` R3, T006).
    var itemKind: @Sendable (Data, String, @escaping @Sendable (Result<(kind: DiskItemKind, canonicalPath: String, canonicalRoot: String), DiskReadingError>) -> Void) -> Void = {
        FileReaderClient.shared.itemKind(bookmark: $0, targetPath: $1, completion: $2)
    }
    var listFolder: @Sendable (Data, String, Bool, NaturalSortMode, @escaping @Sendable (Result<DiskReadingListingReply, DiskReadingError>) -> Void) -> Void = {
        FileReaderClient.shared.listFolder(bookmark: $0, targetPath: $1, recursive: $2, sortMode: $3, completion: $4)
    }
    var openFile: @Sendable (Data, String, @escaping @Sendable (Result<(handle: FileHandle, snapshot: DiskFileSnapshot, copyID: UInt64), DiskReadingError>) -> Void) -> Void = {
        FileReaderClient.shared.openFile(bookmark: $0, targetPath: $1, completion: $2)
    }
    var releaseFileCopy: @Sendable (UInt64) -> Void = {
        FileReaderClient.shared.releaseFileCopy(copyID: $0)
    }
    var fileState: @Sendable (Data, String, @escaping @Sendable (Result<DiskFileState, DiskReadingError>) -> Void) -> Void = {
        FileReaderClient.shared.fileState(bookmark: $0, targetPath: $1, completion: $2)
    }
    var readLeadingBytes: @Sendable (Data, String, Int, @escaping @Sendable (Result<Data, DiskReadingError>) -> Void) -> Void = {
        FileReaderClient.shared.readLeadingBytes(bookmark: $0, targetPath: $1, maxBytes: $2, completion: $3)
    }
    var folderSize: @Sendable (Data, String, @escaping @Sendable (Result<Int64, DiskReadingError>) -> Void) -> Void = {
        FileReaderClient.shared.folderSize(bookmark: $0, targetPath: $1, completion: $2)
    }
    var endAccess: @Sendable (UInt64) -> Void = {
        FileReaderClient.shared.endAccess(accessID: $0)
    }
}

/// The folder of one bookmark for all tabs that share it: the first check resolves it, the others wait for that
/// on their own threads.
final class SharedFolder: Sendable {
    private let folder = Mutex<StoredFolder?>(nil)

    func value(_ resolve: () -> StoredFolder) -> StoredFolder {
        folder.withLock { known in
            if let known { return known }
            let found = resolve()
            known = found
            return found
        }
    }
}

/// Looks whether the locations of tabs can be opened (`019` FR-008, FR-008a, data-model §3, R9). A look can take any
/// time on a network volume or a file provider. Each one gets a thread of its own, because looks that never end
/// would stop all other tasks in Swift's shared thread pool. At most one runs for each location.
@MainActor
final class LocationChecks {
    /// All locations of a start together.
    @MainActor static var startLimit = Duration.milliseconds(200)
    /// A tab that is shown, and `⌘⇧T`.
    static let shownLimit = Duration.seconds(2)
    /// The end of the app, for all tabs together (`019` T173).
    static let quitLimit = Duration.seconds(2)
    /// Most waits have ended by then (research R18).
    static let announcedAfter = Duration.seconds(1)

    enum Answer: Sendable {
        case available(ClosedTabRecord)
        case missing(MissingLocation.Reason, nearestParent: URL?)
    }

    private enum Finding: Sendable {
        case available(StoredFind?)
        case missing(MissingLocation.Reason, nearestParent: URL?, bookmarkGone: Bool = false)
    }

    /// What a stored bookmark led to. `allowed` carries the access.
    private struct StoredFind: Sendable { let url, allowed, root: URL }

    private struct Key: Hashable { let path: String, kind: SavedWindowList.Tab.Kind, bookmark: Data? }
    private struct Asker {
        let place: ClosedTabRecord
        let connectsVolume: Bool
        let answer: @MainActor (Answer) -> Void
    }

    let access: LocationAccess
    let volumes: MountedVolumes
    private let grants: FolderAccessRegistry
    private var running: [Key: (connectsVolume: Bool, askers: [Asker])] = [:]
    var runningCount: Int { running.count }
    /// The bookmarks of the last run by the path of the folder that they led to.
    private var lastBookmarks: [String: Data] = [:]

    init(access: LocationAccess = LocationAccess(), grants: FolderAccessRegistry, volumes: MountedVolumes = MountedVolumes()) {
        self.access = access
        self.grants = grants
        self.volumes = volumes
    }

    /// Calls `answer` once, whenever the location answers. The caller sets its own time limit.
    func check(_ place: ClosedTabRecord, connectsVolume: Bool, folder: SharedFolder = SharedFolder(),
               answer: @escaping @MainActor (Answer) -> Void) {
        let stored = (place.grant as? TabAccess)?.stored
        let key = Key(path: place.url.path, kind: place.kind, bookmark: stored?.bookmark)
        let asker = Asker(place: place, connectsVolume: connectsVolume && stored != nil, answer: answer)
        guard running[key] == nil else {
            running[key]?.askers.append(asker)
            return
        }
        running[key] = (connectsVolume, [asker])
        let access = access
        let volumes = volumes
        let thread = Thread { [weak self] in
            // `place` holds the access of a known location until the look has ended.
            let finding = Self.look(at: place, stored: stored, folder: folder, connectsVolume: connectsVolume, access: access, volumes: volumes)
            Task { @MainActor in self?.finish(key, finding) }
        }
        thread.name = "Location check"
        thread.start()
    }

    /// The answer within `limit`, or `noAnswer`.
    func answer(for place: ClosedTabRecord, connectsVolume: Bool, within limit: Duration) async -> Answer {
        await withCheckedContinuation { continuation in
            var isOpen = true
            func finish(_ answer: Answer) {
                guard isOpen else { return }
                isOpen = false
                continuation.resume(returning: answer)
            }
            check(place, connectsVolume: connectsVolume) { finish($0) }
            Task {
                try? await Task.sleep(for: limit)
                finish(.missing(.noAnswer, nearestParent: nil))
            }
        }
    }

    private func finish(_ key: Key, _ finding: Finding) {
        guard let (connected, askers) = running.removeValue(forKey: key) else { return }
        for asker in askers {
            switch finding {
            case .missing(.noAnswer, _, _) where asker.connectsVolume && !connected:
                // It joined a look of the start, which connects no volume.
                check(asker.place, connectsVolume: true, answer: asker.answer)
            case .missing(let reason, let parent, let bookmarkGone):
                if bookmarkGone { forgetBookmark(of: asker.place.url) }
                asker.answer(.missing(reason, nearestParent: parent))
            case .available(nil): asker.answer(.available(asker.place))
            case .available(let found?): asker.answer(.available(record(asker.place, at: found)))
            }
        }
    }

    /// A saved tab with the access of its bookmark.
    private func record(_ place: ClosedTabRecord, at found: StoredFind) -> ClosedTabRecord {
        if let bookmark = (place.grant as? TabAccess)?.stored?.bookmark {
            for url in [found.root, found.allowed] { lastBookmarks[url.path] = bookmark }
        }
        let isAlone = found.url == found.root && place.kind != .folder
        let access = TabAccess(grant: grants.grant(for: found.allowed), root: isAlone ? nil : found.root)
        return ClosedTabRecord(url: found.url, kind: place.kind, currentItemID: place.currentItemID, viewMode: place.viewMode, grant: access)
    }

    /// The user gave access to `url` in this run. Another folder can have had its path when the app started, and its bookmark would
    /// lead there (`019` T149).
    func forgetBookmark(of url: URL, canonicalPath: String? = nil) {
        guard !lastBookmarks.isEmpty else { return }
        lastBookmarks[url.path] = nil
        lastBookmarks[canonicalPath ?? ContainerLocation.normalizeCanonicalPath(url.path)] = nil
    }

    // MARK: Quitting (T173)

    /// A folder with a bookmark, as it is saved, and the paths below it without symlinks.
    struct SavedFolder: Sendable {
        let bookmark: Data?
        let path: String
        /// By the path that the tab shows.
        let items: [String: String]
    }

    /// Asks the reader which folders of `tabs` are gone, all side by side and within `quitLimit`, and takes each
    /// saved bookmark from `PlaceAccess.saved` (or `lastBookmarks` for restored tabs). Never creates a bookmark at
    /// quit, and omits only folders confirmed missing (`027` T058, FR-004, R6).
    func savedFolders(of tabs: [(folder: URL, place: ClosedTabRecord)]) -> [String: SavedFolder] {
        let shared = Answers()
        let group = DispatchGroup()
        let access = access
        let limitMs = Int(Self.quitLimit / .milliseconds(1))
        let folders = Dictionary(grouping: tabs, by: \.folder.path)
        var keptBookmarks: [String: Data] = [:]
        for (path, tabs) in folders {
            guard let folder = tabs.first?.folder else { continue }
            let places = tabs.map(\.place)  // they hold the access to the folder
            let placeAccess = places.compactMap { ($0.grant as? TabAccess)?.placeAccess }.first
            let savedBookmark = (placeAccess?.saved).flatMap { $0.isEmpty ? nil : $0 } ?? lastBookmarks[path]
            if let savedBookmark { keptBookmarks[path] = savedBookmark }
            let readerBookmark = placeAccess?.forReader ?? savedBookmark
            let defaultItems = Dictionary(places.map { ($0.url.path, $0.url.path) }) { first, _ in first }
            guard let readerBookmark else {
                shared.add(SavedFolder(bookmark: nil, path: path, items: defaultItems), for: path)
                continue
            }
            group.enter()
            let thread = Thread {
                let done = DispatchSemaphore(value: 0)
                let rootBox = Mutex<String>(path)
                let goneBox = Mutex<Bool>(false)
                let canonicalBox = Mutex<[String: String]>(defaultItems)
                access.itemKind(readerBookmark, folder.path) { result in
                    switch result {
                    case .success(let info):
                        rootBox.withLock { $0 = info.canonicalRoot }
                    case .failure(.notFound):
                        goneBox.withLock { $0 = true }
                    case .failure(.bookmarkUnresolvable):
                        if let savedBookmark, case .gone = access.folder(savedBookmark, false) {
                            goneBox.withLock { $0 = true }
                        }
                    case .failure:
                        break
                    }
                    done.signal()
                }
                _ = done.wait(timeout: .now() + .milliseconds(limitMs))
                let isGone = goneBox.withLock { $0 }
                let root = rootBox.withLock { $0 }
                if isGone {
                    shared.add(SavedFolder(bookmark: nil, path: root, items: defaultItems), for: path)
                } else {
                    // Canonicalize each distinct item path under the folder only when the folder answered.
                    var items = canonicalBox.withLock { $0 }
                    if root != path {
                        items = Dictionary(places.map { place in
                            if place.url.path == path {
                                return (place.url.path, root)
                            }
                            if place.url.path.hasPrefix(path + "/") {
                                let suffix = String(place.url.path.dropFirst(path.count + 1))
                                return (place.url.path, root + "/" + suffix)
                            }
                            return (place.url.path, place.url.path)
                        }) { first, _ in first }
                    }
                    shared.add(SavedFolder(bookmark: savedBookmark, path: root, items: items), for: path)
                }
                group.leave()
            }
            thread.name = "Saving a folder"
            thread.qualityOfService = .userInteractive
            thread.start()
        }
        _ = group.wait(timeout: .now() + .milliseconds(Int(Self.quitLimit / .milliseconds(1))))
        var found = shared.all
        for (path, tabs) in folders where found[path] == nil {
            let items = Dictionary(tabs.map { ($0.place.url.path, $0.place.url.path) }) { first, _ in first }
            found[path] = SavedFolder(bookmark: keptBookmarks[path], path: path, items: items)
        }
        return found
    }

    /// What the threads have found so far. One that answers too late changes nothing any more.
    private final class Answers: Sendable {
        private let found = Mutex<[String: SavedFolder]>([:])
        var all: [String: SavedFolder] { found.withLock { $0 } }
        func add(_ folder: SavedFolder, for path: String) { found.withLock { $0[path] = folder } }
    }

    // MARK: On the thread of the check

    private nonisolated static func look(at place: ClosedTabRecord, stored: StoredTab?, folder: SharedFolder, connectsVolume: Bool,
                                         access: LocationAccess, volumes: MountedVolumes) -> Finding {
        volumes.refresh()
        func normalized(_ state: LocationState, for url: URL) -> LocationState {
            (state == .notFound && volumes.isDisconnectedMount(for: url)) ? .noAnswer : state
        }
        func missing(_ state: LocationState, _ url: URL, bookmark: Data? = nil) -> Finding {
            switch normalized(state, for: url) {
            case .unreadable: .missing(.unreadable, nearestParent: nearestFolder(above: url, bookmark: bookmark, access: access))
            case .noAnswer: .missing(.noAnswer, nearestParent: nil)  // its folders do not answer either
            case .available, .notFound: .missing(.notFound, nearestParent: nearestFolder(above: url, bookmark: bookmark, access: access))
            }
        }
        guard let stored else {
            let state = normalized(access.state(place.url, place.kind), for: place.url)
            return state == .available ? .available(nil) : missing(state, place.url)
        }
        switch folder.value({ access.folder(stored.bookmark, connectsVolume) }) {
        case .gone: return .missing(.notFound, nearestParent: nearestFolder(above: place.url, bookmark: stored.bookmark, access: access), bookmarkGone: true)
        case .notConnected: return missing(.noAnswer, place.url)
        case .found(let allowed):
            let hasAccess = allowed.startAccessingSecurityScopedResource()
            defer { if hasAccess { allowed.stopAccessingSecurityScopedResource() } }
            let root = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(allowed.path), isDirectory: true)
            let found = access.item(stored.tab, root)
            guard let url = found.url else { return missing(found.state, SavedWindowList.expectedURL(stored.tab, root: root) ?? root, bookmark: stored.bookmark) }
            return .available(StoredFind(url: url, allowed: allowed, root: root))
        }
    }

    private nonisolated static func nearestFolder(above url: URL, bookmark: Data?, access: LocationAccess) -> URL? {
        guard let bookmark, !bookmark.isEmpty else {
            return nearestFolder(above: url)
        }
        var candidate = url.deletingLastPathComponent()
        while candidate.path != "/" {
            let done = DispatchSemaphore(value: 0)
            let outcomeBox = Mutex<Result<(kind: DiskItemKind, canonicalPath: String, canonicalRoot: String), DiskReadingError>?>(nil)
            access.itemKind(bookmark, candidate.path) { result in
                outcomeBox.withLock { $0 = result }
                done.signal()
            }
            done.wait()
            switch outcomeBox.withLock({ $0 }) {
            case .success(let info) where info.kind == .folder:
                return candidate
            case .failure(.serviceUnavailable), .failure(.bookmarkUnresolvable), .none:
                return nearestFolder(above: url)
            case .failure(.pathEscapeRejected):
                return nil
            case .success, .failure:
                candidate = candidate.deletingLastPathComponent()
            }
        }
        return nil
    }

    /// The nearest folder above `url` that exists, or `nil` when that is only `/`.
    nonisolated static func nearestFolder(above url: URL) -> URL? {
        var parent = url.deletingLastPathComponent()
        var isFolder: ObjCBool = false
        while !(FileManager.default.fileExists(atPath: parent.path, isDirectory: &isFolder) && isFolder.boolValue), parent.path != "/" {
            parent = parent.deletingLastPathComponent()
        }
        return parent.path == "/" ? nil : parent
    }

    /// The nearest existing folder above `url` checked through `PlaceReader` without touching the disk
    /// on the main actor (`027` T021).
    nonisolated static func nearestFolder(above url: URL, bookmark: Data?, using reader: PlaceReader) async -> URL? {
        guard let bookmark, !bookmark.isEmpty else { return nil }
        var candidate = url.deletingLastPathComponent()
        while candidate.path != "/" {
            let isFolder = await withCheckedContinuation { continuation in
                reader.access.itemKind(bookmark, candidate.path) { result in
                    switch result {
                    case .success(let info):
                        continuation.resume(returning: info.kind == .folder)
                    case .failure:
                        continuation.resume(returning: false)
                    }
                }
            }
            if isFolder { return candidate }
            candidate = candidate.deletingLastPathComponent()
        }
        return nil
    }
}
