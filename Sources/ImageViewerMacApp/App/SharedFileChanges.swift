import AppKit
import Foundation
import ImageViewerCore
import ObjectiveC
import SwiftUI
import Synchronization

/// Tracks an in-flight folder refresh (`027` `data-model.md` `FolderRefresh`, T023).
struct FolderRefresh: Sendable {
    var request: Int = 0
    var readingSince: ContinuousClock.Instant?
    var isNoticeVisible: Bool = false
    var isWaitingAnnouncementPending: Bool = false
    var hasReported: Bool = false
    var waiterID: UInt64?
    var cancelWait: (@Sendable () -> Void)?
}

private nonisolated(unsafe) var folderRefreshKey: UInt8 = 0
private nonisolated(unsafe) var heldVolumeLockKeysKey: UInt8 = 0

private final class FolderRefreshBox {
    var value = FolderRefresh()
}

private final class HeldVolumeLockKeysBox {
    var value: [VolumeLockKey]?
}

/// The folder or archive of a window is gone: another window trashed or moved it (`019`, spec Edge
/// Case "Deleted current folder").
public struct MissingLocation: Equatable, Sendable {
    /// Why it is not shown. Each reason has a text of its own, and none claims more than the app knows (T114).
    public enum Reason: Equatable, Sendable {
        /// Moved, renamed, or trashed by an operation of the app.
        case changedInApp
        case notFound
        case unreadable
        /// It did not answer in time, or its volume is not connected.
        case noAnswer

        var textKey: String {
            switch self {
            case .changedInApp: "missing.message"
            case .notFound: "missing.notFound"
            case .unreadable: "missing.unreadable"
            case .noAnswer: "missing.noAnswer"
            }
        }
    }

    public let name: String
    public let reason: Reason
    /// Decides whether an item that appears there is the same one (T098).
    var watch: FileWatch
    var path: String { watch.path }
    /// The nearest folder above it that still exists.
    public let nearestParent: URL?
    /// The item shown before, or `nil` when there was none.
    var currentItemID: String?
}

/// `FolderChange.path(of:)` for many items: each folder is resolved once, and the paths are cut as
/// strings, because taking 10,000 URLs apart holds the main actor too long.
struct CanonicalPaths {
    private var folders: [String: String] = [:]
    private var last: (folder: String, prefix: String) = ("", "/")

    init(knownFolders: [String: String] = [:]) {
        self.folders = knownFolders
    }

    mutating func path(of url: URL) -> String {
        path(ofPath: url.path)
    }

    mutating func path(ofPath path: String) -> String {
        guard let slash = path.utf8.lastIndex(of: UInt8(ascii: "/")) else {
            return ContainerLocation.normalizeCanonicalPath(path)
        }
        let folder = path[..<slash]
        if folder != last.folder {
            let key = String(folder)
            let normalized = ContainerLocation.normalizeCanonicalPath(key.isEmpty ? "/" : key)
            let prefix: String
            if let known = folders[key] {
                prefix = known
            } else if let known = folders[normalized] {
                prefix = known
                folders[key] = known
            } else {
                prefix = FolderChange.join(ContainerLocation.canonicalize(URL(fileURLWithPath: normalized, isDirectory: true)).path, "")
                folders[key] = prefix
                folders[normalized] = prefix
            }
            last = (key, prefix)
        }
        return last.prefix + path[path.utf8.index(after: slash)...]
    }
}

/// The files that an open prompt or the Undo step is about, each followed by a `FileWatch` (T099).
struct WatchedFiles: Sendable {
    private(set) var paths: [String]
    private var watches: [FileWatch]

    init(_ urls: [URL] = [], knownFolders: [String: String] = [:]) {
        var canonical = CanonicalPaths(knownFolders: knownFolders)
        paths = urls.map(\.path)
        watches = urls.map { FileWatch(path: canonical.path(of: $0)) }
    }

    mutating func apply(_ change: FolderChange) {
        if !watches.isEmpty { FileWatch.apply(change, to: &watches) }
    }

    /// The paths, as given, of the files that are still the same ones.
    var present: Set<String> { Set(zip(paths, watches).lazy.filter { $1.isPresent }.map { $0.0 }) }
    /// The cards of these files that are still the same ones, in one pass over cards that are in the
    /// order of `ids`. Sets of 10,000 names would hold the main actor longer.
    func presentItems(of cards: [BrowserItem], ids: [String]) -> [BrowserItem] {
        guard ids.count == paths.count else { return [] }
        var items: [BrowserItem] = []
        items.reserveCapacity(ids.count)
        var next = 0
        for card in cards where next < ids.count && card.id == ids[next] {
            if watches[next].isPresent,
               card.url.path == paths[next] || ContainerLocation.normalizeCanonicalPath(card.url.path) == watches[next].path {
                items.append(card)
            }
            next += 1
        }
        return items
    }
    var areAllPresent: Bool { watches.allSatisfy(\.isPresent) }
}

/// One file operation at a time, and its result in every window (`019` FR-004, FR-005, contract C4).
extension MacViewerModel {
    // MARK: The lock

    private var heldVolumeLockKeys: [VolumeLockKey]? {
        get { (objc_getAssociatedObject(self, &heldVolumeLockKeysKey) as? HeldVolumeLockKeysBox)?.value }
        set {
            if let existing = objc_getAssociatedObject(self, &heldVolumeLockKeysKey) as? HeldVolumeLockKeysBox {
                existing.value = newValue
            } else if newValue != nil {
                let box = HeldVolumeLockKeysBox()
                box.value = newValue
                objc_setAssociatedObject(self, &heldVolumeLockKeysKey, box, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }
        }
    }

    /// Resolves the `VolumeLockKey` for `url` using this model's `mountedVolumes`.
    func volumeLockKey(for url: URL) -> VolumeLockKey {
        VolumeLockKey.resolve(for: url, in: mountedVolumes)
    }

    /// Resolves the `VolumeLockKey` for the currently active folder, archive, or file location.
    var activeVolumeLockKey: VolumeLockKey {
        switch session.accessMode {
        case .folder(let root, _):
            return volumeLockKey(for: root)
        case .archive(let url, _):
            return volumeLockKey(for: url)
        case .singleFile(let url):
            return volumeLockKey(for: url)
        }
    }

    /// Why file commands are off here, or `nil`: the list of a returned tab is being updated, or another
    /// window changes files on the same volume.
    public var fileCommandBlockedReason: String? { fileCommandBlockedKey.map(localized) }

    private var fileCommandBlockedKey: String? {
        if isCatchingUp { return "tab.updating" }
        return context.fileLock.isHeld(byOtherThan: id, on: activeVolumeLockKey) ? "batch.busyElsewhere" : nil
    }

    /// Explains a refused file command. Returns `true` when it was refused.
    func refuseWhileOthersWork() -> Bool {
        guard let key = fileCommandBlockedKey else { return false }
        diagnostic = .key(key)
        return true
    }

    /// Claims the right to change files on the active volume key. Every `true` needs one `endFileOperation()`.
    func beginFileOperation() -> Bool {
        beginFileOperation(on: [activeVolumeLockKey])
    }

    /// Claims the right to change files on the specified volume keys. Every `true` needs one `endFileOperation()`.
    func beginFileOperation(on keys: [VolumeLockKey]) -> Bool {
        guard !refuseWhileOthersWork(), !refuseWhileOpeningArchive() else { return false }
        let targetKeys = keys.isEmpty ? [activeVolumeLockKey] : Array(Set(keys)).sorted()
        guard context.fileLock.acquire(by: id, on: targetKeys) else {
            diagnostic = .key("batch.busy")
            return false
        }
        heldVolumeLockKeys = targetKeys
        gallery.giveUpLooks()
        return true
    }

    func endFileOperation() {
        let keys = heldVolumeLockKeys ?? [activeVolumeLockKey]
        heldVolumeLockKeys = nil
        context.fileLock.release(by: id, on: keys)
    }

    func endFileOperation(on keys: [VolumeLockKey]) {
        let targetKeys = keys.isEmpty ? (heldVolumeLockKeys ?? [activeVolumeLockKey]) : Array(Set(keys)).sorted()
        heldVolumeLockKeys = nil
        context.fileLock.release(by: id, on: targetKeys)
    }

    // MARK: Telling the others

    /// Reports what an operation of this window did: to its own prompts and Undo step, also when no
    /// other window is open, and to the other windows.
    /// Known canonical folder prefixes for disk-free `CanonicalPaths` lookup (`027` T010).
    var knownCanonicalFolders: [String: String] {
        guard let shownPlace else { return [:] }
        var map: [String: String] = [shownPlace.path: FolderChange.join(shownPlace.path, "")]
        map[shownPlace.rootPath] = FolderChange.join(shownPlace.rootPath, "")
        return map
    }

    @discardableResult
    func publishChange(directories: [URL] = [], removed: [URL] = [], renamed: [URL: URL] = [:], added: [URL] = [],
                       tags: [URL: Set<FinderColorTag>] = [:], changesContainers: Bool = false,
                       undoes: OperationID? = nil) -> FolderChange {
        let change = Self.makeChange(directories: directories, removed: removed, renamed: renamed, added: added, tags: tags,
                                     changesContainers: changesContainers, origin: id, undoes: undoes,
                                     knownFolders: knownCanonicalFolders)
        publish(change)
        return change
    }

    func publish(_ change: FolderChange) {
        applyOwnChange(change)
        context.publish(change)
    }

    /// Tells the other windows about a batch, whose own window has applied it already. Call it before the
    /// operation gives the file lock back.
    func tellOthers(_ change: FolderChange) async {
        isFinishingOperation = true  // this window keeps its location until then
        defer { isFinishingOperation = false }
        await context.publishInTurns(change)
    }

    /// The part of this window: its prompts, selection, details, and Undo step.
    func applyOwnChange(_ change: FolderChange) {
        updateWatches(for: change)
        updateSelection(for: change)
        updateDetails(for: change)
        updateFolderPreviews(for: change)
        let settleKeys: [VolumeLockKey]
        if let held = heldVolumeLockKeys {
            settleKeys = held
        } else if context.fileLock.owner(on: .unknownFallback) == id {
            settleKeys = [.unknownFallback]
        } else {
            settleKeys = [activeVolumeLockKey]
        }
        context.fileLock.settle(on: settleKeys)
        // Files that this window put into a subfolder it lists (`019` T106). Without subfolders its own
        // operations never add a file that the list does not have already.
        if case .folder = session.accessMode, let root = listedRootPath, isRecursiveEffective,
           change.needsRelisting(root: root, recursive: true) {
            relistCurrentFolder()
        }
    }

    /// The card of a folder shows its first images, so it follows a change inside that folder (T111).
    private func updateFolderPreviews(for change: FolderChange) {
        guard case .folder = session.accessMode, let root = canonicalListRoot else { return }
        scanCoordinator.refreshPreviews(of: Set(change.touchedFolders.lazy.filter { FolderChange.isDirectChild($0, of: root) }
            .map { FolderChange.relative($0, to: root) }))
    }

    /// Takes files that Undo moved away from a listed subfolder out of the list (`019` T106).
    func removeLeftEntries(_ change: FolderChange) {
        guard case .folder = session.accessMode, let root = listedRootPath, isRecursiveEffective else { return }
        let ids = Set(change.removed.lazy.filter { FolderChange.contains($0, in: root) }.map { FolderChange.relative($0, to: root) })
        guard !ids.isEmpty else { return }
        thumbnailCoordinator.purgeThumbnails(for: ids)
        session.removeEntries(ids: ids)
    }

    /// For an operation on many items: the change, and the files its Undo step follows, made off the
    /// main actor. The window opens nothing else until they are there.
    func prepareChange(directories: [URL] = [], removed: [URL], added: [URL], changesContainers: Bool, undoes: OperationID? = nil,
                       following files: [URL] = []) async -> (change: FolderChange, files: WatchedFiles) {
        isFinishingOperation = true
        defer { isFinishingOperation = false }
        let origin = id
        let known = knownCanonicalFolders
        return await Task.detached(priority: .userInitiated) {
            (Self.makeChange(directories: directories, removed: removed, added: added, changesContainers: changesContainers,
                             origin: origin, undoes: undoes, knownFolders: known),
             WatchedFiles(files, knownFolders: known))
        }.value
    }

    nonisolated static func makeChange(
        directories: [URL], removed: [URL], renamed: [URL: URL] = [:], added: [URL], tags: [URL: Set<FinderColorTag>] = [:],
        changesContainers: Bool, origin: UUID, undoes: OperationID?, knownFolders: [String: String] = [:]
    ) -> FolderChange {
        var canonical = CanonicalPaths(knownFolders: knownFolders)
        func path(_ url: URL) -> String { canonical.path(of: url) }
        let directoryPaths: Set<String> = Set(directories.map { url in
            let normalized = ContainerLocation.normalizeCanonicalPath(url.path)
            if knownFolders[normalized] != nil { return normalized }
            return ContainerLocation.canonicalize(url).path
        })
        return FolderChange(
            directories: directoryPaths,
            removed: Set(removed.map(path)),
            renamed: Dictionary(renamed.map { (path($0), path($1)) }, uniquingKeysWith: { a, _ in a }),
            added: Set(added.map(path)),
            tags: Dictionary(tags.map { (path($0), $1) }, uniquingKeysWith: { a, _ in a }),
            changesContainers: changesContainers,
            origin: origin,
            undoes: undoes
        )
    }

    private func updateWatches(for change: FolderChange) {
        promptFiles.apply(change)
        undoFiles.apply(change)
        archiveOpening?.watch.apply(change)
    }

    // MARK: A change made elsewhere

    func receive(_ change: FolderChange) {
        guard change.origin != id, !change.isEmpty else { return }
        if change.changesContainers { folderTreeRevision += 1 }
        updateWatches(for: change)
        if missingLocation != nil {
            missingLocation?.watch.apply(change)
            if !isOpeningArchive { reopenReturnedLocation() }
            return
        }
        updateRenamePrompt(for: change)
        switch session.accessMode {
        case .folder(let root, _):
            let rootPath = listedRootPath ?? ContainerLocation.normalizeCanonicalPath(root.path)
            guard !change.removes(rootPath) else { return loseLocation(root, path: rootPath, by: change) }
            let gone = change.goneItems(in: rootPath)
            updateDetails(for: change, gone: gone)
            applyToList(change, gone: gone)
            updateFolderPreviews(for: change)
            if change.needsRelisting(root: rootPath, recursive: isRecursiveEffective) {
                relistCurrentFolder()
            } else if change.changesContainers, change.removed.contains(where: { FolderChange.isDirectChild($0, of: rootPath) }) {
                if isTabHidden { isListStale = true } else { Task { await rescanCards() } }
            }
        case .archive(let url, _):
            let path = shownPlace?.path ?? FolderChange.path(of: url)
            if change.removes(path) { loseLocation(url, path: path, by: change) }
        case .singleFile(let url):
            let path = shownPlace.map { FolderChange.join($0.path, url.lastPathComponent) } ?? FolderChange.path(of: url)
            if change.removes(path) {
                loseLocation(url, path: path, by: change)
            } else if let renamed = change.renamed[path] {
                followSingleFileRename(url, to: (renamed as NSString).lastPathComponent)
            }
        }
    }

    /// A Rename prompt belongs to one file: it follows that file, and closes when the file is gone.
    private func updateRenamePrompt(for change: FolderChange) {
        guard isRenamePresented, let target = renameTarget else { return }
        var canonical = CanonicalPaths(knownFolders: knownCanonicalFolders)
        let path = canonical.path(of: target.url)
        if change.removes(path) {
            cancelRename(reloadVideo: false)
            diagnostic = .key("error.trashMissing")
        } else if let renamed = change.renamed[path] {
            let name = (renamed as NSString).lastPathComponent
            renameTarget = target.relocated(to: target.url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: false))
        }
    }

    private func applyToList(_ change: FolderChange, gone: FolderChange.GoneItems) {
        let root = gone.root
        for (path, tags) in change.tags where FolderChange.contains(path, in: root) {
            let id = FolderChange.relative(path, to: root)
            entryTags[id] = tags
            scanCoordinator.updateContainerTags([id: tags])
        }
        guard !change.removed.isEmpty || !change.renamed.isEmpty else { return }
        updateSelection(for: change, gone: gone)
        guard !session.entries.isEmpty else { return }
        let result = change.apply(to: session.entries, currentIndex: session.currentIndex, gone: gone)
        guard !result.removedIDs.isEmpty || !result.renamedIDs.isEmpty else { return }
        thumbnailCoordinator.purgeThumbnails(for: result.removedIDs.union(result.renamedIDs.keys))
        var updated = session
        updated.entries = result.entries
        updated.currentIndex = result.currentIndex
        updated.generation &+= 1
        if result.current == .replaced { updated.transform.reset() }
        if let old = session.currentEntry, let entry = updated.currentEntry, result.renamedIDs[old.id] == entry.id { pictureWasRenamed(to: entry) }
        session = updated
        if !browserSelection.isEmpty { browserSelection.retain(only: browserVisibleOrder) }
        if result.current != .unchanged { showCurrentEntry() }
    }

    /// Takes items that are gone out of the selection at once, before any list is read again, so that
    /// another item with the same name is never selected in their place (T103, T104).
    private func updateSelection(for change: FolderChange) {
        guard !change.removed.isEmpty || !change.renamed.isEmpty, !browserSelection.isEmpty || browserSelectedID != nil,
              let root = canonicalListRoot else { return }
        updateSelection(for: change, gone: change.goneItems(in: root))
    }

    /// The folder that the IDs of the list are relative to. An archive has none.
    private var canonicalListRoot: String? {
        if let shownPlace {
            switch session.accessMode {
            case .folder, .singleFile: return shownPlace.path
            case .archive: return nil
            }
        }
        switch session.accessMode {
        case .folder(let url, _): return ContainerLocation.normalizeCanonicalPath(url.path)
        case .singleFile(let url): return ContainerLocation.normalizeCanonicalPath(url.deletingLastPathComponent().path)
        case .archive: return nil
        }
    }

    private func updateSelection(for change: FolderChange, gone: FolderChange.GoneItems) {
        if !browserSelection.isEmpty {
            let ids = change.updatedIDs(browserSelection.ids, gone: gone)
            var selection = browserSelection
            if ids.allSatisfy({ $0 == nil }) {
                selection.clear()  // the usual case of a batch, without looking 10,000 items up again
            } else {
                let updated = Dictionary(zip(browserSelection.ids, ids), uniquingKeysWith: { a, _ in a })
                selection.update { updated[$0] ?? nil }
            }
            if selection != browserSelection { browserSelection = selection }
        }
        if let focused = browserSelectedID {
            let updated = change.updatedIDs([focused], gone: gone)[0]
            if updated != focused { browserSelectedID = updated }
        }
    }

    // MARK: Details of files (T109)

    /// The tags and capture dates of files that an operation took away, until its Undo brings the files back.
    struct LostDetails {
        fileprivate let operation: OperationID
        fileprivate var tags: [String: Set<FinderColorTag>] = [:]
        fileprivate var dates: [String: Date?] = [:]
        /// Every window has one Undo step; older operations cannot be undone any more.
        fileprivate static let limit = 16
    }

    /// Tags, size, and dates belong to a file, not to its name: they leave with a removed file, follow a
    /// renamed one, and come back with Undo.
    private func updateDetails(for change: FolderChange, gone known: FolderChange.GoneItems? = nil) {
        guard !change.removed.isEmpty || !change.renamed.isEmpty || change.undoes != nil, let root = canonicalListRoot else { return }
        func id(_ path: String) -> String? { FolderChange.contains(path, in: root) ? FolderChange.relative(path, to: root) : nil }
        let items = known.flatMap { $0.root == root ? $0 : nil } ?? change.goneItems(in: root)
        let removed = items.ids
        let renamed = Dictionary(change.renamed.compactMap { old, new in id(old).flatMap { old in id(new).map { (old, $0) } } }, uniquingKeysWith: { a, _ in a })
        let added = change.undoes == nil ? [] : Set(change.added.lazy.compactMap(id))
        var back = LostDetails(operation: change.operation)
        if let undone = change.undoes, let index = lostDetails.firstIndex(where: { $0.operation == undone }) {
            let known = lostDetails.remove(at: index)
            back.tags = known.tags.filter { added.contains($0.key) }
            back.dates = known.dates.filter { change.added.contains($0.key) }
        }

        var lost = LostDetails(operation: change.operation)
        scanCoordinator.updateDetails(removed: removed, renamed: renamed, added: added, operation: change.operation, undone: change.undoes)
        lost.dates = scanCoordinator.updateCaptureDates(removed: change.removed, renamed: change.renamed, restored: back.dates)
        if !entryTags.isEmpty || !back.tags.isEmpty {
            var tags = entryTags
            for id in removed { if let known = tags.removeValue(forKey: id) { lost.tags[id] = known } }
            // A removed folder takes the files of its listed subfolder along.
            if isRecursiveEffective, change.changesContainers {
                let gone = Array(tags.keys)
                for (id, new) in zip(gone, change.updatedIDs(gone, gone: items)) where new == nil { lost.tags[id] = tags.removeValue(forKey: id) }
            }
            for (new, known) in renamed.compactMap({ old, new in tags.removeValue(forKey: old).map { (new, $0) } }) { tags[new] = known }
            tags.merge(back.tags) { _, new in new }
            if tags != entryTags { entryTags = tags }
        }
        if !lost.dates.isEmpty || !lost.tags.isEmpty { lostDetails = (lostDetails + [lost]).suffix(LostDetails.limit) }
    }

    /// The window shows another location: details of files with equal names there are not the same.
    func forgetDetails() {
        entryTags = [:]
        lostDetails = []
        knownSpreadMetadata = [:]
    }

    private func followSingleFileRename(_ url: URL, to name: String) {
        let renamed = url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: false)
        guard let entry = session.currentEntry?.relocated(to: renamed) else { return }
        var updated = session
        updated.accessMode = .singleFile(url: renamed)
        updated.entries = [entry]
        session = updated
        pictureWasRenamed(to: entry)
        showCurrentEntry()
    }

    // MARK: Folder refresh (`027` T023, `data-model.md` `FolderRefresh`)

    var folderRefresh: FolderRefresh {
        get { folderRefreshBox.value }
        set { folderRefreshBox.value = newValue }
    }

    private var folderRefreshBox: FolderRefreshBox {
        if let existing = objc_getAssociatedObject(self, &folderRefreshKey) as? FolderRefreshBox {
            return existing
        }
        let created = FolderRefreshBox()
        objc_setAssociatedObject(self, &folderRefreshKey, created, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return created
    }

    /// Waiting notice shown over the list after `1 s` while a folder refresh is reading (`tab.waiting`).
    /// Hidden when an opening notice is already visible or when the folder is missing.
    var folderRefreshNotice: String? {
        guard folderRefresh.isNoticeVisible,
              archiveOpeningNotice == nil,
              missingLocation == nil,
              case .folder(let url, _) = session.accessMode else { return nil }
        return String(format: localized("tab.waiting"), LogRedactor.sanitize(url.lastPathComponent))
    }

    /// Speaks a refresh waiting announcement that became due while the tab was hidden.
    func announcePendingRefreshIfNeeded() {
        guard !isTabHidden,
              folderRefresh.isWaitingAnnouncementPending,
              let notice = folderRefreshNotice else { return }
        folderRefresh.isWaitingAnnouncementPending = false
        gallery.announce(notice, .low)
    }

    /// Cancels an active folder refresh while keeping the current list and cards intact.
    func cancelFolderRefresh() {
        cancelActiveRefreshWait()
        relistTask?.cancel()
        relistTask = nil
        isCatchingUp = false
        folderRefresh.readingSince = nil
        folderRefresh.isNoticeVisible = false
        folderRefresh.isWaitingAnnouncementPending = false
    }

    private func cancelActiveRefreshWait() {
        let waiterID = folderRefresh.waiterID
        let cancelWait = folderRefresh.cancelWait
        folderRefresh.waiterID = nil
        folderRefresh.cancelWait = nil
        if let waiterID {
            context.placeReader.cancel(waiterID: waiterID)
        }
        cancelWait?()
    }

    private func refreshBookmark(for root: URL) async -> Data? {
        if let existing = (activePlaceAccess ?? activeAccess?.placeAccess)?.forReader, !existing.isEmpty {
            return existing
        }
        let createPlain = context.placeReader.access.plainBookmark
        let access = try? await PlaceAccess.make(
            for: root,
            savedBookmark: Data(),
            createPlain: createPlain,
            createSaved: { _ in Data() }
        )
        return access?.forReader
    }

    /// Lists the current folder again through `PlaceReader` off the main actor, and keeps the state of the window.
    /// A change that arrives meanwhile, also one of the window itself, starts it over, so an older listing
    /// never brings a removed file back.
    func relistCurrentFolder() {
        guard !isTabHidden else { isListStale = true; return }
        relistRequests += 1
        folderRefresh.request = relistRequests
        guard relistTask == nil else { return }
        relistTask = Task { [weak self] in
            await self?.runRelisting()
            self?.folderRefresh.readingSince = nil
            self?.folderRefresh.isNoticeVisible = false
            self?.folderRefresh.isWaitingAnnouncementPending = false
            self?.relistTask = nil
            self?.isCatchingUp = false
        }
    }

    private func runRelisting() async {
        let lock = context.fileLock
        let lockKey = activeVolumeLockKey
        let clock = MacViewerModel.openingNoticeClock
        let noticeDelay = MacViewerModel.openingNoticeDelay
        let timeoutDelay = MacViewerModel.folderTimeoutDelay
        var served: Int?

        while served != relistRequests, !Task.isCancelled {
            // The window's own files are between two places until its operation ends.
            // The `30 s` timer pauses while waiting for a file operation.
            if lock.owner(on: lockKey) == id || lock.owner(on: .unknownFallback) == id {
                folderRefresh.readingSince = nil
                folderRefresh.isNoticeVisible = false
                folderRefresh.isWaitingAnnouncementPending = false
                await lock.waitUntilSettled(on: lockKey)
            }
            guard !Task.isCancelled else { return }
            served = relistRequests
            folderRefresh.request = relistRequests
            let read = lock.settledCount
            guard case .folder(let root, _) = session.accessMode, missingLocation == nil else { return }
            let (sortMode, recursive) = (settings.naturalSortMode, isRecursiveEffective)
            let name = LogRedactor.sanitize(root.lastPathComponent)
            let attemptToken = served

            guard let bookmark = await refreshBookmark(for: root) else {
                guard served == relistRequests, currentFolderURL == root, missingLocation == nil else { continue }
                reportRefreshMessageOnce(.key("error.placeUnread", name: name))
                return
            }
            guard !Task.isCancelled, served == relistRequests, currentFolderURL == root, missingLocation == nil else { continue }

            scanCoordinator.configure(placeReader: context.placeReader, bookmark: bookmark)
            folderRefresh.readingSince = clock.now()
            folderRefresh.isNoticeVisible = false
            folderRefresh.isWaitingAnnouncementPending = false

            let timedOut = Mutex<Bool>(false)
            let noticeTask = Task { @MainActor [weak self] in
                try? await clock.sleep(noticeDelay)
                guard !Task.isCancelled,
                      let self,
                      self.relistTask != nil,
                      self.folderRefresh.request == attemptToken,
                      self.folderRefresh.readingSince != nil,
                      self.missingLocation == nil else { return }
                self.folderRefresh.isNoticeVisible = true
                if self.isTabHidden {
                    self.folderRefresh.isWaitingAnnouncementPending = true
                } else if let notice = self.folderRefreshNotice {
                    self.gallery.announce(notice, .low)
                }
            }
            let timeoutTask = Task { @MainActor [weak self] in
                try? await clock.sleep(timeoutDelay)
                guard !Task.isCancelled,
                      let self,
                      self.relistTask != nil,
                      self.folderRefresh.request == attemptToken,
                      self.folderRefresh.readingSince != nil,
                      self.missingLocation == nil else { return }
                timedOut.withLock { $0 = true }
                self.cancelActiveRefreshWait()
            }

            let result: Result<(reading: PlaceReading, entries: [ImageEntry], prepared: ContainerScanCoordinator.PreparedReading?), PlaceReaderError> = await withCheckedContinuation { continuation in
                let resolved = Mutex<Bool>(false)
                let finish: @Sendable (Result<(reading: PlaceReading, entries: [ImageEntry], prepared: ContainerScanCoordinator.PreparedReading?), PlaceReaderError>) -> Void = { outcome in
                    let shouldResume = resolved.withLock { done -> Bool in
                        guard !done else { return false }
                        done = true
                        return true
                    }
                    if shouldResume { continuation.resume(returning: outcome) }
                }
                let readerAccess = context.placeReader.access
                let reader = context.placeReader
                let targetPath = root.path
                if self.relistTask != nil && self.folderRefresh.request == attemptToken {
                    self.folderRefresh.cancelWait = { finish(.failure(.cancelled)) }
                } else {
                    finish(.failure(.cancelled))
                }
                let thread = Thread {
                    readerAccess.listFolder(bookmark, targetPath, recursive, sortMode) { outcome in
                        switch outcome {
                        case .success(let reply):
                            let reading = PlaceReading(
                                kind: .folder,
                                url: URL(fileURLWithPath: reply.canonicalPath, isDirectory: true),
                                root: URL(fileURLWithPath: reply.canonicalRoot, isDirectory: true),
                                entries: reply.entries,
                                cards: reply.cards,
                                isWritable: reply.isWritable
                            )
                            let builtEntries = reply.entries.compactMap { item -> ImageEntry? in
                                let mediaKind: MediaKind
                                switch item.kind {
                                case .image: mediaKind = .image
                                case .video: mediaKind = .video
                                case .folder, .archive, .unsupported: return nil
                                }
                                return ImageEntry(
                                    id: item.id,
                                    url: root.appendingPathComponent(item.id, isDirectory: false),
                                    detectedFormat: nil,
                                    fileSizeBytes: item.fileSize,
                                    mediaKind: mediaKind
                                )
                            }
                            let prepared = recursive ? nil : ContainerScanCoordinator.prepareReading(
                                folder: root,
                                cards: reply.cards,
                                entries: reply.entries
                            )
                            finish(.success((reading: reading, entries: builtEntries, prepared: prepared)))
                        case .failure(let error):
                            if error == .serviceUnavailable {
                                reader.resetAfterServiceEnd()
                            }
                            finish(.failure(.readingFailed(error)))
                        }
                    }
                }
                thread.name = "Folder refresh"
                thread.qualityOfService = .userInitiated
                thread.start()
            }

            noticeTask.cancel()
            timeoutTask.cancel()
            folderRefresh.waiterID = nil
            folderRefresh.cancelWait = nil
            folderRefresh.readingSince = nil
            folderRefresh.isNoticeVisible = false
            folderRefresh.isWaitingAnnouncementPending = false

            if timedOut.withLock({ $0 }) {
                guard currentFolderURL == root, missingLocation == nil else { return }
                reportRefreshMessageOnce(.key("missing.noAnswer", name: name))
                return
            }

            guard !Task.isCancelled else { return }
            guard served == relistRequests, currentFolderURL == root, missingLocation == nil else { continue }

            switch result {
            case .failure(let error):
                guard error != .cancelled else { continue }
                if lock.isMovingFiles(on: lockKey) || read != lock.settledCount {
                    await lock.waitUntilSettled(on: lockKey)
                    served = nil
                    continue
                }
                await handleRefreshFailure(error, for: root, bookmark: bookmark, readSettledCount: read)
                return

            case .success(let payload):
                let (reading, builtEntries, prepared) = payload
                guard read == lock.settledCount, !lock.isMovingFiles(for: id, on: lockKey) else {
                    served = nil
                    continue
                }
                if reading.entries.isEmpty && reading.cards.isEmpty && mountedVolumes.isRememberedMountPath(root) {
                    mountedVolumes.refresh()
                    if mountedVolumes.isDisconnectedMount(for: root)
                        || mountedVolumes.volume(for: root)?.mountPath != MountedVolume.normalizedPath(root.path) {
                        reportRefreshMessageOnce(.key("missing.noAnswer", name: name))
                        return
                    }
                    let isMissing = await checkShownFolderMissing(root, bookmark: bookmark, readSettledCount: read)
                    if isMissing { return }
                }

                folderRefresh.hasReported = false
                if let prepared {
                    scanCoordinator.applyPreparedReading(
                        folder: root,
                        containers: prepared.containers,
                        mediaInfo: prepared.mediaInfo,
                        sortMode: sortMode,
                        previewStyle: settings.folderPreviewStyle
                    )
                }
                shownPlace = ShownPlace(url: reading.url, root: reading.root, isWritable: reading.isWritable)
                applyListing(sortedForBrowser(builtEntries))
                startCaptureDateLoadingIfNeeded()
                if lock.isMovingFiles(on: lockKey) {
                    // Another window moves files on this volume. If it has to put them back, this listing misses some.
                    await lock.waitUntilSettled(on: lockKey)
                    served = nil
                }
            }
        }
    }

    private func reportRefreshMessageOnce(_ message: LocalizedMessage) {
        guard !folderRefresh.hasReported else { return }
        folderRefresh.hasReported = true
        diagnostic = message
    }

    private func handleRefreshFailure(
        _ error: PlaceReaderError,
        for root: URL,
        bookmark: Data,
        readSettledCount read: Int
    ) async {
        let name = LogRedactor.sanitize(root.lastPathComponent)
        mountedVolumes.refresh()
        if error == .notReachable || mountedVolumes.isDisconnectedMount(for: root) {
            reportRefreshMessageOnce(.key("missing.noAnswer", name: name))
            return
        }
        let transitioned = await checkShownFolderMissing(root, bookmark: bookmark, readSettledCount: read)
        if !transitioned {
            reportRefreshMessageOnce(.key("error.placeUnread", name: name))
        }
    }

    /// Checks via `PlaceReader` (with `MountedVolumes` and `LocationState` rules) whether the shown
    /// folder itself is gone. Only a genuinely missing folder on a connected volume with no file
    /// operation running transitions to `showMissingPlace(..., reason: .notFound)` with `madeFor` set.
    private func checkShownFolderMissing(_ root: URL, bookmark: Data, readSettledCount read: Int) async -> Bool {
        let lock = context.fileLock
        let lockKey = volumeLockKey(for: root)
        guard !lock.isMovingFiles(on: lockKey), lock.settledCount == read else { return false }
        let readerAccess = context.placeReader.access
        let kindResult: Result<(kind: DiskItemKind, canonicalPath: String, canonicalRoot: String), DiskReadingError> =
            await withCheckedContinuation { continuation in
                let thread = Thread {
                    readerAccess.itemKind(bookmark, root.path) { outcome in
                        continuation.resume(returning: outcome)
                    }
                }
                thread.name = "Refresh folder state"
                thread.qualityOfService = .userInitiated
                thread.start()
            }
        guard currentFolderURL == root, missingLocation == nil else { return false }
        guard !lock.isMovingFiles(on: lockKey), lock.settledCount == read else { return false }
        mountedVolumes.refresh()
        guard !mountedVolumes.isDisconnectedMount(for: root) else {
            reportRefreshMessageOnce(.key("missing.noAnswer", name: LogRedactor.sanitize(root.lastPathComponent)))
            return true
        }
        switch kindResult {
        case .failure(.notFound):
            await transitionDeletedFolderToMissing(root, bookmark: bookmark)
            return true
        case .failure(.bookmarkUnresolvable), .failure(.pathEscapeRejected):
            // A moved or deleted folder's bookmark either stops resolving or resolves to its new path.
            let state: LocationState = await withCheckedContinuation { continuation in
                let thread = Thread {
                    continuation.resume(returning: readerAccess.state(root, .folder))
                }
                thread.name = "Refresh folder state fallback"
                thread.qualityOfService = .userInitiated
                thread.start()
            }
            guard currentFolderURL == root, missingLocation == nil else { return false }
            guard !lock.isMovingFiles(on: lockKey), lock.settledCount == read else { return false }
            mountedVolumes.refresh()
            guard !mountedVolumes.isDisconnectedMount(for: root) else {
                reportRefreshMessageOnce(.key("missing.noAnswer", name: LogRedactor.sanitize(root.lastPathComponent)))
                return true
            }
            if state == .notFound {
                await transitionDeletedFolderToMissing(root, bookmark: bookmark)
                return true
            }
            return false
        case .failure(.serviceUnavailable):
            context.placeReader.resetAfterServiceEnd()
            return false
        case .success, .failure:
            return false
        }
    }

    private func transitionDeletedFolderToMissing(_ root: URL, bookmark: Data) async {
        // Keep any waiting opening alive while tearing down the current shown state (contract C1).
        let pendingOpening = archiveOpening
        let currentItemID = session.currentEntry?.id
        let access = TabAccess(
            grant: activeAccess,
            root: authorizedParentRootURL,
            placeAccess: activePlaceAccess ?? activeAccess?.placeAccess
        )
        let record = ClosedTabRecord(
            location: .folder(root),
            currentItemID: currentItemID,
            viewMode: viewMode,
            grant: access
        )
        stopSlideshow()
        teardownVideoControllers()
        decodeTask?.cancel()
        // Close prompts without cancelling an active waiting opening.
        trashConfirmation = nil
        batchTrashConfirmation = nil
        newFolderPrompt = nil
        promptFiles = WatchedFiles()
        cancelOpeningAddress()
        cancelRename(reloadVideo: false)
        if pendingEncryptedArchiveURL != nil { clearActiveArchivePassword() }
        archiveOpening = pendingOpening
        clearActiveArchivePassword()
        browserSelection.clear()
        browserSelectedID = nil
        thumbnailCoordinator.resetForNewSession()
        scanCoordinator.reset()
        madeFor = record
        showMissingPlace(record, reason: .notFound, nearestParent: nil)
        let reader = context.placeReader
        Task { @MainActor [weak self] in
            let parent = await LocationChecks.nearestFolder(above: root, bookmark: bookmark, using: reader)
            guard let self,
                  let current = self.missingLocation,
                  current.path == root.path,
                  current.reason == .notFound,
                  current.nearestParent == nil,
                  let parent else { return }
            self.missingLocation = MissingLocation(
                name: current.name,
                reason: current.reason,
                watch: current.watch,
                nearestParent: parent,
                currentItemID: current.currentItemID
            )
        }
    }

    private func applyListing(_ entries: [ImageEntry]) {
        if isRenamePresented, let target = renameTarget, !entries.contains(where: { $0.url.path == target.url.path }) {
            cancelRename(reloadVideo: false)
            diagnostic = .key("error.notListed")
        }
        guard entries != session.entries else { return }
        let old = session
        let known = Set(old.entries.map(\.id))
        var updated = session
        updated.entries = entries
        updated.currentIndex = old.currentEntry.flatMap { current in entries.firstIndex { $0.id == current.id } }
            ?? (entries.isEmpty ? nil : min(old.currentIndex ?? 0, entries.count - 1))
        updated.generation &+= 1
        let keepsImage = updated.currentEntry?.id == old.currentEntry?.id
        if !keepsImage { updated.transform.reset() }
        thumbnailCoordinator.purgeThumbnails(for: Set(entries.map(\.id)).symmetricDifference(known))
        session = updated
        if !browserSelection.isEmpty { browserSelection.retain(only: browserVisibleOrder) }
        if !keepsImage { showCurrentEntry() }
    }

    @discardableResult
    func rescanCards() async -> [ImageEntry]? {
        guard case .folder(let root, _) = session.accessMode else { return nil }
        let bookmark = await refreshBookmark(for: root)
        return await scanCoordinator.rescan(
            folder: root,
            sortMode: settings.naturalSortMode,
            previewStyle: settings.folderPreviewStyle,
            placeReader: context.placeReader,
            bookmark: bookmark
        )
    }

    // MARK: Prompts

    /// Closes every open prompt without doing anything: the window starts to show something else, or
    /// its location is gone. A prompt never acts on files of another location (Constitution VII).
    /// Returns the ID of the current video that Rename or the trash question has put away, also when that was before
    /// the opening that is still going on, so a failed or cancelled opening can show it again (`T190`).
    @discardableResult
    func closeFilePrompts() -> String? {
        let askedAbout = isRenamePresented ? renameTarget?.id : trashConfirmation?.entryID
        let isCurrentVideo = viewMode == .singleImage && session.currentEntry?.mediaKind == .video && session.currentEntry?.id == askedAbout
        let tornDownVideoID = isCurrentVideo ? askedAbout : archiveOpening?.tornDownVideoID
        trashConfirmation = nil
        batchTrashConfirmation = nil
        newFolderPrompt = nil
        promptFiles = WatchedFiles()
        cancelOpeningAddress()
        cancelRename(reloadVideo: false)
        if pendingEncryptedArchiveURL != nil { clearActiveArchivePassword() }
        gallery.giveUpLooks()
        return tornDownVideoID
    }

    /// Shows the video again when an opening that closed its Rename prompt failed or was cancelled,
    /// or Move to Trash was refused, and keeps the message about it. A video that plays or waits here again is left
    /// alone (`T190`).
    func restoreTornDownVideoIfCurrent(_ videoID: String) {
        guard missingLocation == nil,
              viewMode == .singleImage,
              videoController.player == nil,
              !videoController.isChecking,
              let entry = session.currentEntry,
              entry.mediaKind == .video,
              entry.id == videoID else { return }
        scheduleDecode(url: entry.url, isSlideshowAdvance: false, keepsMessage: true)
    }

    /// Every prompt calls this before it opens, except the first question for the password of an archive that has just
    /// opened, which has ended everything else already. Whatever would still show something else in this tab ends, so that
    /// no key meant for the prompt reaches another file (Constitution VII, `019` T170).
    func makeWayForPrompt() {
        stopSlideshow()
        let wasMoving = gallery.giveUpLooks()
        if let opening = archiveOpening {
            if let waiterID = opening.waiterID { context.placeReader.cancel(waiterID: waiterID) }
            archiveOpening = nil
            if let tornDownVideoID = opening.tornDownVideoID {
                let wasAway = videoController.player == nil && !videoController.isChecking
                restoreTornDownVideoIfCurrent(tornDownVideoID)
                if wasAway { videoController.pauseForPrompt() }  // the prompt opens now
            }
            diagnostic = .key("archive.opening.givenUp", name: opening.name)
        } else if wasMoving {
            diagnostic = .key("container.givenUp")
        } else {
            if videoController.isChecking { videoController.pauseForPrompt() }
            return
        }
        if videoController.isChecking { videoController.pauseForPrompt() }
    }

    /// Asks again for the password that was wrong. Nobody asked for this prompt just now, so it gives nothing up: it waits
    /// for what the user is opening, and comes when that has shown nothing else (`019` T170).
    func askForWaitingPassword() {
        guard let url = waitingPasswordURL, !isOpeningArchive, !gallery.isLooking, !hasOpenPrompt, !isTabHidden else { return }
        waitingPasswordURL = nil
        makeWayForPrompt()
        pendingEncryptedArchiveURL = url
        archivePasswordFailure = .key("error.archiveWrongPassword")
    }

    // MARK: A lost folder

    private func loseLocation(_ url: URL, path: String, by change: FolderChange) {
        let currentItemID = session.currentEntry?.id
        stopSlideshow()
        teardownVideoControllers()
        decodeTask?.cancel()
        closeFilePrompts()
        clearActiveArchivePassword()
        browserSelection.clear()
        browserSelectedID = nil
        thumbnailCoordinator.resetForNewSession()
        scanCoordinator.reset()
        var updated = session
        updated.entries = []
        updated.currentIndex = nil
        updated.transform.reset()
        session = updated
        var watch = FileWatch(path: path)
        watch.apply(change)
        showMissing(url, watch: watch, currentItemID: currentItemID)
    }

    /// Shows that the location of the window is gone. Looks for the nearest existing folder through
    /// `PlaceReader` off the main actor (`027` T021).
    func showMissing(_ url: URL, watch: FileWatch, currentItemID: String?) {
        let immediateParent: URL? = shownPlace.flatMap { shown in
            let parentPath = ContainerLocation.normalizeCanonicalPath(url.deletingLastPathComponent().path)
            return parentPath == shown.rootPath ? shown.root : nil
        }
        let missing = MissingLocation(
            name: LogRedactor.sanitize(url.lastPathComponent),
            reason: .changedInApp,
            watch: watch,
            nearestParent: immediateParent,
            currentItemID: currentItemID
        )
        show(missing)
        guard immediateParent == nil else { return }
        let reader = context.placeReader
        let bookmark = (activePlaceAccess ?? activeAccess?.placeAccess)?.forReader
        Task { @MainActor [weak self] in
            let parent = await LocationChecks.nearestFolder(above: url, bookmark: bookmark, using: reader)
            guard let self,
                  let current = self.missingLocation,
                  current.path == watch.path,
                  current.reason == .changedInApp,
                  current.nearestParent == nil,
                  let parent else { return }
            self.missingLocation = MissingLocation(
                name: current.name,
                reason: current.reason,
                watch: current.watch,
                nearestParent: parent,
                currentItemID: current.currentItemID
            )
        }
    }

    func show(_ missing: MissingLocation) {
        let isNew = missingLocation?.reason != missing.reason || missingLocation?.path != missing.path
        showCurrentEntry()
        missingLocation = missing
        if isNew, !isTabHidden { gallery.announce(String(format: localized(missing.reason.textKey), missing.name), .high) }
    }

    /// Opens a missing location again once the item itself is back.
    func reopenReturnedLocation() {
        guard !isTabHidden else { return }  // when the tab is shown
        guard madeFor == nil else { return openMadeForPlace() }
        if let missing = missingLocation, missing.watch.isPresent { reopenLocation(at: missing.currentItemID) }
    }

    /// The location is back (Undo in the other window): shows it again at the item it showed, or at the
    /// first one, with the Undo step the window had (T098).
    private func reopenLocation(at itemID: String?) {
        let step = undoStep
        switch session.accessMode {
        case .folder(let url, _):
            guard let id = beginPlaceOpening(url: url, kind: .folder) else { return }
            let root = authorizedParentRootURL ?? url
            let task = Task { @MainActor [weak self] () -> OpeningOutcome in
                guard let self else { return .givenUp }
                let outcome = await self.readFolder(
                    id,
                    url: url,
                    persistBookmark: false,
                    acquireSecurityScope: false,
                    authorizedParentRoot: root,
                    selectedItemID: itemID
                )
                self.undoStep = step
                return outcome
            }
            folderOpeningTask = task
        case .archive(let url, _):
            // An archive has no Undo step of its own: nothing in it can be changed.
            let root = authorizedParentRootURL
            openArchive(url: url, acquireSecurityScope: root == nil, authorizedRoot: root, selectedItemID: itemID)
            undoStep = step
        case .singleFile(let url):
            if DirectoryEnumerator.videoExtensions.contains(url.pathExtension.lowercased()) {
                openSingleVideo(url: url, keepsAccess: true)
            } else {
                openSingleFile(url: url, keepsAccess: true)
            }
            undoStep = step
        }
    }

    /// Opens the nearest folder that still exists. Outside the folder the user has allowed, the
    /// system's folder panel asks for it.
    public func openNearestParent() async {
        guard let missing = missingLocation else { return }
        if let parent = missing.nearestParent, let root = authorizedParentRootURL {
            let canonicalRoot = shownPlace?.root
                ?? URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(root.path), isDirectory: false)
            let canonicalParent = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(parent.path), isDirectory: false)
            if let location = ContainerLocation.canonicalFolder(canonicalParent, canonicalRoot: canonicalRoot) {
                await openContainer(location, origin: .goUp)
                return
            }
        }
        if let folder = filePanel?.chooseParentFolder(suggestedURL: missing.nearestParent) {
            openFolder(url: folder, persistBookmark: true, acquireSecurityScope: true)
        }
    }
}

/// Shown instead of the content while the window's folder is missing.
struct MissingLocationView: View {
    @ObservedObject var model: MacViewerModel
    let location: MissingLocation

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "questionmark.folder").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(String(format: model.localized(location.reason.textKey), location.name))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)
            // The folders above one that does not answer do not answer either.
            if location.reason != .noAnswer {
                Button(model.localized("missing.openParent")) { Task { await model.openNearestParent() } }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
