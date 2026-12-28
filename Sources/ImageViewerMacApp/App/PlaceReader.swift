import Foundation
import ImageViewerCore
import Synchronization

/// Priority class of a reading (`027` `data-model.md` `PlaceReader`).
public enum PlaceReadingClass: Sendable {
    case chosen
    case background
}

/// Result value for a folder/place reading (`027` `data-model.md` `PlaceReading`).
/// Holds no references to app actors or views.
public struct PlaceReading: Sendable {
    public let kind: DiskItemKind
    public let url: URL
    public let root: URL
    public let entries: [DiskReadingItem]
    public let cards: [DiskReadingItem]
    public let isWritable: Bool

    public init(
        kind: DiskItemKind,
        url: URL,
        root: URL,
        entries: [DiskReadingItem] = [],
        cards: [DiskReadingItem] = [],
        isWritable: Bool = false
    ) {
        self.kind = kind
        self.url = url
        self.root = root
        self.entries = entries
        self.cards = cards
        self.isWritable = isWritable
    }
}

/// Opened file returned by `PlaceReader` (`027` `data-model.md` `OpenedFile`).
/// Each asker receives its own handle; `copy` is released exactly once after the app closes `handle`
/// and the helper has finished with it.
public final class OpenedFile: Sendable {
    public let handle: FileHandle
    public let snapshot: DiskFileSnapshot
    public let copy: UInt64

    private let releaseState = Mutex<(appClosed: Bool, copyReleased: Bool)>((false, false))
    private let releaseCopyAction: @Sendable (UInt64) -> Void

    public init(
        handle: FileHandle,
        snapshot: DiskFileSnapshot,
        copy: UInt64,
        releaseCopy: @escaping @Sendable (UInt64) -> Void
    ) {
        self.handle = handle
        self.snapshot = snapshot
        self.copy = copy
        self.releaseCopyAction = releaseCopy
    }

    /// Closes the app-side handle. Never releases the reader copy until `releaseReaderCopy()` is called.
    public func closeAppHandle() {
        let shouldClose = releaseState.withLock { s -> Bool in
            guard !s.appClosed else { return false }
            s.appClosed = true
            return true
        }
        if shouldClose {
            try? handle.close()
        }
    }

    /// Closes the app-side handle if needed, then releases the reader-side copy exactly once.
    public func releaseReaderCopy() {
        closeAppHandle()
        let shouldRelease = releaseState.withLock { s -> Bool in
            guard !s.copyReleased else { return false }
            s.copyReleased = true
            return true
        }
        if shouldRelease, copy != 0 {
            releaseCopyAction(copy)
        }
    }
}

/// Errors surfaced by `PlaceReader` before or during reading.
public enum PlaceReaderError: Error, Equatable, Sendable {
    case notReachable
    case readingFailed(DiskReadingError)
    case cancelled
}

/// Coordinates all non-blocking place readings (`027` `data-model.md` `PlaceReader`, R3/R4/R6/R7).
/// - Enforces per-volume concurrency (`16` total, max `8` background) and startup-disk overdue caps
///   (`16` per folder / `8` background; `64` disk-wide / `32` background).
/// - Joins duplicate in-flight folder listings younger than `30 s` while waiters remain.
/// - Never joins `OpenedFile`.
/// - Tracks standing files in the helper (`16` per place; `32` global with last `8` reserved for
///   places with zero standing files).
/// - Releases reader-side access only after the app ended it and zero readings under it remain in-flight.
public final class PlaceReader: Sendable {
    public static let maxPerVolume = 16
    public static let maxBackgroundPerVolume = 8
    public static let maxStartupFolderOverdue = 16
    public static let maxStartupFolderBackgroundOverdue = 8
    public static let maxStartupDiskOverdue = 64
    public static let maxStartupDiskBackgroundOverdue = 32
    public static let overdueThreshold: TimeInterval = 1.0
    public static let joinExpiry: TimeInterval = 30.0
    public static let maxHelperStandingPerPlace = 16
    public static let maxHelperStandingGlobal = 32
    public static let helperGlobalReserveThreshold = 24

    public typealias Clock = @Sendable () -> Date

    private struct VolumeKey: Hashable, Sendable {
        let mountPath: String
        let fsID: VolumeFSID?
    }

    private struct JoinKey: Hashable, Sendable {
        let path: String
        let recursive: Bool
        let sortMode: NaturalSortMode
    }

    private struct ActiveReading {
        let id: UInt64
        let volumeKey: VolumeKey
        let isStartupDisk: Bool
        let folderPath: String
        let readingClass: PlaceReadingClass
        let accessID: UInt64?
        let startedAt: Date
        var isOverdueReleased: Bool = false
    }

    private struct QueuedReading {
        let id: UInt64
        let volumeKey: VolumeKey
        let isStartupDisk: Bool
        let folderPath: String
        let readingClass: PlaceReadingClass
        let accessID: UInt64?
        var cancelled: Bool = false
        let start: @Sendable () -> Void
        let refuse: @Sendable (PlaceReaderError) -> Void
    }

    private struct JoinEntry {
        let key: JoinKey
        let startedAt: Date
        var waiters: [(id: UInt64, callback: @Sendable (Result<PlaceReading, PlaceReaderError>) -> Void)]
        var isFinished: Bool = false
    }

    private struct AccessLifecycle {
        var inFlightCount: Int = 0
        var endRequested: Bool = false
    }

    private struct StandingHelperEntry {
        let placeKey: String
        var countedInPlace: Bool
        var countedInGlobal: Bool
    }

    private struct State {
        var nextID: UInt64 = 1
        var active: [UInt64: ActiveReading] = [:]
        var queue: [QueuedReading] = []
        var joinsByID: [UInt64: JoinEntry] = [:]
        var latestJoinByKey: [JoinKey: UInt64] = [:]
        var startupFolderOverdue: [String: (total: Int, background: Int)] = [:]
        var startupDiskOverdue: (total: Int, background: Int) = (0, 0)
        var accessLifecycles: [UInt64: AccessLifecycle] = [:]
        var standingHelperByPlace: [String: Int] = [:]
        var standingGlobalByPlace: [String: Int] = [:]
        var standingHelperGlobal: Int = 0
        var standingEntries: [UInt64: StandingHelperEntry] = [:]
        var endedStandingFiles: Set<UInt64> = []
    }

    let access: LocationAccess
    public let volumes: MountedVolumes
    private let clock: Clock
    private let state = Mutex<State>(State())
    private let workerPool = PlaceWorkerPool(
        name: "PlaceReader",
        maxWorkers: 4,
        qualityOfService: .userInitiated
    )

    init(
        access: LocationAccess = LocationAccess(),
        volumes: MountedVolumes = MountedVolumes(),
        clock: @escaping Clock = { Date() }
    ) {
        self.access = access
        self.volumes = volumes
        self.clock = clock
        let table = self.volumes
        workerPool.submit {
            table.refresh()
        }
    }

    // MARK: - Helper standing-file bounds (027 R7, data-model)

    /// Captures the place key at request time so later unmount/remount never mis-attributes clearing.
    public func helperPlaceKey(for url: URL) -> String {
        placeIdentifier(for: url)
    }

    public func currentTime() -> Date {
        clock()
    }

    public func canSendToHelper(for url: URL) -> Bool {
        let placeKey = placeIdentifier(for: url)
        return state.withLock { s in
            let perPlaceAbandoned = s.standingHelperByPlace[placeKey] ?? 0
            let perPlaceGlobal = s.standingGlobalByPlace[placeKey] ?? 0
            if perPlaceAbandoned >= Self.maxHelperStandingPerPlace { return false }
            if s.standingHelperGlobal >= Self.maxHelperStandingGlobal { return false }
            if s.standingHelperGlobal >= Self.helperGlobalReserveThreshold && perPlaceGlobal > 0 { return false }
            return true
        }
    }

    /// Counts a file in the global standing sum (after `1 s` active on a connection, also while waited for).
    public func markHelperFileGlobal(id: UInt64, for url: URL, placeKey overrideKey: String? = nil) {
        let placeKey = overrideKey ?? placeIdentifier(for: url)
        state.withLock { s in
            guard !s.endedStandingFiles.contains(id) else { return }
            var entry = s.standingEntries[id] ?? StandingHelperEntry(placeKey: placeKey, countedInPlace: false, countedInGlobal: false)
            if !entry.countedInGlobal {
                entry.countedInGlobal = true
                s.standingGlobalByPlace[entry.placeKey, default: 0] += 1
                s.standingHelperGlobal += 1
            }
            s.standingEntries[id] = entry
        }
    }

    /// Counts a file in the per-place abandoned standing count (nobody waits for it and `>= 1 s` active).
    /// Also ensures it is counted in the global sum.
    public func markHelperFileAbandoned(id: UInt64, for url: URL, placeKey overrideKey: String? = nil) {
        let placeKey = overrideKey ?? placeIdentifier(for: url)
        state.withLock { s in
            guard !s.endedStandingFiles.contains(id) else { return }
            var entry = s.standingEntries[id] ?? StandingHelperEntry(placeKey: placeKey, countedInPlace: false, countedInGlobal: false)
            if !entry.countedInGlobal {
                entry.countedInGlobal = true
                s.standingGlobalByPlace[entry.placeKey, default: 0] += 1
                s.standingHelperGlobal += 1
            }
            if !entry.countedInPlace {
                entry.countedInPlace = true
                s.standingHelperByPlace[entry.placeKey, default: 0] += 1
            }
            s.standingEntries[id] = entry
        }
    }

    /// Marks a file standing in both per-place and global counters (used by tests and abandoned files).
    public func markHelperFileStanding(id: UInt64, for url: URL) {
        markHelperFileAbandoned(id: id, for: url)
    }

    /// Clears a file from whichever helper standing counters it entered, using its captured place key.
    public func clearHelperFileStanding(id: UInt64, for url: URL) {
        state.withLock { s in
            guard s.endedStandingFiles.insert(id).inserted else { return }
            guard let entry = s.standingEntries.removeValue(forKey: id) else { return }
            if entry.countedInPlace, let count = s.standingHelperByPlace[entry.placeKey], count > 0 {
                let next = count - 1
                if next == 0 { s.standingHelperByPlace.removeValue(forKey: entry.placeKey) }
                else { s.standingHelperByPlace[entry.placeKey] = next }
            }
            if entry.countedInGlobal {
                if let count = s.standingGlobalByPlace[entry.placeKey], count > 0 {
                    let next = count - 1
                    if next == 0 { s.standingGlobalByPlace.removeValue(forKey: entry.placeKey) }
                    else { s.standingGlobalByPlace[entry.placeKey] = next }
                }
                if s.standingHelperGlobal > 0 { s.standingHelperGlobal -= 1 }
            }
        }
    }

    /// Current helper standing-file counts for diagnostics and tests.
    public func helperStandingCounts(for url: URL) -> (place: Int, placeGlobal: Int, global: Int) {
        let placeKey = placeIdentifier(for: url)
        return state.withLock { s in
            (
                place: s.standingHelperByPlace[placeKey] ?? 0,
                placeGlobal: s.standingGlobalByPlace[placeKey] ?? 0,
                global: s.standingHelperGlobal
            )
        }
    }

    /// Checks file state through `PlaceReader` without touching the main actor or shared pool.
    public func fileState(
        bookmark: Data,
        url: URL,
        readingClass: PlaceReadingClass = .background,
        accessID: UInt64? = nil,
        completion: @escaping @Sendable (Result<DiskFileState, PlaceReaderError>) -> Void
    ) {
        let readerAccess = self.access
        enqueue(
            url: url,
            readingClass: readingClass,
            accessID: accessID,
            explicitID: nil,
            run: { [weak self] finish in
                let owner = self
                readerAccess.fileState(bookmark, url.path) { result in
                    finish()
                    switch result {
                    case .success(let fileState):
                        completion(.success(fileState))
                    case .failure(let error):
                        if error == .serviceUnavailable {
                            owner?.resetAfterServiceEnd()
                        }
                        completion(.failure(.readingFailed(error)))
                    }
                }
            },
            refuse: { error in
                completion(.failure(error))
            }
        )
    }

    // MARK: - Access lifecycle

    public func beginAccess(_ accessID: UInt64) {
        state.withLock { s in
            s.accessLifecycles[accessID] = AccessLifecycle(inFlightCount: 0, endRequested: false)
        }
    }

    /// Requests ending `accessID`. The reader receives `endAccess` only when zero readings under it remain in-flight.
    public func requestEndAccess(_ accessID: UInt64) {
        let shouldEndNow = state.withLock { s -> Bool in
            guard var lifecycle = s.accessLifecycles[accessID] else { return false }
            lifecycle.endRequested = true
            s.accessLifecycles[accessID] = lifecycle
            if lifecycle.inFlightCount == 0 {
                s.accessLifecycles.removeValue(forKey: accessID)
                return true
            }
            return false
        }
        if shouldEndNow {
            access.endAccess(accessID)
        }
    }

    // MARK: - Reader process reset

    /// Called when the reader service exits or breaks: fails pending work, resets counts to zero, zero auto-retry.
    public func resetAfterServiceEnd() {
        let (pendingQueued, pendingJoins) = state.withLock { s -> ([QueuedReading], [JoinEntry]) in
            let q = s.queue
            let j = Array(s.joinsByID.values)
            s.active.removeAll()
            s.queue.removeAll()
            s.joinsByID.removeAll()
            s.latestJoinByKey.removeAll()
            s.startupFolderOverdue.removeAll()
            s.startupDiskOverdue = (0, 0)
            return (q, j)
        }
        for item in pendingQueued where !item.cancelled {
            item.refuse(.readingFailed(.serviceUnavailable))
        }
        for entry in pendingJoins where !entry.isFinished {
            for waiter in entry.waiters {
                waiter.callback(.failure(.readingFailed(.serviceUnavailable)))
            }
        }
    }

    // MARK: - Folder listing (with joining)

    @discardableResult
    public func listFolder(
        bookmark: Data,
        url: URL,
        recursive: Bool = false,
        sortMode: NaturalSortMode = .windowsCompatible,
        readingClass: PlaceReadingClass = .chosen,
        accessID: UInt64? = nil,
        completion: @escaping @Sendable (Result<PlaceReading, PlaceReaderError>) -> Void
    ) -> UInt64 {
        let now = clock()
        let joinKey = JoinKey(path: url.path, recursive: recursive, sortMode: sortMode)

        let (waiterID, joinID, joinedExisting) = state.withLock { s -> (UInt64, UInt64, Bool) in
            let id = s.nextID
            s.nextID += 1
            if let existingID = s.latestJoinByKey[joinKey],
               var existing = s.joinsByID[existingID],
               !existing.isFinished,
               !existing.waiters.isEmpty,
               now.timeIntervalSince(existing.startedAt) < Self.joinExpiry {
                existing.waiters.append((id, completion))
                s.joinsByID[existingID] = existing
                return (id, existingID, true)
            }
            s.joinsByID[id] = JoinEntry(
                key: joinKey,
                startedAt: now,
                waiters: [(id, completion)]
            )
            s.latestJoinByKey[joinKey] = id
            return (id, id, false)
        }

        if joinedExisting {
            return waiterID
        }

        let readerAccess = self.access
        enqueue(
            url: url,
            readingClass: readingClass,
            accessID: accessID,
            explicitID: joinID,
            run: { [weak self] finish in
                guard let owner = self else { finish(); return }
                readerAccess.listFolder(bookmark, url.path, recursive, sortMode) { result in
                    switch result {
                    case .success(let reply):
                        let reading = PlaceReading(
                            kind: .folder,
                            url: URL(fileURLWithPath: reply.canonicalPath, isDirectory: true),
                            root: URL(fileURLWithPath: reply.canonicalRoot, isDirectory: true),
                            entries: reply.entries,
                            cards: reply.cards,
                            isWritable: reply.isWritable
                        )
                        finish()
                        owner.resolveJoin(id: joinID, result: .success(reading))
                    case .failure(let error):
                        finish()
                        if error == .serviceUnavailable {
                            owner.resetAfterServiceEnd()
                        }
                        owner.resolveJoin(id: joinID, result: .failure(.readingFailed(error)))
                    }
                }
            },
            refuse: { [weak self] error in
                self?.resolveJoin(id: joinID, result: .failure(error))
            }
        )
        return waiterID
    }

    /// Cancels a waiter or queued reading. Does not cancel an already-sent reader call,
    /// whose late answer is discarded once it arrives.
    public func cancel(waiterID: UInt64) {
        let refused: (@Sendable (PlaceReaderError) -> Void)? = state.withLock { s in
            var shouldCancelQueue = true
            for (joinID, var entry) in s.joinsByID {
                if let idx = entry.waiters.firstIndex(where: { $0.id == waiterID }) {
                    entry.waiters.remove(at: idx)
                    if entry.waiters.isEmpty {
                        s.joinsByID.removeValue(forKey: joinID)
                        if s.latestJoinByKey[entry.key] == joinID {
                            s.latestJoinByKey.removeValue(forKey: entry.key)
                        }
                    } else {
                        s.joinsByID[joinID] = entry
                        shouldCancelQueue = false
                    }
                    break
                }
            }
            if shouldCancelQueue, let qIdx = s.queue.firstIndex(where: { $0.id == waiterID }) {
                let item = s.queue.remove(at: qIdx)
                return item.refuse
            }
            return nil
        }
        refused?(.cancelled)
    }

    // MARK: - Open file (never joined)

    public func openFile(
        bookmark: Data,
        url: URL,
        readingClass: PlaceReadingClass = .chosen,
        accessID: UInt64? = nil,
        completion: @escaping @Sendable (Result<OpenedFile, PlaceReaderError>) -> Void
    ) {
        let readerAccess = self.access
        let release = readerAccess.releaseFileCopy
        enqueue(
            url: url,
            readingClass: readingClass,
            accessID: accessID,
            explicitID: nil,
            run: { [weak self] finish in
                let owner = self
                readerAccess.openFile(bookmark, url.path) { result in
                    finish()
                    switch result {
                    case .success(let opened):
                        let wrapped = OpenedFile(
                            handle: opened.handle,
                            snapshot: opened.snapshot,
                            copy: opened.copyID,
                            releaseCopy: release
                        )
                        completion(.success(wrapped))
                    case .failure(let error):
                        if error == .serviceUnavailable {
                            owner?.resetAfterServiceEnd()
                        }
                        completion(.failure(.readingFailed(error)))
                    }
                }
            },
            refuse: { error in
                completion(.failure(error))
            }
        )
    }

    // MARK: - Scheduling & aging

    /// Re-evaluates overdue readings against the current clock and releases startup-disk slots where applicable.
    public func checkOverdue() {
        let now = clock()
        let toStart: [@Sendable () -> Void] = state.withLock { s in
            for (id, var entry) in s.active where !entry.isOverdueReleased {
                if now.timeIntervalSince(entry.startedAt) >= Self.overdueThreshold, entry.isStartupDisk {
                    entry.isOverdueReleased = true
                    s.active[id] = entry
                    var folder = s.startupFolderOverdue[entry.folderPath] ?? (0, 0)
                    folder.total += 1
                    if entry.readingClass == .background { folder.background += 1 }
                    s.startupFolderOverdue[entry.folderPath] = folder
                    s.startupDiskOverdue.total += 1
                    if entry.readingClass == .background { s.startupDiskOverdue.background += 1 }
                }
            }
            return self.drainQueueLocked(&s, now: now)
        }
        for start in toStart {
            start()
        }
    }

    private func enqueue(
        url: URL,
        readingClass: PlaceReadingClass,
        accessID: UInt64?,
        explicitID: UInt64?,
        run: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void,
        refuse: @escaping @Sendable (PlaceReaderError) -> Void
    ) {
        let vol = volumes.volume(for: url)
        let isStartupDisk = (vol?.mountPath == "/")
        let volumeKey = VolumeKey(mountPath: vol?.mountPath ?? "unknown:\(url.path)", fsID: vol?.fsID)
        let folderPath = url.deletingLastPathComponent().path
        let now = clock()

        let action: (() -> Void)? = state.withLock { s in
            // Refresh overdue status using current clock before deciding.
            for (id, var entry) in s.active where !entry.isOverdueReleased && entry.isStartupDisk {
                if now.timeIntervalSince(entry.startedAt) >= Self.overdueThreshold {
                    entry.isOverdueReleased = true
                    s.active[id] = entry
                    var folder = s.startupFolderOverdue[entry.folderPath] ?? (0, 0)
                    folder.total += 1
                    if entry.readingClass == .background { folder.background += 1 }
                    s.startupFolderOverdue[entry.folderPath] = folder
                    s.startupDiskOverdue.total += 1
                    if entry.readingClass == .background { s.startupDiskOverdue.background += 1 }
                }
            }

            let id = explicitID ?? {
                let next = s.nextID
                s.nextID += 1
                return next
            }()

            if readingClass == .chosen && isRefusedLocked(s, volumeKey: volumeKey, isStartupDisk: isStartupDisk, folderPath: folderPath, now: now) {
                return { refuse(.notReachable) }
            }

            let startWork: @Sendable () -> Void = { [weak self] in
                guard let self else { return }
                let finish: @Sendable () -> Void = { [weak self] in
                    self?.completeActiveReading(id: id)
                }
                self.workerPool.submit {
                    run(finish)
                }
            }

            if canStartLocked(s, volumeKey: volumeKey, isStartupDisk: isStartupDisk, folderPath: folderPath, readingClass: readingClass) {
                s.active[id] = ActiveReading(
                    id: id,
                    volumeKey: volumeKey,
                    isStartupDisk: isStartupDisk,
                    folderPath: folderPath,
                    readingClass: readingClass,
                    accessID: accessID,
                    startedAt: now
                )
                if let accessID {
                    s.accessLifecycles[accessID, default: AccessLifecycle()].inFlightCount += 1
                }
                return startWork
            } else {
                s.queue.append(QueuedReading(
                    id: id,
                    volumeKey: volumeKey,
                    isStartupDisk: isStartupDisk,
                    folderPath: folderPath,
                    readingClass: readingClass,
                    accessID: accessID,
                    start: startWork,
                    refuse: refuse
                ))
                return nil
            }
        }
        action?()
    }

    private func completeActiveReading(id: UInt64) {
        let (endAccessID, toStart, toRefuse) = state.withLock { s -> (UInt64?, [@Sendable () -> Void], [@Sendable (PlaceReaderError) -> Void]) in
            var endID: UInt64?
            if let entry = s.active.removeValue(forKey: id) {
                if entry.isOverdueReleased && entry.isStartupDisk {
                    if var folder = s.startupFolderOverdue[entry.folderPath] {
                        folder.total = max(0, folder.total - 1)
                        if entry.readingClass == .background { folder.background = max(0, folder.background - 1) }
                        if folder.total == 0 { s.startupFolderOverdue.removeValue(forKey: entry.folderPath) }
                        else { s.startupFolderOverdue[entry.folderPath] = folder }
                    }
                    s.startupDiskOverdue.total = max(0, s.startupDiskOverdue.total - 1)
                    if entry.readingClass == .background {
                        s.startupDiskOverdue.background = max(0, s.startupDiskOverdue.background - 1)
                    }
                }
                if let accessID = entry.accessID, var lifecycle = s.accessLifecycles[accessID] {
                    lifecycle.inFlightCount = max(0, lifecycle.inFlightCount - 1)
                    if lifecycle.endRequested && lifecycle.inFlightCount == 0 {
                        s.accessLifecycles.removeValue(forKey: accessID)
                        endID = accessID
                    } else {
                        s.accessLifecycles[accessID] = lifecycle
                    }
                }
            }
            let now = clock()
            let refused = self.refuseBlockedQueuedLocked(&s, now: now)
            let started = self.drainQueueLocked(&s, now: now)
            return (endID, started, refused)
        }
        if let endAccessID {
            access.endAccess(endAccessID)
        }
        for refuse in toRefuse {
            refuse(.notReachable)
        }
        for start in toStart {
            start()
        }
    }

    private func resolveJoin(id: UInt64, result: Result<PlaceReading, PlaceReaderError>) {
        let waiters = state.withLock { s -> [@Sendable (Result<PlaceReading, PlaceReaderError>) -> Void] in
            guard let entry = s.joinsByID.removeValue(forKey: id) else { return [] }
            if s.latestJoinByKey[entry.key] == id {
                s.latestJoinByKey.removeValue(forKey: entry.key)
            }
            return entry.waiters.map(\.callback)
        }
        for callback in waiters {
            callback(result)
        }
    }

    private func canStartLocked(
        _ s: State,
        volumeKey: VolumeKey,
        isStartupDisk: Bool,
        folderPath: String,
        readingClass: PlaceReadingClass
    ) -> Bool {
        let activeOnVolume = s.active.values.filter { $0.volumeKey == volumeKey && !$0.isOverdueReleased }
        if activeOnVolume.count >= Self.maxPerVolume { return false }
        if readingClass == .background {
            let bgCount = activeOnVolume.filter { $0.readingClass == .background }.count
            if bgCount >= Self.maxBackgroundPerVolume { return false }
        }
        if isStartupDisk {
            let folderOverdue = s.startupFolderOverdue[folderPath] ?? (0, 0)
            if folderOverdue.total >= Self.maxStartupFolderOverdue { return false }
            if s.startupDiskOverdue.total >= Self.maxStartupDiskOverdue { return false }
            if readingClass == .background {
                if folderOverdue.background >= Self.maxStartupFolderBackgroundOverdue { return false }
                if s.startupDiskOverdue.background >= Self.maxStartupDiskBackgroundOverdue { return false }
            }
        }
        return true
    }

    private func isRefusedLocked(
        _ s: State,
        volumeKey: VolumeKey,
        isStartupDisk: Bool,
        folderPath: String,
        now: Date
    ) -> Bool {
        if isStartupDisk {
            let folderOverdue = s.startupFolderOverdue[folderPath]?.total ?? 0
            if folderOverdue >= Self.maxStartupFolderOverdue { return true }
            if s.startupDiskOverdue.total >= Self.maxStartupDiskOverdue { return true }
            return false
        }
        let activeOnVolume = s.active.values.filter { $0.volumeKey == volumeKey }
        guard activeOnVolume.count >= Self.maxPerVolume else { return false }
        return activeOnVolume.allSatisfy { now.timeIntervalSince($0.startedAt) >= Self.overdueThreshold }
    }

    private func refuseBlockedQueuedLocked(_ s: inout State, now: Date) -> [@Sendable (PlaceReaderError) -> Void] {
        var refused: [@Sendable (PlaceReaderError) -> Void] = []
        var kept: [QueuedReading] = []
        for item in s.queue {
            if item.readingClass == .chosen && isRefusedLocked(s, volumeKey: item.volumeKey, isStartupDisk: item.isStartupDisk, folderPath: item.folderPath, now: now) {
                refused.append(item.refuse)
            } else {
                kept.append(item)
            }
        }
        s.queue = kept
        return refused
    }

    private func drainQueueLocked(_ s: inout State, now: Date) -> [@Sendable () -> Void] {
        var started: [@Sendable () -> Void] = []
        var remaining: [QueuedReading] = []
        for item in s.queue {
            guard !item.cancelled else { continue }
            if canStartLocked(s, volumeKey: item.volumeKey, isStartupDisk: item.isStartupDisk, folderPath: item.folderPath, readingClass: item.readingClass) {
                s.active[item.id] = ActiveReading(
                    id: item.id,
                    volumeKey: item.volumeKey,
                    isStartupDisk: item.isStartupDisk,
                    folderPath: item.folderPath,
                    readingClass: item.readingClass,
                    accessID: item.accessID,
                    startedAt: now
                )
                if let accessID = item.accessID {
                    s.accessLifecycles[accessID, default: AccessLifecycle()].inFlightCount += 1
                }
                started.append(item.start)
            } else {
                remaining.append(item)
            }
        }
        s.queue = remaining
        return started
    }

    private func placeIdentifier(for url: URL) -> String {
        if let vol = volumes.volume(for: url) {
            if vol.mountPath == "/" {
                return "root:\(url.deletingLastPathComponent().path)"
            }
            return "vol:\(vol.mountPath):\(vol.fsID.val0):\(vol.fsID.val1)"
        }
        return "unknown:\(url.deletingLastPathComponent().path)"
    }
}
