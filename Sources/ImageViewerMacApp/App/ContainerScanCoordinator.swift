import AppKit
import AVFoundation
import Foundation
import ImageViewerCore
import IOSurface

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
    @Published public private(set) var archiveCovers: [String: NSImage] = [:]
    @Published public private(set) var archiveStates: [String: ArchiveQualification] = [:]
    @Published public private(set) var videoDurations: [String: Double] = [:]
    @Published public private(set) var isScanning = false
    /// Size / date / tags of the current folder's media from the same listing, keyed by item id.
    @Published public private(set) var mediaInfo: [String: BrowserItem] = [:]
    /// `true` while EXIF capture dates load for the `.exifDate` sort (Q22 reading state).
    @Published public private(set) var isReadingCaptureDates = false
    /// Session-only EXIF date cache keyed by canonical path; `nil` value = read, no date.
    private var captureDates: [String: Date?] = [:]
    private var captureTask: Task<Void, Never>?

    public private(set) var generation: UInt64 = 0
    private let scanner: ContainerScanner
    private let client: IsolatedDecoderClient
    private var fillTask: Task<Void, Never>?
    private var durationTasks: [String: Task<Void, Never>] = [:]

    public init(client: IsolatedDecoderClient, scanner: ContainerScanner = ContainerScanner()) {
        self.client = client
        self.scanner = scanner
    }

    public func reset() {
        generation &+= 1
        fillTask?.cancel()
        fillTask = nil
        captureTask?.cancel()
        captureTask = nil
        isReadingCaptureDates = false
        for task in durationTasks.values { task.cancel() }
        durationTasks.removeAll()
        containers = []
        folderPreviewURLs = [:]
        folderPreviews = [:]
        archiveCovers = [:]
        archiveStates = [:]
        videoDurations = [:]
        mediaInfo = [:]
        isScanning = false
    }

    /// Lists `folder`'s direct containers synchronously, then fills previews in the background.
    public func scan(folder: URL, sortMode: NaturalSortMode, previewStyle: FolderPreviewStyle) {
        apply(Self.list(folder, scanner: scanner, sortMode: sortMode, previewStyle: previewStyle))
    }

    /// Lists again off the main actor after a file action (`018` T081). The result is dropped when
    /// another scan started meanwhile. Returns the folder's own media files in name order, or `nil`
    /// when this scan does not have the complete list.
    @discardableResult
    func rescan(folder: URL, sortMode: NaturalSortMode, previewStyle: FolderPreviewStyle) async -> [ImageEntry]? {
        let startedFor = generation
        let scanner = self.scanner
        let listing = await Task.detached(priority: .userInitiated) {
            Self.list(folder, scanner: scanner, sortMode: sortMode, previewStyle: previewStyle)
        }.value
        guard startedFor == generation else { return nil }
        apply(listing)
        return listing.entries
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

    private func apply(_ listing: Listing) {
        reset()
        let gen = generation
        containers = listing.containers
        mediaInfo = listing.mediaInfo
        guard !containers.isEmpty else { return }
        let previewURLs = listing.previewURLs
        folderPreviewURLs = previewURLs

        isScanning = true
        let archives = containers.filter { if case .archive = $0.kind { return true } else { return false } }
        let client = self.client
        fillTask = Task { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                var running = 0
                for archive in archives {
                    if running >= Self.maxConcurrentDecodes {
                        await group.next()
                        running -= 1
                    }
                    // `@Sendable` keeps the child nonisolated: on the macOS 15 toolchain a closure formed in
                    // this main-actor task would otherwise be main-actor isolated and unsendable.
                    group.addTask { @Sendable [weak self] in await self?.fillArchive(archive, generation: gen, client: client) }
                    running += 1
                }
                for (id, urls) in previewURLs {
                    for url in urls {
                        if running >= Self.maxConcurrentDecodes {
                            await group.next()
                            running -= 1
                        }
                        group.addTask { @Sendable [weak self] in await self?.fillFolderPreview(id: id, url: url, generation: gen, client: client) }
                        running += 1
                    }
                }
            }
            self?.finish(generation: gen)
        }
    }

    /// Reflects a color-tag change on a folder or archive card (`018` T069).
    func updateContainerTags(_ tagsByID: [String: Set<FinderColorTag>]) {
        guard !tagsByID.isEmpty else { return }
        containers = containers.map { item in
            guard let tags = tagsByID[item.id] else { return item }
            var updated = item
            updated.tags = tags
            return updated
        }
    }

    /// Awaits the background fill (tests and the performance harness).
    public func waitUntilIdle() async {
        await fillTask?.value
    }

    private func finish(generation gen: UInt64) {
        guard gen == generation else { return }
        isScanning = false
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
        } catch let error as ViewerError where [.helperCrashed, .helperTimedOut, .helperUnavailable].contains(error) {
            verdict = .transientFailure
        } catch {
            verdict = .corrupt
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

    private nonisolated func fillFolderPreview(id: String, url: URL, generation gen: UInt64, client: IsolatedDecoderClient) async {
        guard !Task.isCancelled,
              let frame = try? await client.decodeThumbnail(url: url, generationID: gen, maxPixelSize: ThumbnailSizeBucket.all[0], limits: .default)
        else { return }
        await MainActor.run {
            if let image = ThumbnailCoordinator.copyNSImage(from: frame) {
                self.apply(preview: image, for: id, generation: gen)
            }
        }
    }

    private func apply(archiveState: ArchiveQualification, for id: String, generation gen: UInt64) {
        guard gen == generation else { return }
        archiveStates[id] = archiveState
    }

    private func apply(cover: NSImage, for id: String, generation gen: UInt64) {
        guard gen == generation else { return }
        archiveCovers[id] = cover
    }

    private func apply(preview: NSImage, for id: String, generation gen: UInt64) {
        guard gen == generation else { return }
        folderPreviews[id, default: []].append(preview)
    }

    public func captureDate(for url: URL) -> Date? {
        captureDates[url.standardizedFileURL.path] ?? nil
    }

    public func hasCaptureDate(for url: URL) -> Bool {
        captureDates[url.standardizedFileURL.path] != nil
    }

    /// Reads EXIF capture dates inside `DecoderService.xpc` (concurrency `2`), then calls
    /// `completion` exactly once if the container has not changed meanwhile (Q22).
    public func loadCaptureDates(for entries: [ImageEntry], completion: @escaping @MainActor () -> Void) {
        captureTask?.cancel()
        let gen = generation
        let pending = entries.filter {
            $0.archiveDescriptor == nil && $0.mediaKind == .image && captureDates[$0.url.standardizedFileURL.path] == nil
        }.map(\.url)
        guard !pending.isEmpty else {
            isReadingCaptureDates = false
            completion()
            return
        }
        isReadingCaptureDates = true
        let client = self.client
        captureTask = Task { [weak self] in
            var results: [(String, Date?)] = []
            await withTaskGroup(of: (String, Date?).self) { group in
                var running = 0
                for url in pending {
                    if Task.isCancelled { break }
                    if running >= Self.maxConcurrentDecodes, let done = await group.next() {
                        results.append(done)
                        running -= 1
                    }
                    group.addTask {
                        let key = url.standardizedFileURL.path
                        let meta = try? await client.inspectMetadata(url: url, generationID: gen)
                        return (key, meta?.captureDate)
                    }
                    running += 1
                }
                for await done in group { results.append(done) }
            }
            guard let self, !Task.isCancelled, gen == self.generation else { return }
            for (key, date) in results { self.captureDates[key] = .some(date) }
            self.isReadingCaptureDates = false
            completion()
        }
    }

    /// Lazily loads a video's duration for the `MM:SS` badge (visible cards only).
    public func requestDuration(for entry: ImageEntry) {
        guard entry.mediaKind == .video, videoDurations[entry.id] == nil, durationTasks[entry.id] == nil else { return }
        let gen = generation
        let url = entry.url
        let id = entry.id
        durationTasks[id] = Task { [weak self] in
            let asset = AVURLAsset(url: url)
            let seconds = (try? await asset.load(.duration)).map(CMTimeGetSeconds)
            guard let self, gen == self.generation else { return }
            self.durationTasks[id] = nil
            if let seconds, seconds.isFinite, seconds >= 0 { self.videoDurations[id] = seconds }
        }
    }

    /// `MM:SS` (or `H:MM:SS`) for a duration in seconds.
    public nonisolated static func durationText(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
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
