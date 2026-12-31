import AVFoundation
import AppKit
import Foundation
import IOSurface
import ImageViewerCore

/// Generation-stamped background fill for the gallery browser (`017`, research R5, SC-006).
///
/// The first screen comes from one `ContainerScanner` listing. Counts, folder collages,
/// archive qualification/covers (inside `DecoderService.xpc`, concurrency `2`) and video
/// durations arrive later. Every result carries the generation it was started for and is
/// dropped when the container has changed since ("zero late writes").
@MainActor
public final class ContainerScanCoordinator: ObservableObject {
    public nonisolated static let collageImageCount = 4
    public static let maxConcurrentDecodes = 2

    /// Folders and archives of the current folder, natural order (FR-011).
    @Published public private(set) var containers: [BrowserItem] = []
    /// First four direct images per folder card, natural order (Q12).
    @Published public private(set) var folderPreviewURLs: [String: [URL]] = [:]
    @Published public private(set) var folderPreviews: [String: [NSImage]] = [:]
    /// The same pictures by their place among the folder's files: replies arrive in any order (`019` T111).
    private var previewSlots: [String: [Int: NSImage]] = [:]
    /// Counts the changes inside a folder. Pictures asked for before the last one are dropped.
    private var previewVersions: [String: Int] = [:]
    /// Folders that changed inside while a listing was read, with the number of the last listing started before.
    private var recentPreviewChanges: [(after: Int, id: String)] = []
    private var previewRule: (sortMode: NaturalSortMode, style: FolderPreviewStyle) = (.windowsCompatible, .collage)
    @Published public private(set) var archiveCovers: [String: NSImage] = [:]
    @Published public private(set) var archiveStates: [String: ArchiveQualification] = [:]
    @Published public private(set) var videoDurations: [String: Double] = [:]
    @Published public private(set) var isScanning = false
    /// Size / date / tags of the current folder's media from the same listing, keyed by item id.
    @Published public private(set) var mediaInfo: [String: BrowserItem] = [:]
    /// `true` while EXIF capture dates load for the `.exifDate` sort (Q22 reading state).
    @Published public private(set) var isReadingCaptureDates = false
    /// Session-only EXIF date cache keyed by standardized path; `nil` value = read, no date.
    private var captureDates: [String: Date?] = [:]
    private var captureReading = CaptureReading()

    /// The folder of the cards, and the order of its listings: one that started earlier never replaces
    /// one that started later (`019` T108).
    private var folder: URL?
    private var listingsStarted = 0
    private var listingApplied = 0
    private var openListings = 0
    /// Changes made while a listing is read, with the number of the last listing started before them.
    /// They are applied to such a listing as well.
    private var recentChanges: [(after: Int, apply: (inout Listing) -> Void)] = []
    /// Files that are gone although `mediaInfo` still has their details (`019` T109).
    private var hiddenIDs: Set<String> = []
    private var goneFiles: [GoneFiles] = []
    /// Files that Undo brought back since the last listing.
    private var returnedFiles: [GoneFiles] = []

    public private(set) var generation: UInt64 = 0
    private let scanner: ContainerScanner
    private let client: IsolatedDecoderClient
    private var placeReader: PlaceReader?
    private var rootBookmark: Data?
    /// What the background fill still has to do, for `maxConcurrentDecodes` workers.
    private enum FillJob: Sendable {
        case archive(BrowserItem)
        case preview(id: String, slot: Int, url: URL)
        /// Reads the folder again and replaces all its pictures at once.
        case folder(id: String, url: URL, version: Int, sortMode: NaturalSortMode, limit: Int)
    }
    private var fillQueue: [FillJob] = []
    /// Every worker ends when the queue is empty. They are counted one by one, so that a slow reply
    /// that keeps one of them busy never delays a job that is added later.
    private var fillWorkers: [Int: Task<Void, Never>] = [:]
    private var workersStarted = 0
    /// The number tells a reading that was given up apart from a later one for the same name.
    private(set) var durationTasks: [String: (number: Int, task: Task<Void, Never>)] = [:]
    private var durationsAsked = 0
    /// Grows when a duration, or the reading of one, was given up: cards on screen ask again (`019` T112).
    @Published private(set) var durationEpoch = 0

    public init(client: IsolatedDecoderClient, scanner: ContainerScanner = ContainerScanner(), placeReader: PlaceReader? = nil) {
        self.client = client
        self.scanner = scanner
        self.placeReader = placeReader
    }

    func configure(placeReader: PlaceReader, bookmark: Data?) {
        self.placeReader = placeReader
        self.rootBookmark = bookmark
    }

    public func reset() {
        clear()
        forgetDurations { _ in true }
        folder = nil
        listingApplied = listingsStarted  // one that is still being read is of the old place
        recentChanges = []
        recentPreviewChanges = []
        goneFiles = []
        endCaptureReading()
    }

    /// Empties the cards. The reading of capture dates goes on: it belongs to the folder, not to one
    /// listing of it (T110).
    private func clear() {
        generation &+= 1
        for worker in fillWorkers.values { worker.cancel() }
        fillWorkers = [:]
        fillQueue = []
        previewSlots = [:]
        previewVersions = [:]
        containers = []
        folderPreviewURLs = [:]
        folderPreviews = [:]
        archiveCovers = [:]
        archiveStates = [:]
        mediaInfo = [:]
        hiddenIDs = []
        returnedFiles = []
        isScanning = false
    }

    /// Set while the tab is hidden: nothing is decoded or read for its cards (`019` FR-011).
    private(set) var isSuspended = false

    /// Stops the background fill and the readings, and lets go of the pictures. The cards and the details that
    /// are known stay. The next listing after `resume()` fills the cards again.
    func suspend() {
        isSuspended = true
        generation &+= 1
        for worker in fillWorkers.values { worker.cancel() }
        fillWorkers = [:]
        fillQueue = []
        previewSlots = [:]
        previewVersions = [:]
        folderPreviews = [:]
        archiveCovers = [:]
        isScanning = false
        for reading in durationTasks.values { reading.task.cancel() }
        durationTasks = [:]
        endCaptureReading()
    }

    func resume() {
        guard isSuspended else { return }
        isSuspended = false
        durationEpoch += 1
    }

    /// Accepts container cards and media info already read by `PlaceReader`, showing the folder
    /// immediately before loading subfolder preview URLs and thumbnails in the background (`027` T014).
    func applyReading(
        folder: URL,
        cards: [DiskReadingItem],
        entries: [DiskReadingItem],
        sortMode: NaturalSortMode,
        previewStyle: FolderPreviewStyle
    ) {
        let prepared = Self.prepareReading(folder: folder, cards: cards, entries: entries)
        applyPreparedReading(
            folder: folder,
            containers: prepared.containers,
            mediaInfo: prepared.mediaInfo,
            sortMode: sortMode,
            previewStyle: previewStyle
        )
    }

    struct PreparedReading: Sendable {
        let containers: [BrowserItem]
        let mediaInfo: [String: BrowserItem]
    }

    /// Maps raw `DiskReadingItem` arrays into `BrowserItem`s off the main actor.
    nonisolated static func prepareReading(
        folder: URL,
        cards: [DiskReadingItem],
        entries: [DiskReadingItem]
    ) -> PreparedReading {
        let containerItems = cards.compactMap { browserItem(from: $0, in: folder) }
        var mediaMap: [String: BrowserItem] = [:]
        mediaMap.reserveCapacity(entries.count)
        for item in entries where !item.id.contains("/") {
            if let mapped = browserItem(from: item, in: folder) {
                mediaMap[mapped.id] = mapped
            }
        }
        return PreparedReading(containers: containerItems, mediaInfo: mediaMap)
    }

    func applyPreparedReading(
        folder: URL,
        containers: [BrowserItem],
        mediaInfo: [String: BrowserItem],
        sortMode: NaturalSortMode,
        previewStyle: FolderPreviewStyle
    ) {
        if folder != self.folder {
            reset()
            self.folder = folder
        }
        previewRule = (sortMode, previewStyle)
        listingsStarted += 1
        let listing = Listing(containers: containers, mediaInfo: mediaInfo, previewURLs: [:], entries: nil)
        apply(listing, number: listingsStarted, loadPreviewsInBackground: previewStyle != .icon)
    }

    private nonisolated static func browserItem(from item: DiskReadingItem, in folder: URL) -> BrowserItem? {
        let isFolder = item.kind == .folder
        let url = folder.appendingPathComponent(item.id, isDirectory: isFolder)
        let tags = Set(item.tagRawValues.compactMap(FinderColorTag.init(rawValue:)))
        let kind: ItemKind
        var entry: ImageEntry?
        switch item.kind {
        case .folder:
            kind = .folder
        case .archive:
            guard let raw = item.archiveFormatRaw, let format = ArchiveFormat(rawValue: raw) else { return nil }
            kind = .archive(format)
        case .image:
            kind = .image
            entry = ImageEntry(id: item.id, url: url, detectedFormat: nil, fileSizeBytes: item.fileSize, mediaKind: .image)
        case .video:
            kind = .video
            entry = ImageEntry(id: item.id, url: url, detectedFormat: nil, fileSizeBytes: item.fileSize, mediaKind: .video)
        case .unsupported:
            return nil
        }
        return BrowserItem(
            id: item.id,
            kind: kind,
            name: item.name,
            url: url,
            fileSize: item.fileSize,
            modifiedAt: item.modifiedAt,
            tags: tags,
            entry: entry
        )
    }

    /// Lists again through `PlaceReader` off the main actor after a file action (`018` T081, `027` T023).
    /// Applies nothing when the folder could not be listed. Returns the folder's own media
    /// files in name order, or `nil` when this scan does not have the complete list, failed, or when
    /// a listing that started later, or another folder, is shown by now.
    @discardableResult
    func rescan(
        folder: URL,
        sortMode: NaturalSortMode,
        previewStyle: FolderPreviewStyle,
        placeReader: PlaceReader? = nil,
        bookmark: Data? = nil
    ) async -> [ImageEntry]? {
        if let placeReader {
            configure(placeReader: placeReader, bookmark: bookmark ?? rootBookmark)
        }
        let activeReader = placeReader ?? self.placeReader
        let activeBookmark = bookmark ?? self.rootBookmark
        openListings += 1
        defer {
            openListings -= 1
            if openListings == 0 {
                recentChanges = []
                recentPreviewChanges = []
            }
        }
        let scanner = self.scanner
        var attempt = 0
        while true {
            attempt += 1
            listingsStarted += 1
            let number = listingsStarted
            let listing: Listing?
            if let activeReader, let activeBookmark, !activeBookmark.isEmpty {
                // When another listing is already open or a file changed mid-listing, bypass PlaceReader's
                // join table so we never reuse a stale pre-change snapshot (`019` T108).
                listing = await Self.listWithPlaceReader(
                    folder,
                    reader: activeReader,
                    bookmark: activeBookmark,
                    sortMode: sortMode,
                    previewStyle: previewStyle,
                    bypassJoin: openListings > 1 || attempt > 1
                )
            } else {
                listing = await Task.detached(priority: .userInitiated) {
                    Self.list(folder, scanner: scanner, sortMode: sortMode, previewStyle: previewStyle)
                }.value
            }
            guard let listing else { return nil }
            guard number > listingApplied, folder == self.folder else { return nil }
            // Files changed while they were listed: the listing may have either state of them.
            if attempt < 3, recentChanges.contains(where: { $0.after >= number }) { continue }
            previewRule = (sortMode, previewStyle)
            apply(listing, number: number, loadPreviewsInBackground: activeReader != nil && previewStyle != .icon)
            return listing.entries
        }
    }

    private nonisolated static func listWithPlaceReader(
        _ folder: URL,
        reader: PlaceReader,
        bookmark: Data,
        sortMode: NaturalSortMode,
        previewStyle: FolderPreviewStyle,
        bypassJoin: Bool = false
    ) async -> Listing? {
        let result: Result<PlaceReading, PlaceReaderError> = await withCheckedContinuation { continuation in
            if bypassJoin {
                let readerAccess = reader.access
                let thread = Thread {
                    readerAccess.listFolder(bookmark, folder.path, false, sortMode) { outcome in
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
                            continuation.resume(returning: .success(reading))
                        case .failure(let error):
                            if error == .serviceUnavailable {
                                reader.resetAfterServiceEnd()
                            }
                            continuation.resume(returning: .failure(.readingFailed(error)))
                        }
                    }
                }
                thread.name = "Fresh folder rescan"
                thread.qualityOfService = .userInitiated
                thread.start()
            } else {
                reader.listFolder(
                    bookmark: bookmark,
                    url: folder,
                    recursive: false,
                    sortMode: sortMode,
                    readingClass: .chosen,
                    accessID: nil
                ) { outcome in
                    continuation.resume(returning: outcome)
                }
            }
        }
        guard case .success(let reading) = result else { return nil }
        let containerItems = reading.cards.compactMap { browserItem(from: $0, in: folder) }
        var mediaMap: [String: BrowserItem] = [:]
        var mediaEntries: [ImageEntry] = []
        mediaMap.reserveCapacity(reading.entries.count)
        mediaEntries.reserveCapacity(reading.entries.count)
        for item in reading.entries where !item.id.contains("/") {
            if let mapped = browserItem(from: item, in: folder) {
                mediaMap[mapped.id] = mapped
                if let entry = mapped.entry {
                    mediaEntries.append(entry)
                }
            }
        }
        let hasCompleteEntries = containerItems.isEmpty || (containerItems.count + reading.entries.count) < DirectoryEnumerator.defaultMaxEntries
        return Listing(
            containers: containerItems,
            mediaInfo: mediaMap,
            previewURLs: [:],
            entries: hasCompleteEntries ? mediaEntries : nil
        )
    }

    /// One folder listing: containers, media info by id, and the preview images of each folder.
    private struct Listing: Sendable {
        var containers: [BrowserItem] = []
        var mediaInfo: [String: BrowserItem] = [:]
        var previewURLs: [String: [URL]] = [:]
        /// `nil` when the folder could not be read, or containers used up part of the entry limit.
        var entries: [ImageEntry]?
    }

    private nonisolated static func list(
        _ folder: URL, scanner: ContainerScanner, sortMode: NaturalSortMode, previewStyle: FolderPreviewStyle
    ) -> Listing {
        let scanned = try? scanner.scanFolder(folder, recursive: false, sortMode: sortMode)
        let items = scanned ?? []
        var listing = Listing()
        listing.containers = items.filter { $0.kind.isContainer }
        if scanned != nil, listing.containers.isEmpty || items.count < DirectoryEnumerator.defaultMaxEntries {
            listing.entries = items.compactMap(\.entry)
        }
        listing.mediaInfo = Dictionary(items.filter { !$0.kind.isContainer }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if previewStyle != .icon {
            let limit = previewStyle == .collage ? collageImageCount : 1
            for item in listing.containers where item.kind == .folder {
                listing.previewURLs[item.id] = directImageURLs(in: item.url, limit: limit, sortMode: sortMode)
            }
        }
        return listing
    }

    private func apply(_ read: Listing, number: Int, loadPreviewsInBackground: Bool = false) {
        var listing = read
        for change in recentChanges where change.after >= number { change.apply(&listing) }
        listingApplied = number
        let earlier = mediaInfo
        for index in goneFiles.indices where goneFiles[index].earlier == nil { goneFiles[index].earlier = earlier }
        let known = Dictionary(uniqueKeysWithValues: videoDurations.keys.map { ($0, info(for: $0)) })
        clear()
        let gen = generation
        containers = listing.containers
        mediaInfo = listing.mediaInfo
        // Durations stay with files that are still listed. A listing has no files of listed subfolders.
        forgetDurations { id in
            guard !id.contains("/") else { return false }
            guard let now = listing.mediaInfo[id] else { return true }
            guard let before = known[id] ?? nil else { return false }
            return now.fileSize != before.fileSize || now.modifiedAt != before.modifiedAt
        }
        guard !containers.isEmpty else { return }
        let previewURLs = listing.previewURLs
        folderPreviewURLs = previewURLs

        isScanning = true
        for item in containers { if case .archive = item.kind { fillQueue.append(.archive(item)) } }
        for item in containers {
            for (slot, url) in (previewURLs[item.id] ?? []).enumerated() { fillQueue.append(.preview(id: item.id, slot: slot, url: url)) }
        }
        let changedIDs = Set(recentPreviewChanges.filter { $0.after >= number }.map(\.id))
        if loadPreviewsInBackground, !isSuspended {
            let folderItems = containers.filter { $0.kind == .folder && !changedIDs.contains($0.id) }
            if !folderItems.isEmpty {
                let rule = previewRule
                let limit = rule.style == .collage ? Self.collageImageCount : 1
                let activeReader = self.placeReader
                let activeBookmark = self.rootBookmark
                Task { [weak self] in
                    var found: [String: [URL]] = [:]
                    for item in folderItems {
                        if Task.isCancelled { return }
                        if let activeReader, let activeBookmark, !activeBookmark.isEmpty {
                            found[item.id] = await Self.directImageURLs(
                                in: item.url,
                                limit: limit,
                                sortMode: rule.sortMode,
                                reader: activeReader,
                                bookmark: activeBookmark
                            )
                        } else {
                            found[item.id] = await Task.detached(priority: .utility) {
                                Self.directImageURLs(in: item.url, limit: limit, sortMode: rule.sortMode)
                            }.value
                        }
                    }
                    let discovered = found
                    guard let self, self.generation == gen, !self.isSuspended else { return }
                    for item in folderItems {
                        guard self.previewVersions[item.id] == nil, let urls = discovered[item.id] else { continue }
                        self.folderPreviewURLs[item.id] = urls
                        for (slot, url) in urls.enumerated() {
                            self.fillQueue.append(.preview(id: item.id, slot: slot, url: url))
                        }
                    }
                    self.startFill()
                }
            }
        }
        startFill()
        // The listing may have read these folders before they changed.
        refreshPreviews(of: changedIDs)
    }

    /// Shows the pictures of direct subfolders whose own files changed, without listing the cards again
    /// (`019` T111). The old pictures stay until the new ones are there.
    func refreshPreviews(of ids: Set<String>) {
        guard !ids.isEmpty else { return }
        if openListings > 0 { recentPreviewChanges += ids.map { (listingsStarted, $0) } }
        guard previewRule.style != .icon, !isSuspended else { return }
        let limit = previewRule.style == .collage ? Self.collageImageCount : 1
        let folders = containers.filter { $0.kind == .folder && ids.contains($0.id) }
        guard !folders.isEmpty else { return }
        fillQueue.removeAll { job in
            switch job {
            case .archive: false
            case .preview(let id, _, _), .folder(let id, _, _, _, _): ids.contains(id)
            }
        }
        fillQueue.insert(contentsOf: folders.map { item in
            let version = (previewVersions[item.id] ?? 0) + 1
            previewVersions[item.id] = version
            return .folder(id: item.id, url: item.url, version: version, sortMode: previewRule.sortMode, limit: limit)
        }, at: 0)
        startFill()
    }

    private func startFill() {
        guard !isSuspended else { isScanning = false; return }
        let (gen, client) = (generation, self.client)
        for _ in 0..<min(Self.maxConcurrentDecodes - fillWorkers.count, fillQueue.count) {
            workersStarted += 1
            let worker = workersStarted
            fillWorkers[worker] = Task { [weak self] in
                while let job = self?.nextJob(for: worker, generation: gen) { await self?.run(job, generation: gen, client: client) }
            }
        }
    }

    private func nextJob(for worker: Int, generation gen: UInt64) -> FillJob? {
        guard gen == generation else { return nil }
        if !fillQueue.isEmpty { return fillQueue.removeFirst() }
        fillWorkers[worker] = nil
        if fillWorkers.isEmpty { isScanning = false }
        return nil
    }

    private nonisolated func run(_ job: FillJob, generation gen: UInt64, client: IsolatedDecoderClient) async {
        switch job {
        case .archive(let item):
            await fillArchive(item, generation: gen, client: client)
        case .preview(let id, let slot, let url):
            await fillFolderPreview(id: id, slot: slot, url: url, generation: gen, client: client)
        case .folder(let id, let url, let version, let sortMode, let limit):
            await refillFolder(id: id, url: url, version: version, sortMode: sortMode, limit: limit, generation: gen, client: client)
        }
    }

    /// Reflects a color-tag change on a folder or archive card (`018` T069).
    func updateContainerTags(_ tagsByID: [String: Set<FinderColorTag>]) {
        guard !tagsByID.isEmpty else { return }
        change { listing in
            listing.containers = listing.containers.map { item in
                guard let tags = tagsByID[item.id] else { return item }
                var updated = item
                updated.tags = tags
                return updated
            }
        }
    }

    /// Files that an operation took away. Their details are only hidden, not copied, because 10,000 of
    /// them would hold the main actor; Undo shows them again.
    private struct GoneFiles {
        let operation: OperationID
        var ids: Set<String>
        /// The details from before the folder was listed again, or `nil` while `mediaInfo` still has them.
        var earlier: [String: BrowserItem]?
        /// Details that had to make room in `mediaInfo` for another file with the name.
        var replaced: [String: BrowserItem] = [:]
        /// Every window has one Undo step; older operations cannot be undone any more.
        static let limit = 8

        func item(_ id: String) -> BrowserItem? { ids.contains(id) ? replaced[id] ?? earlier?[id] : nil }
    }

    /// What the listing knows about a file: never the details of another one that had its name (`019` T109).
    func info(for id: String) -> BrowserItem? {
        if hiddenIDs.contains(id) { return nil }
        if let item = mediaInfo[id] { return item }
        for files in returnedFiles { if let item = files.item(id) { return item } }
        return nil
    }

    /// Follows the files of an operation: cards and details of `removed` ones leave, those of `renamed`
    /// ones move to the new name, and those of `added` ones come back when `undone` took them away.
    func updateDetails(removed: Set<String>, renamed: [String: String], added: Set<String>, operation: OperationID, undone: OperationID?) {
        var returned: GoneFiles?
        if let undone, let index = goneFiles.firstIndex(where: { $0.operation == undone }) {
            var files = goneFiles.remove(at: index)
            files.ids.formIntersection(added)
            hiddenIDs.subtract(files.ids)
            if files.earlier != nil || !files.replaced.isEmpty { returnedFiles.append(files) }
            files.earlier = files.earlier ?? mediaInfo
            returned = files
        }
        if !removed.isEmpty {
            hiddenIDs.formUnion(removed)
            goneFiles = (goneFiles + [GoneFiles(operation: operation, ids: removed)]).suffix(GoneFiles.limit)
        }
        var moved: [String: BrowserItem?] = [:]
        for (old, new) in renamed {
            moved[new] = .some(info(for: old)?.renamed(to: new))
            for index in returnedFiles.indices { returnedFiles[index].ids.subtract([old, new]) }
            if hiddenIDs.remove(new) != nil, let index = goneFiles.lastIndex(where: { $0.earlier == nil && $0.ids.contains(new) }) {
                goneFiles[index].replaced[new] = mediaInfo[new]
            }
        }
        moveDurations(removed: removed, renamed: renamed)
        let hasCards = containers.contains { removed.contains($0.id) }
        if hasCards || !renamed.isEmpty {
            var shown = Listing(containers: containers, mediaInfo: mediaInfo)
            Self.update(&shown, removed: hasCards ? removed : [], renamed: renamed, moved: moved, returned: nil)
            containers = shown.containers
            mediaInfo = shown.mediaInfo
        } else if !removed.isEmpty || undone != nil {
            objectWillChange.send()
        }
        guard openListings > 0 else { return }
        recentChanges.append((listingsStarted, { Self.update(&$0, removed: removed, renamed: renamed, moved: moved, returned: returned) }))
    }

    private static func update(_ listing: inout Listing, removed: Set<String>, renamed: [String: String],
                               moved: [String: BrowserItem?], returned: GoneFiles?) {
        for id in removed { listing.mediaInfo[id] = nil }
        if !removed.isEmpty { listing.containers.removeAll { removed.contains($0.id) } }
        for old in renamed.keys { listing.mediaInfo[old] = nil }
        for (id, item) in moved { listing.mediaInfo[id] = item }
        if let returned { for id in returned.ids where listing.mediaInfo[id] == nil { listing.mediaInfo[id] = returned.item(id) } }
    }

    /// Applies a change to the cards that are shown, and to every listing that is being read.
    private func change(_ change: @escaping (inout Listing) -> Void) {
        var shown = Listing(containers: containers, mediaInfo: mediaInfo)
        change(&shown)
        if shown.containers != containers { containers = shown.containers }
        mediaInfo = shown.mediaInfo
        if openListings > 0 { recentChanges.append((listingsStarted, change)) }
    }

    /// Awaits the background fill (tests and the performance harness).
    public func waitUntilIdle() async {
        while let worker = fillWorkers.values.first { await worker.value }
    }

    private nonisolated func fillArchive(_ item: BrowserItem, generation gen: UInt64, client: IsolatedDecoderClient) async {
        let verdict: ArchiveQualification
        var firstEntry: ArchiveEntryDescriptor?
        do {
            let index = try await client.indexArchive(url: item.url, generationID: gen, maxEntries: ZipArchiveReader.maxAllowedEntries)
            if index.entries.isEmpty {
                verdict = .empty
            } else if index.hasEncryptedEntries {
                verdict = .encrypted  // lock badge only: no cover decode, no password prompt
            } else {
                verdict = .hasImages
                firstEntry = index.entries.first
            }
        } catch {
            verdict = archiveErrorMessageKey(for: error) == "error.placeUnread" ? .transientFailure : .corrupt
        }
        await apply(archiveState: verdict, for: item.id, generation: gen)

        guard let firstEntry, !Task.isCancelled else { return }
        if let frame = try? await client.decodeArchiveThumbnail(
            url: item.url,
            generationID: gen,
            descriptor: firstEntry,
            passwordData: nil,
            maxPixelSize: ThumbnailSizeBucket.all[1],
            limits: .default
        ) {
            // `NSImage` is not `Sendable` on the macOS 15 SDK: build and store it in one main-actor hop.
            await MainActor.run {
                if let image = ThumbnailCoordinator.copyNSImage(from: frame) {
                    self.apply(cover: image, for: item.id, generation: gen)
                }
            }
        }
    }

    private nonisolated func fillFolderPreview(id: String, slot: Int, url: URL, generation gen: UInt64, client: IsolatedDecoderClient) async {
        guard let frame = try? await client.decodeThumbnail(url: url, generationID: gen, maxPixelSize: ThumbnailSizeBucket.all[0], limits: .default)
        else { return }
        await MainActor.run {
            // Version 0: the folder has not changed since the listing that asked for this picture.
            guard gen == self.generation, self.previewVersions[id] == nil, let image = ThumbnailCoordinator.copyNSImage(from: frame) else { return }
            self.previewSlots[id, default: [:]][slot] = image
            self.showPreviews(of: id)
        }
    }

    private nonisolated func refillFolder(id: String, url: URL, version: Int, sortMode: NaturalSortMode, limit: Int,
                                          generation gen: UInt64, client: IsolatedDecoderClient) async {
        let (activeReader, activeBookmark) = await MainActor.run { (self.placeReader, self.rootBookmark) }
        let urls: [URL]
        if let activeReader, let activeBookmark, !activeBookmark.isEmpty {
            urls = await Self.directImageURLs(
                in: url,
                limit: limit,
                sortMode: sortMode,
                reader: activeReader,
                bookmark: activeBookmark
            )
        } else {
            urls = Self.directImageURLs(in: url, limit: limit, sortMode: sortMode)
        }
        var frames: [(slot: Int, frame: IsolatedDecodedFrame)] = []
        for (slot, url) in urls.enumerated() {
            guard await isCurrent(id, version: version, generation: gen) else { return }
            if let frame = try? await client.decodeThumbnail(url: url, generationID: gen, maxPixelSize: ThumbnailSizeBucket.all[0], limits: .default) {
                frames.append((slot, frame))
            }
        }
        let decoded = frames
        await MainActor.run {
            guard self.isCurrent(id, version: version, generation: gen) else { return }
            self.folderPreviewURLs[id] = urls
            self.previewSlots[id] = Dictionary(uniqueKeysWithValues: decoded.compactMap { slot, frame in
                ThumbnailCoordinator.copyNSImage(from: frame).map { (slot, $0) }
            })
            self.showPreviews(of: id)
        }
    }

    private func isCurrent(_ id: String, version: Int, generation gen: UInt64) -> Bool {
        gen == generation && previewVersions[id] == version
    }

    private func showPreviews(of id: String) {
        folderPreviews[id] = (previewSlots[id] ?? [:]).sorted { $0.key < $1.key }.map(\.value)
    }

    private func apply(archiveState: ArchiveQualification, for id: String, generation gen: UInt64) {
        guard gen == generation else { return }
        archiveStates[id] = archiveState
    }

    private func apply(cover: NSImage, for id: String, generation gen: UInt64) {
        guard gen == generation else { return }
        archiveCovers[id] = cover
    }

    // MARK: Capture dates (Q22, `019` T110)

    /// Which files still wait for their capture date. The dates are used together, when all are there.
    private struct CaptureReading {
        var id = UUID()
        var queue: [URL] = []
        var inFlight: Set<String> = []
        /// Files that went away or got another name while their reply was on the way.
        var outdated: Set<String> = []
        /// Dates read so far. They stay when the reading ends early.
        var read: [String: Date?] = [:]
        var isRunning = false
        var completion: (@MainActor () -> Void)?
    }

    public func captureDate(for url: URL) -> Date? {
        captureDates[Self.captureKey(url)] ?? nil
    }

    public func hasCaptureDate(for url: URL) -> Bool {
        captureDates[Self.captureKey(url)] != nil
    }

    private static func captureKey(_ url: URL) -> String { ContainerLocation.normalizeCanonicalPath(url.path) }

    /// Reads EXIF capture dates inside `DecoderService.xpc` (concurrency `2`), then calls
    /// `completion` once if the container has not changed meanwhile (Q22). While dates are being read,
    /// a further call only replaces the files that are waited for.
    public func loadCaptureDates(for entries: [ImageEntry], completion: @escaping @MainActor () -> Void) {
        guard !isSuspended else { return }
        captureReading.completion = completion
        captureReading.queue = entries.filter { $0.archiveDescriptor == nil && $0.mediaKind == .image }.map(\.url).filter { url in
            let key = Self.captureKey(url)
            return captureDates[key] == nil && captureReading.read[key] == nil
                && (!captureReading.inFlight.contains(key) || captureReading.outdated.contains(key))
        }
        isReadingCaptureDates = true
        continueCaptureReading()
    }

    private func continueCaptureReading() {
        guard !captureReading.isRunning else { return }
        guard !captureReading.queue.isEmpty else {
            guard captureReading.inFlight.isEmpty else { return }
            captureDates.merge(captureReading.read) { _, new in new }
            captureReading.read = [:]
            isReadingCaptureDates = false
            let completion = captureReading.completion
            captureReading.completion = nil
            completion?()
            return
        }
        captureReading.isRunning = true
        let (id, client) = (captureReading.id, self.client)
        Task { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                for _ in 0..<Self.maxConcurrentDecodes {
                    group.addTask { @Sendable [weak self] in
                        while let (url, generation) = await self?.nextCapture(id) {
                            let meta = try? await client.inspectMetadata(url: url, generationID: generation)
                            await self?.finishCapture(id, url: url, date: meta?.captureDate)
                        }
                    }
                }
            }
            guard let self, captureReading.id == id else { return }
            captureReading.isRunning = false
            continueCaptureReading()
        }
    }

    private func nextCapture(_ id: UUID) -> (URL, UInt64)? {
        guard captureReading.id == id, !captureReading.queue.isEmpty else { return nil }
        let url = captureReading.queue.removeFirst()
        captureReading.inFlight.insert(Self.captureKey(url))
        return (url, generation)
    }

    private func finishCapture(_ id: UUID, url: URL, date: Date?) {
        guard captureReading.id == id else { return }
        let key = Self.captureKey(url)
        captureReading.inFlight.remove(key)
        if captureReading.outdated.remove(key) == nil { captureReading.read[key] = .some(date) }
    }

    private func endCaptureReading() {
        let read = captureReading.read
        captureReading = CaptureReading()
        captureReading.read = read
        isReadingCaptureDates = false
    }

    /// Moves the dates of files that got a new name, drops those of files that are gone, and puts
    /// `restored` ones back. Paths are canonical. Returns the dates of the removed files.
    func updateCaptureDates(removed: Set<String>, renamed: [String: String], restored: [String: Date?]) -> [String: Date?] {
        guard !captureDates.isEmpty || !captureReading.read.isEmpty || isReadingCaptureDates || !restored.isEmpty else { return [:] }
        var folders: [String: String] = [:]
        func key(_ path: String) -> String {
            guard let slash = path.utf8.lastIndex(of: UInt8(ascii: "/")) else { return path }
            let folder = String(path[..<slash])
            let standardized = folders[folder] ?? ContainerLocation.normalizeCanonicalPath(folder.isEmpty ? "/" : folder)
            folders[folder] = standardized
            return standardized + path[slash...]
        }
        func take(_ path: String) -> Date?? {
            let key = key(path)
            if captureReading.inFlight.contains(key) { captureReading.outdated.insert(key) }
            let read = captureReading.read.removeValue(forKey: key)
            return captureDates.removeValue(forKey: key) ?? read
        }
        if isReadingCaptureDates {
            // Not to be read any more under the old name, and to be read under the new one.
            let gone = Set((Array(removed) + renamed.keys).map(key))
            let waiting = Set(captureReading.queue.lazy.map(Self.captureKey)).union(captureReading.inFlight)
            captureReading.queue.removeAll { gone.contains(Self.captureKey($0)) }
            captureReading.queue += renamed.filter { waiting.contains(key($0.key)) }.map { URL(fileURLWithPath: key($0.value), isDirectory: false) }
        }
        var lost: [String: Date?] = [:]
        for path in removed { if let date = take(path) { lost[path] = .some(date) } }
        var known = restored
        for (path, date) in renamed.map({ ($1, take($0)) }) { if let date { known[path] = .some(date) } }
        // Dates of files that are still being read wait for the others, see `loadCaptureDates`.
        for (path, date) in known {
            if isReadingCaptureDates { captureReading.read[key(path)] = .some(date) } else { captureDates[key(path)] = .some(date) }
        }
        return lost
    }

    // MARK: Video durations (`019` T112)

    /// Lazily loads a video's duration for the `MM:SS` badge (visible cards only).
    public func requestDuration(for entry: ImageEntry) {
        guard !isSuspended, entry.mediaKind == .video, videoDurations[entry.id] == nil, durationTasks[entry.id] == nil else { return }
        let url = entry.url
        let id = entry.id
        let reader = self.placeReader
        let bookmark = self.rootBookmark
        let decoderClient = self.client
        durationsAsked += 1
        let number = durationsAsked
        durationTasks[id] = (number, Task { [weak self] in
            let seconds = await Self.readDuration(of: url, placeReader: reader, bookmark: bookmark, decoderClient: decoderClient)
            guard let self, durationTasks[id]?.number == number else { return }
            durationTasks[id] = nil
            if let seconds, seconds.isFinite, seconds >= 0 { videoDurations[id] = seconds }
        })
    }

    /// The same check as for playing and thumbnails comes first via `PlaceReader` off the main actor:
    /// macOS never parses a file that only has the name of a video, or a symbolic link (`V3`, `019` T195,
    /// `027` R7, T027). `AVFoundation` concurrency is bounded to `<= 8` even after callers give up.
    /// `.webm` durations are read exclusively via bounded `inspectWebM` (`022`, `FR-012`).
    private nonisolated static func readDuration(
        of url: URL,
        placeReader: PlaceReader?,
        bookmark: Data?,
        decoderClient: IsolatedDecoderClient
    ) async -> Double? {
        if url.pathExtension.lowercased() == "webm" {
            return await VideoReadingGate.shared.run { () async -> Double? in
                guard !Task.isCancelled else { return nil }
                return try? await decoderClient.inspectWebM(url: url).durationSeconds
            } ?? nil
        }
        let checkResult = await VideoReadingGate.checkVideoLeadingBytes(
            url: url,
            placeReader: placeReader,
            bookmark: bookmark
        )
        guard case .success = checkResult, !Task.isCancelled else { return nil }
        return await VideoReadingGate.shared.run { () async -> Double? in
            (try? await AVURLAsset(url: url).load(.duration)).map(CMTimeGetSeconds)
        } ?? nil
    }

    /// Gives up the durations, and the reading of them, for the IDs that `isGone` names.
    private func forgetDurations(_ isGone: (String) -> Bool) {
        let gone = Set(videoDurations.keys).union(durationTasks.keys).filter(isGone)
        guard !gone.isEmpty else { return }
        for id in gone { durationTasks.removeValue(forKey: id)?.task.cancel() }
        videoDurations = videoDurations.filter { !gone.contains($0.key) }
        durationEpoch += 1
    }

    /// Durations leave with removed files, also with a folder above them, and follow renamed ones. What
    /// was still being read for a renamed file is read again under its new name.
    private func moveDurations(removed: Set<String>, renamed: [String: String]) {
        let moved = renamed.compactMap { old, new in videoDurations[old].map { (new, $0) } }
        let left = removed.union(renamed.keys)
        forgetDurations { id in
            var path = Substring(id)
            while true {
                if left.contains(String(path)) { return true }
                guard let slash = path.lastIndex(of: "/") else { return false }
                path = path[..<slash]
            }
        }
        if !moved.isEmpty { videoDurations.merge(moved) { _, new in new } }
    }

    /// `MM:SS` (or `H:MM:SS`) for a duration in seconds.
    public nonisolated static func durationText(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    /// First `limit` direct, non-symlink supported images of `folder` read through `PlaceReader` (background class).
    nonisolated static func directImageURLs(
        in folder: URL,
        limit: Int,
        sortMode: NaturalSortMode,
        reader: PlaceReader,
        bookmark: Data
    ) async -> [URL] {
        guard limit > 0 else { return [] }
        let result: Result<PlaceReading, PlaceReaderError> = await withCheckedContinuation { continuation in
            reader.listFolder(
                bookmark: bookmark,
                url: folder,
                recursive: false,
                sortMode: sortMode,
                readingClass: .background,
                accessID: nil
            ) { outcome in
                continuation.resume(returning: outcome)
            }
        }
        guard case .success(let reading) = result else { return [] }
        let images = reading.entries.filter { $0.kind == .image && !$0.id.contains("/") }.map {
            folder.appendingPathComponent($0.id, isDirectory: false)
        }
        return Array(NaturalFilenameComparator.sorted(images, mode: sortMode) { $0.lastPathComponent }.prefix(max(limit, 0)))
    }

    /// First `limit` direct, non-symlink supported images of `folder` in natural order (Q12).
    public nonisolated static func directImageURLs(in folder: URL, limit: Int, sortMode: NaturalSortMode) -> [URL] {
        let keys: [URLResourceKey] = [.isSymbolicLinkKey, .isRegularFileKey]
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        ) else { return [] }
        let images = children.filter { url in
            guard DirectoryEnumerator.candidateExtensions.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: Set(keys)) else { return false }
            return values.isSymbolicLink != true && values.isRegularFile == true
        }
        return Array(NaturalFilenameComparator.sorted(images, mode: sortMode) { $0.lastPathComponent }.prefix(max(limit, 0)))
    }
}
