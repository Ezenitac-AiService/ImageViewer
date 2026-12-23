import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import ImageViewerCore
import IOSurface

/// Manages lazy, bounded, fault-isolated thumbnail decoding for the bottom strip (`010-thumbnail-strip`).
///
/// Key guarantees:
/// - Owns a **separate** `IsolatedDecoderClient` connection (`T1`, `S1`).
/// - Caps visible thumbnail requests at **max `2` concurrent** (`FR-005`).
/// - Bounded idle lookahead prefetch (`±6` entries, **max `1` concurrent at `.utility`**)
///   strictly when `volumeIsLocalKey == true` (`nil`/`false` = OFF, fail-closed `P1`).
/// - Separate `ThumbnailLRUCache` (`<= 64` entries / `<= 16 MB`) for the strip, and a separate
///   browser cache (`<= 512` / `<= 96 MB`) with bucketed sizes (`017`, research R4).
/// - Safe `IOSurfaceLock(.readOnly)` pixel copy into owned `NSImage` (zero dangling pointers).
@MainActor
public final class ThumbnailCoordinator: ObservableObject {
    @Published public private(set) var images: [String: NSImage] = [:]
    @Published public private(set) var states: [String: ThumbnailItemState] = [:]

    private let client: IsolatedDecoderClient
    private var cache = ThumbnailLRUCache<NSImage>(profile: .strip)
    private var browserCache = ThumbnailLRUCache<NSImage>(profile: .browser)
    private var inFlightTasks: [String: Task<Void, Never>] = [:]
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

    public init(client: IsolatedDecoderClient = IsolatedDecoderClient(timeoutDuration: .seconds(10))) {
        self.client = client
    }

    public func resetForNewSession() {
        cancelAll()
        cache.removeAll()
        browserCache.removeAll()
        images.removeAll()
        states.removeAll()
        activeArchivePasswordData = nil
    }

    public func cancelAll() {
        prefetchTask?.cancel()
        prefetchTask = nil
        pendingQueue.removeAll()
        for (_, task) in inFlightTasks {
            task.cancel()
        }
        inFlightTasks.removeAll()
    }

    public func requestThumbnail(for entry: ImageEntry) {
        requestThumbnail(for: entry, pixelSize: ThumbnailCacheKey.defaultPixelSize, profile: .strip)
    }

    /// Browser cards request a bucketed size (`ThumbnailSizeBucket`) into the browser cache.
    public func requestThumbnail(for entry: ImageEntry, pixelSize: Int, profile: ThumbnailCacheProfile) {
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

        inFlightTasks[entryID] = Task { [weak self] in
            defer {
                self?.inFlightTasks.removeValue(forKey: entryID)
                self?.drainPendingQueue()
            }
            if entry.mediaKind == .video {
                await self?.generateVideoThumbnail(url: url, entryID: entryID, key: key, profile: profile)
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
                guard !Task.isCancelled else { return }
                guard let nsImage = Self.copyNSImage(from: frame) else {
                    self?.states[entryID] = .failedPlaceholder
                    return
                }
                let byteEstimate = Int64(IOSurfaceGetAllocSize(frame.surface))
                self?.store(nsImage, for: key, byteCount: byteEstimate, profile: profile)
                self?.images[entryID] = nsImage
                self?.states[entryID] = .ready
            } catch is CancellationError {
                if self?.states[entryID] == .loading {
                    self?.states[entryID] = .idle
                }
            } catch {
                self?.states[entryID] = .failedPlaceholder
            }
        }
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

    public func cancelThumbnail(for entryID: String) {
        if let idx = pendingQueue.firstIndex(where: { $0.entry.id == entryID }) {
            pendingQueue.remove(at: idx)
            if states[entryID] == .loading {
                states[entryID] = .idle
            }
        }
        inFlightTasks[entryID]?.cancel()
        inFlightTasks.removeValue(forKey: entryID)
        drainPendingQueue()
    }

    /// Purges many entries and publishes `images` and `states` once (`018` T081).
    func purgeThumbnails(for entryIDs: Set<String>) {
        guard !entryIDs.isEmpty else { return }
        prefetchTask?.cancel()
        prefetchTask = nil
        pendingQueue.removeAll { entryIDs.contains($0.entry.id) }
        for id in inFlightTasks.keys where entryIDs.contains(id) { inFlightTasks.removeValue(forKey: id)?.cancel() }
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

    /// Triggers bounded idle lookahead (`±6`, local volumes only, max `1` concurrent at `.utility`).
    public func scheduleIdlePrefetch(entries: [ImageEntry], currentIndex: Int?) {
        prefetchTask?.cancel()
        prefetchTask = nil
        guard let currentIndex,
              entries.indices.contains(currentIndex) else {
            return
        }
        // Disable idle lookahead prefetch on archive sessions (`T012`).
        guard entries[currentIndex].archiveDescriptor == nil else {
            return
        }
        let activeURL = entries[currentIndex].url
        let isLocal = (try? activeURL.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal)
        guard ThumbnailPrefetchPolicy.shouldPrefetch(isLocalVolume: isLocal) else {
            return
        }

        let indices = ThumbnailPrefetchPolicy.lookaheadIndices(around: currentIndex, totalCount: entries.count)
        let targets = indices.map { entries[$0] }
        let decoderClient = self.client

        prefetchTask = Task(priority: .utility) { [weak self] in
            for entry in targets {
                guard !Task.isCancelled else { return }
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
                } catch is CancellationError {
                    return
                } catch {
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
    /// (avoiding `macOS 15`-deprecated synchronous `copyCGImage`, `016`, `V1`).
    private func generateVideoThumbnail(url: URL, entryID: String, key: ThumbnailCacheKey, profile: ThumbnailCacheProfile) async {
        guard url.isFileURL,
              (try? PathGuard.rejectSymlink(at: url)) != nil,
              (try? VideoMagicByteSniffer.detect(url: url)) != nil else {
            states[entryID] = .failedPlaceholder
            return
        }
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: key.maxPixelSize, height: key.maxPixelSize)
        do {
            let (cgImage, _) = try await generator.image(at: .zero)
            guard !Task.isCancelled else { return }
            let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            let byteEstimate = Int64(max(1, cgImage.bytesPerRow * cgImage.height))
            store(nsImage, for: key, byteCount: byteEstimate, profile: profile)
            images[entryID] = nsImage
            states[entryID] = .ready
        } catch is CancellationError {
            if states[entryID] == .loading {
                states[entryID] = .idle
            }
        } catch {
            states[entryID] = .failedPlaceholder
        }
    }
}
