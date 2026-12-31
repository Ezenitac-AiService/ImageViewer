import AVFoundation
import AppKit
import CoreGraphics
import Foundation
import IOSurface
import ImageViewerCore

/// Manages lazy, bounded, fault-isolated thumbnail decoding for the bottom strip (`010-thumbnail-strip`).
///
/// Key guarantees:
/// - Owns a **separate** `IsolatedDecoderClient` connection (`T1`, `S1`).
/// - Caps visible thumbnail requests at **max `2` concurrent** (`FR-005`).
/// - Bounded idle lookahead prefetch (`±6` entries, **max `1` concurrent at `.utility`**)
///   strictly when `MountedVolumes` marks the volume local (`nil`/`false` = OFF, fail-closed `P1`).
/// - Separate `ThumbnailLRUCache` (`<= 64` entries / `<= 16 MB`) for the strip, and a separate
///   browser cache (`<= 512` / `<= 96 MB`) with bucketed sizes (`017`, research R4).
/// - Safe `IOSurfaceLock(.readOnly)` pixel copy into owned `NSImage` (zero dangling pointers).
@MainActor
public final class ThumbnailCoordinator: ObservableObject {
    @Published public private(set) var images: [String: NSImage] = [:]
    @Published public private(set) var states: [String: ThumbnailItemState] = [:]

    private let client: IsolatedDecoderClient
    private let volumes: MountedVolumes
    private var placeReader: PlaceReader?
    private var rootBookmark: Data?
    private var cache = ThumbnailLRUCache<NSImage>(profile: .strip)
    private var browserCache = ThumbnailLRUCache<NSImage>(profile: .browser)
    /// Bumped by `resetForNewSession()`: cards that stay on screen must request again.
    @Published public private(set) var sessionEpoch: UInt64 = 0

    /// `generationID` tells a cancelled decode that ends late apart from its replacement.
    private struct InFlightDecode {
        let generationID: UInt64
        let task: Task<Void, Never>
    }
    private var inFlightTasks: [String: InFlightDecode] = [:]
    /// On-screen cards per entry. The same entry can briefly have two (strip and browser, or a card
    /// moving between rows), so one card disappearing must not cancel the other's request.
    private var owners: [String: Set<UUID>] = [:]
    private struct PendingRequest {
        let entry: ImageEntry
        let key: ThumbnailCacheKey
        let profile: ThumbnailCacheProfile
    }
    private var pendingQueue: [PendingRequest] = []
    private var prefetchTask: Task<Void, Never>?
    private var nextGenerationID: UInt64 = 1
    public var activeArchivePasswordData: Data?

    public var activeVisibleCount: Int { inFlightTasks.count }
    public var pendingVisibleCount: Int { pendingQueue.count }
    public var cachedCount: Int { cache.count }
    public var browserCachedCount: Int { browserCache.count }

    public init(
        client: IsolatedDecoderClient = IsolatedDecoderClient(timeoutDuration: .seconds(10)),
        volumes: MountedVolumes = MountedVolumes(),
        placeReader: PlaceReader? = nil
    ) {
        self.client = client
        self.volumes = volumes
        self.placeReader = placeReader
    }

    func configure(placeReader: PlaceReader, bookmark: Data?) {
        self.placeReader = placeReader
        self.rootBookmark = bookmark
    }

    /// Set while the tab is hidden: its cards stay in the view tree and would load again (`019` FR-011).
    private(set) var isSuspended = false

    /// Stops every request and empties the caches until `resume()`. The archive password stays.
    func suspend() {
        let password = activeArchivePasswordData
        isSuspended = true
        resetForNewSession()
        activeArchivePasswordData = password
    }

    /// Cards that are on screen ask again.
    func resume() {
        guard isSuspended else { return }
        isSuspended = false
        sessionEpoch &+= 1
    }

    public func resetForNewSession() {
        cancelAll()
        cache.removeAll()
        browserCache.removeAll()
        images.removeAll()
        states.removeAll()
        activeArchivePasswordData = nil
        owners.removeAll()
        sessionEpoch &+= 1
    }

    public func cancelAll() {
        prefetchTask?.cancel()
        prefetchTask = nil
        for request in pendingQueue {
            markCancelled(request.entry.id)
        }
        pendingQueue.removeAll()
        for (entryID, decode) in inFlightTasks {
            decode.task.cancel()
            markCancelled(entryID)
        }
        inFlightTasks.removeAll()
    }

    /// Closes this coordinator's thumbnail client except any connection that still has an unanswered request (`027` R7, T025).
    public func endSession() async {
        cancelAll()
        await client.endSession()
    }

    public func requestThumbnail(for entry: ImageEntry) {
        requestThumbnail(for: entry, pixelSize: ThumbnailCacheKey.defaultPixelSize, profile: .strip)
    }

    /// Browser cards request a bucketed size (`ThumbnailSizeBucket`) into the browser cache.
    /// `owner` identifies the on-screen card; pass the same value to `cancelThumbnail(for:owner:)`.
    public func requestThumbnail(for entry: ImageEntry, pixelSize: Int, profile: ThumbnailCacheProfile, owner: UUID? = nil) {
        guard !isSuspended else { return }
        if let owner { owners[entry.id, default: []].insert(owner) }
        let key = ThumbnailCacheKey(entryID: entry.id, maxPixelSize: pixelSize)
        if let cached = cachedValue(for: key, profile: profile) {
            images[entry.id] = cached
            states[entry.id] = .ready
            return
        }
        guard inFlightTasks[entry.id] == nil else { return }
        guard !pendingQueue.contains(where: { $0.entry.id == entry.id }) else { return }

        if inFlightTasks.count >= ThumbnailPrefetchPolicy.maxConcurrentVisible {
            pendingQueue.append(PendingRequest(entry: entry, key: key, profile: profile))
            if states[entry.id] == nil || states[entry.id] == .idle {
                states[entry.id] = .loading
            }
            return
        }

        startVisibleDecode(for: entry, key: key, profile: profile)
    }

    private func cachedValue(for key: ThumbnailCacheKey, profile: ThumbnailCacheProfile) -> NSImage? {
        profile == .strip ? cache.value(for: key) : browserCache.value(for: key)
    }

    private func store(_ image: NSImage, for key: ThumbnailCacheKey, byteCount: Int64, profile: ThumbnailCacheProfile) {
        if profile == .strip {
            cache.insert(image, for: key, byteCount: byteCount)
        } else {
            browserCache.insert(image, for: key, byteCount: byteCount)
        }
    }

    private func startVisibleDecode(for entry: ImageEntry, key: ThumbnailCacheKey, profile: ThumbnailCacheProfile = .strip) {
        states[entry.id] = .loading
        let genID = nextGenerationID
        nextGenerationID &+= 1
        let url = entry.url
        let entryID = entry.id
        let archiveDesc = entry.archiveDescriptor
        let passwordData = activeArchivePasswordData
        let decoderClient = self.client

        let task = Task { [weak self] in
            defer { self?.finishDecode(entryID: entryID, generationID: genID) }
            if entry.mediaKind == .video {
                await self?.generateVideoThumbnail(url: url, entryID: entryID, generationID: genID, key: key, profile: profile)
                return
            }
            do {
                let frame: IsolatedDecodedFrame
                if let archiveDesc {
                    frame = try await decoderClient.decodeArchiveThumbnail(
                        url: url,
                        generationID: genID,
                        descriptor: archiveDesc,
                        passwordData: passwordData,
                        maxPixelSize: key.maxPixelSize,
                        limits: .default
                    )
                } else {
                    frame = try await decoderClient.decodeThumbnail(
                        url: url,
                        generationID: genID,
                        maxPixelSize: key.maxPixelSize,
                        limits: .default
                    )
                }
                guard self?.isCurrent(entryID: entryID, generationID: genID) == true else { return }
                guard let nsImage = Self.copyNSImage(from: frame) else {
                    self?.states[entryID] = .failedPlaceholder
                    return
                }
                let byteEstimate = Int64(IOSurfaceGetAllocSize(frame.surface))
                self?.store(nsImage, for: key, byteCount: byteEstimate, profile: profile)
                self?.images[entryID] = nsImage
                self?.states[entryID] = .ready
            } catch {
                guard self?.isCurrent(entryID: entryID, generationID: genID) == true else { return }
                self?.states[entryID] = .failedPlaceholder
            }
        }
        inFlightTasks[entryID] = InFlightDecode(generationID: genID, task: task)
    }

    /// `false` once the decode was cancelled or replaced: its result must not be published.
    private func isCurrent(entryID: String, generationID: UInt64) -> Bool {
        inFlightTasks[entryID]?.generationID == generationID
    }

    private func finishDecode(entryID: String, generationID: UInt64) {
        guard isCurrent(entryID: entryID, generationID: generationID) else { return }
        inFlightTasks.removeValue(forKey: entryID)
        drainPendingQueue()
    }

    private func markCancelled(_ entryID: String) {
        if states[entryID] == .loading { states[entryID] = .idle }
    }

    private func drainPendingQueue() {
        while inFlightTasks.count < ThumbnailPrefetchPolicy.maxConcurrentVisible,
              !pendingQueue.isEmpty {
            let next = pendingQueue.removeFirst()
            if let cached = cachedValue(for: next.key, profile: next.profile) {
                images[next.entry.id] = cached
                states[next.entry.id] = .ready
                continue
            }
            if inFlightTasks[next.entry.id] != nil {
                continue
            }
            startVisibleDecode(for: next.entry, key: next.key, profile: next.profile)
        }
    }

    /// With an `owner`, cancels only when no other on-screen card still wants the entry.
    public func cancelThumbnail(for entryID: String, owner: UUID? = nil) {
        if let owner {
            // Unknown owner: a card of an earlier session disappearing late.
            guard owners[entryID]?.remove(owner) != nil else { return }
            guard owners[entryID]?.isEmpty == true else { return }
        }
        owners.removeValue(forKey: entryID)
        pendingQueue.removeAll { $0.entry.id == entryID }
        inFlightTasks.removeValue(forKey: entryID)?.task.cancel()
        markCancelled(entryID)
        drainPendingQueue()
    }

    /// Purges many entries and publishes `images` and `states` once (`018` T081).
    func purgeThumbnails(for entryIDs: Set<String>) {
        guard !entryIDs.isEmpty else { return }
        prefetchTask?.cancel()
        prefetchTask = nil
        pendingQueue.removeAll { entryIDs.contains($0.entry.id) }
        for id in inFlightTasks.keys where entryIDs.contains(id) { inFlightTasks.removeValue(forKey: id)?.task.cancel() }
        for id in entryIDs { owners.removeValue(forKey: id) }
        cache.removeValues(forEntryIDs: entryIDs)
        browserCache.removeValues(forEntryIDs: entryIDs)
        if images.keys.contains(where: entryIDs.contains) { images = images.filter { !entryIDs.contains($0.key) } }
        if states.keys.contains(where: entryIDs.contains) { states = states.filter { !entryIDs.contains($0.key) } }
        drainPendingQueue()
    }

    public func purgeThumbnail(for entryID: String) {
        // Cancel any in-flight idle prefetch so a trashed item cannot re-populate cache (`F2`).
        prefetchTask?.cancel()
        prefetchTask = nil
        cancelThumbnail(for: entryID)
        let key = ThumbnailCacheKey(entryID: entryID, maxPixelSize: ThumbnailCacheKey.defaultPixelSize)
        cache.removeValue(forKey: key)
        for bucket in ThumbnailSizeBucket.all {
            browserCache.removeValue(forKey: ThumbnailCacheKey(entryID: entryID, maxPixelSize: bucket))
        }
        images.removeValue(forKey: entryID)
        states.removeValue(forKey: entryID)
    }

    /// Removes `.failedPlaceholder` entries so callers can re-request them (e.g. after archive unlock, `O8`).
    @discardableResult
    public func clearFailedStates() -> [String] {
        let failedIDs = states.compactMap { id, state in
            state == .failedPlaceholder ? id : nil
        }
        guard !failedIDs.isEmpty else { return [] }
        let failedSet = Set(failedIDs)
        cache.removeValues(forEntryIDs: failedSet)
        browserCache.removeValues(forEntryIDs: failedSet)
        states = states.filter { !failedSet.contains($0.key) }
        return failedIDs
    }

    /// Triggers bounded idle lookahead (`±6`, local volumes only, max `1` concurrent at `.utility`).
    public func scheduleIdlePrefetch(entries: [ImageEntry], currentIndex: Int?) {
        prefetchTask?.cancel()
        prefetchTask = nil
        guard !isSuspended, let currentIndex,
              entries.indices.contains(currentIndex) else {
            return
        }
        // Disable idle lookahead prefetch on archive sessions (`T012`).
        guard entries[currentIndex].archiveDescriptor == nil else {
            return
        }
        let activeURL = entries[currentIndex].url
        volumes.refresh()
        let isLocal = volumes.volume(for: activeURL)?.isLocal
        guard ThumbnailPrefetchPolicy.shouldPrefetch(isLocalVolume: isLocal) else {
            return
        }

        let indices = ThumbnailPrefetchPolicy.lookaheadIndices(around: currentIndex, totalCount: entries.count)
        let targets = indices.map { entries[$0] }
        let decoderClient = self.client

        prefetchTask = Task(priority: .utility) { [weak self] in
            for entry in targets {
                guard !Task.isCancelled else { return }
                if entry.mediaKind == .video { continue }
                let key = ThumbnailCacheKey(entryID: entry.id, maxPixelSize: ThumbnailCacheKey.defaultPixelSize)
                let alreadyReady = await MainActor.run { self?.states[entry.id] == .ready || self?.states[entry.id] == .failedPlaceholder }
                if alreadyReady { continue }

                let genID = await MainActor.run { () -> UInt64 in
                    guard let self else { return 0 }
                    let id = self.nextGenerationID
                    self.nextGenerationID &+= 1
                    return id
                }
                guard genID > 0 else { return }

                do {
                    let frame = try await decoderClient.decodeThumbnail(
                        url: entry.url,
                        generationID: genID,
                        maxPixelSize: ThumbnailCacheKey.defaultPixelSize,
                        limits: .default
                    )
                    guard !Task.isCancelled else { return }
                    guard let nsImage = Self.copyNSImage(from: frame) else { continue }
                    let byteEstimate = Int64(IOSurfaceGetAllocSize(frame.surface))
                    await MainActor.run {
                        self?.cache.insert(nsImage, for: key, byteCount: byteEstimate)
                        self?.images[entry.id] = nsImage
                        self?.states[entry.id] = .ready
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        self?.states[entry.id] = .failedPlaceholder
                    }
                }
            }
        }
    }

    static func copyNSImage(from frame: IsolatedDecodedFrame) -> NSImage? {
        let surface = frame.surface
        let width = IOSurfaceGetWidth(surface)
        let height = IOSurfaceGetHeight(surface)
        guard width > 0, height > 0 else { return nil }
        let colorSpace: CGColorSpace = {
            if let canonical = frame.metadata.colorSpace.canonicalName as CFString?,
               let resolved = CGColorSpace(name: canonical),
               resolved.model == .rgb {
                return resolved
            }
            return CGColorSpace(name: CGColorSpace.sRGB)!
        }()

        IOSurfaceLock(surface, .readOnly, nil)
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }

        let bytesPerRow = IOSurfaceGetBytesPerRow(surface)
        let byteCount = bytesPerRow * height
        guard byteCount > 0, Int64(byteCount) <= ThumbnailLRUCache<NSImage>.absoluteMaxTotalBytes else {
            return nil
        }
        let copied = Data(bytes: IOSurfaceGetBaseAddress(surface), count: byteCount)
        guard let provider = CGDataProvider(data: copied as CFData),
              let cg = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              ) else {
            return nil
        }
        return NSImage(cgImage: cg, size: NSSize(width: width, height: height))
    }

    /// Generates a bounded video preview thumbnail using the modern async `image(at:)` API
    /// (avoiding `macOS 15`-deprecated synchronous `copyCGImage`, `016`, `V1`), checking the file
    /// off the main actor via `PlaceReader` and bounding `AVFoundation` concurrency to `<= 8` (`027` R7, T027).
    private func generateVideoThumbnail(url: URL, entryID: String, generationID: UInt64, key: ThumbnailCacheKey, profile: ThumbnailCacheProfile) async {
        if url.pathExtension.lowercased() == "webm" {
            await generateWebMThumbnail(url: url, entryID: entryID, generationID: generationID, key: key, profile: profile)
            return
        }
        let checkResult = await VideoReadingGate.checkVideoLeadingBytes(
            url: url,
            placeReader: placeReader,
            bookmark: rootBookmark
        )
        guard isCurrent(entryID: entryID, generationID: generationID) else { return }
        guard case .success = checkResult else {
            states[entryID] = .failedPlaceholder
            return
        }
        let maxSize = CGSize(width: key.maxPixelSize, height: key.maxPixelSize)
        let cgImage: CGImage? = await VideoReadingGate.shared.run { () async -> CGImage? in
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = maxSize
            return try? await generator.image(at: .zero).image
        } ?? nil
        guard isCurrent(entryID: entryID, generationID: generationID) else { return }
        guard let cgImage else {
            states[entryID] = .failedPlaceholder
            return
        }
        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        let byteEstimate = Int64(max(1, cgImage.bytesPerRow * cgImage.height))
        store(nsImage, for: key, byteCount: byteEstimate, profile: profile)
        images[entryID] = nsImage
        states[entryID] = .ready
    }

    /// Generates a bounded first-keyframe SDR thumbnail for a `.webm` file via `DecoderService.xpc`
    /// and hardware-only `VideoToolbox` (`022`, `FR-012`, `C3`). Fails closed with `0` retries.
    private func generateWebMThumbnail(url: URL, entryID: String, generationID: UInt64, key: ThumbnailCacheKey, profile: ThumbnailCacheProfile) async {
        let decoderClient = self.client
        let maxPixelSize = key.maxPixelSize
        let cgImage: CGImage? = await VideoReadingGate.shared.run { () async -> CGImage? in
            do {
                let handle = try await Task.detached(priority: .utility) {
                    try OrdinaryFile.open(url)
                }.value
                defer { try? handle.close() }
                let metadata = try await decoderClient.inspectWebM(fileHandle: handle, generationID: generationID)
                guard !Task.isCancelled else { return nil }
                let capability = WebMHardwareCapability.current()
                guard capability.supportsHardwareDecode(for: metadata.codec) else {
                    return nil
                }
                var offset: UInt64? = metadata.firstClusterOffset
                var keyframe: WebMVideoFramePacket?
                var clustersChecked = 0
                while let clusterOffset = offset, clustersChecked < 4, keyframe == nil {
                    guard !Task.isCancelled else { return nil }
                    let cluster = try await decoderClient.readWebMClusterPackets(
                        fileHandle: handle,
                        clusterOffset: clusterOffset,
                        videoTrackNumber: metadata.videoTrackNumber,
                        alphaMode: metadata.alphaMode,
                        timecodeScaleNanoseconds: metadata.timecodeScaleNanoseconds,
                        generationID: generationID
                    )
                    keyframe = cluster.packets.first(where: \.isKeyframe)
                    offset = cluster.isEndOfStream ? nil : cluster.nextClusterOffset
                    clustersChecked += 1
                }
                guard let keyframe else { return nil }
                return try WebMHardwareDecoder.decodeThumbnail(
                    metadata: metadata,
                    keyframePacket: keyframe,
                    maxPixelSize: maxPixelSize,
                    capability: capability
                )
            } catch {
                return nil
            }
        } ?? nil
        guard isCurrent(entryID: entryID, generationID: generationID) else { return }
        guard let cgImage else {
            states[entryID] = .failedPlaceholder
            return
        }
        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        let byteEstimate = Int64(max(1, cgImage.bytesPerRow * cgImage.height))
        store(nsImage, for: key, byteCount: byteEstimate, profile: profile)
        images[entryID] = nsImage
        states[entryID] = .ready
    }
}
