import AVFoundation
import Foundation
import ImageViewerCore
import Synchronization

/// Shared bounded concurrency gate (`<= 8`) for `AVFoundation` reads (`027` R7, T026/T027) and
/// off-main-actor video header validation via `PlaceReader`.
///
/// A slot is held until the `AVFoundation` call actually returns, even if its caller cancels or
/// gives up, so silent videos can never spawn more than `8` concurrent `AVFoundation` operations.
final class VideoReadingGate: Sendable {
    static let maxConcurrent = 8
    static let shared = VideoReadingGate()

    private struct Waiter {
        let id: UUID
        var cancelled: Bool = false
        let resume: @Sendable (Bool) -> Void
    }

    private struct State {
        var active: Int = 0
        var queue: [Waiter] = []
    }

    private let maxConcurrent: Int
    private let state = Mutex<State>(State())

    init(maxConcurrent: Int = VideoReadingGate.maxConcurrent) {
        self.maxConcurrent = max(1, maxConcurrent)
    }

    var activeCount: Int { state.withLock { $0.active } }
    var queuedCount: Int { state.withLock { $0.queue.count } }

    /// Acquires one of the bounded slots, runs `operation` until completion (even if the caller
    /// cancels), and releases the slot only after `operation` returns.
    func run<T: Sendable>(_ operation: @escaping @Sendable () async -> T) async -> T? {
        let acquired = await acquire()
        guard acquired else { return nil }
        return await withCheckedContinuation { continuation in
            let resumed = Mutex<Bool>(false)
            let task = Task.detached(priority: .utility) {
                let value = await operation()
                self.release()
                let shouldResume = resumed.withLock { done -> Bool in
                    guard !done else { return false }
                    done = true
                    return true
                }
                if shouldResume {
                    continuation.resume(returning: value)
                }
            }
            _ = task
        }
    }

    private func acquire() async -> Bool {
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let shouldStartNow = state.withLock { s -> Bool in
                    if s.active < maxConcurrent {
                        s.active += 1
                        return true
                    }
                    s.queue.append(Waiter(id: waiterID) { granted in
                        continuation.resume(returning: granted)
                    })
                    return false
                }
                if shouldStartNow {
                    continuation.resume(returning: true)
                }
            }
        } onCancel: {
            let resumeCancelled: (@Sendable (Bool) -> Void)? = state.withLock { s in
                guard let idx = s.queue.firstIndex(where: { $0.id == waiterID }) else { return nil }
                let waiter = s.queue.remove(at: idx)
                return waiter.resume
            }
            resumeCancelled?(false)
        }
    }

    private func release() {
        let nextToResume: (@Sendable (Bool) -> Void)? = state.withLock { s in
            while !s.queue.isEmpty {
                let waiter = s.queue.removeFirst()
                if !waiter.cancelled {
                    return waiter.resume
                }
            }
            s.active = max(0, s.active - 1)
            return nil
        }
        nextToResume?(true)
    }

    /// Maps a `DiskReadingError` from `PlaceReader` to a `ViewerError`.
    /// Never guesses `unsupportedFormat` for read failures or permission errors.
    static func mapDiskError(_ error: DiskReadingError) -> ViewerError {
        switch error {
        case .accessDenied:
            return .sandboxAccessDenied
        case .symlinkRejected:
            return .symlinkRejected
        case .unsupportedFormat:
            return .unsupportedFormat
        case .notFound,
             .readFailed,
             .serviceUnavailable,
             .bookmarkUnresolvable,
             .pathEscapeRejected,
             .invalidReply:
            return .fileReadFailed
        }
    }

    /// Checks that `url` is a local ordinary file (no symlink) with valid video `ftyp` magic bytes,
    /// running entirely off the main actor and off the Swift concurrency cooperative pool.
    static func checkVideoLeadingBytes(
        url: URL,
        placeReader: PlaceReader?,
        bookmark: Data?
    ) async -> Result<VideoFormat, ViewerError> {
        guard url.isFileURL else {
            return .failure(.unsupportedFormat)
        }
        let readerAccess = placeReader?.access ?? LocationAccess()
        return await withCheckedContinuation { continuation in
            let resumed = Mutex<Bool>(false)
            let finish: @Sendable (Result<VideoFormat, ViewerError>) -> Void = { result in
                let shouldResume = resumed.withLock { done -> Bool in
                    guard !done else { return false }
                    done = true
                    return true
                }
                if shouldResume {
                    continuation.resume(returning: result)
                }
            }

            let thread = Thread {
                let resolvedBookmark: Data
                if let bookmark, !bookmark.isEmpty {
                    resolvedBookmark = bookmark
                } else {
                    do {
                        resolvedBookmark = try readerAccess.plainBookmark(url)
                    } catch let err as CocoaError where err.code == .fileReadNoPermission {
                        finish(.failure(.sandboxAccessDenied))
                        return
                    } catch let err as NSError where err.domain == NSCocoaErrorDomain && err.code == NSFileReadNoPermissionError {
                        finish(.failure(.sandboxAccessDenied))
                        return
                    } catch let err as NSError where err.domain == NSPOSIXErrorDomain && (err.code == Int(EACCES) || err.code == Int(EPERM)) {
                        finish(.failure(.sandboxAccessDenied))
                        return
                    } catch {
                        finish(.failure(.fileReadFailed))
                        return
                    }
                }

                readerAccess.readLeadingBytes(resolvedBookmark, url.path, VideoMagicByteSniffer.sniffLength) { outcome in
                    switch outcome {
                    case .success(let data):
                        do {
                            let format = try VideoMagicByteSniffer.detect(leadingBytes: data)
                            finish(.success(format))
                        } catch let viewerError as ViewerError {
                            finish(.failure(viewerError))
                        } catch {
                            finish(.failure(.unsupportedFormat))
                        }
                    case .failure(let diskError):
                        if diskError == .serviceUnavailable {
                            placeReader?.resetAfterServiceEnd()
                        }
                        finish(.failure(mapDiskError(diskError)))
                    }
                }
            }
            thread.name = "Video file check"
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }
}

/// Manages native Apple `AVQueuePlayer` + `AVPlayerLooper` video playback with off-main-actor
/// validation via `PlaceReader` (`VideoMagicByteSniffer`, `V3`, `027` R7, T027) and explicit
/// leak-free teardown (`V2`).
///
/// While a video file is being checked before `AVQueuePlayer` is created, playback intent ("wish":
/// target position and whether it should play) is preserved across `hideTab`/`showTab`, Space,
/// and prompts.
@MainActor
public final class VideoPlayerController: ObservableObject {
    @Published public private(set) var player: AVQueuePlayer?
    @Published public private(set) var isPlaying: Bool = false
    @Published public private(set) var activeURL: URL?
    @Published public private(set) var isChecking: Bool = false
    @Published public private(set) var lastError: ViewerError?
    @Published public private(set) var isHDRDisplayAllowed: Bool = true
    private var sdrCompositionTask: Task<Void, Never>?
    private var activeTemplateItem: AVPlayerItem?

    private struct VideoWish {
        let url: URL
        let autoplay: Bool
        let muted: Bool
        let loop: Bool
        var desiredPlaying: Bool
        var resumePosition: CMTime?
        var isDeferredWhileHidden: Bool
        var hasCheckedOK: Bool = false
    }

    private var playerLooper: AVPlayerLooper?
    private var resumeTask: Task<Void, Never>?
    private var checkingTask: Task<Void, Never>?
    private var checkingGeneration: UInt64 = 0
    private var pendingWish: VideoWish?

    /// Dynamically toggles SDR clamping via `AVVideoComposition` (`ITU_R_709_2`) on active
    /// `AVPlayerItem`s without recreating them (`022` PR 3, `Failure 4`, `FR-011`).
    public func setHDRDisplayAllowed(_ allowHDR: Bool) {
        guard isHDRDisplayAllowed != allowHDR else { return }
        isHDRDisplayAllowed = allowHDR
        applyHDRPolicyToCurrentItems()
    }

    private func applyHDRPolicyToCurrentItems() {
        sdrCompositionTask?.cancel()
        sdrCompositionTask = nil
        guard let queuePlayer = player else { return }
        let items = queuePlayer.items()
        if isHDRDisplayAllowed {
            activeTemplateItem?.videoComposition = nil
            for item in items {
                item.videoComposition = nil
            }
            return
        }
        guard let asset = activeTemplateItem?.asset ?? items.first?.asset else { return }
        sdrCompositionTask = Task { [weak self] in
            guard let config = try? await AVVideoComposition.Configuration(for: asset) else { return }
            guard !Task.isCancelled, let self, !self.isHDRDisplayAllowed, self.player === queuePlayer else { return }
            var sdrConfig = config
            sdrConfig.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
            sdrConfig.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
            sdrConfig.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
            let composition = AVVideoComposition(configuration: sdrConfig)
            self.activeTemplateItem?.videoComposition = composition
            for item in queuePlayer.items() {
                item.videoComposition = composition
            }
        }
    }

    public init() {}

    /// Maps a video-check `ViewerError` to the localized message shown in the UI (`027` T026/T027).
    static func errorMessage(for error: ViewerError) -> LocalizedMessage {
        switch error {
        case .fileReadFailed:
            return .error(.fileReadFailed)
        case .sandboxAccessDenied:
            return .error(.sandboxAccessDenied)
        default:
            return .key("error.videoUnsupported")
        }
    }

    var hasPendingVideo: Bool { pendingWish != nil }

    func hasPendingVideo(for url: URL) -> Bool {
        pendingWish?.url == url
    }

    var desiredPlaying: Bool {
        player != nil ? isPlaying : (pendingWish?.desiredPlaying ?? false)
    }

    /// Starts validating `url` off the main actor through `PlaceReader` before creating `AVQueuePlayer`.
    /// Calls `onResult` once on `@MainActor` when the check completes (unless torn down or superseded).
    func load(
        url: URL,
        autoplay: Bool,
        muted: Bool,
        loop: Bool,
        placeReader: PlaceReader? = nil,
        bookmark: Data? = nil,
        isHidden: Bool = false,
        onResult: (@MainActor (Result<Void, ViewerError>) -> Void)? = nil
    ) {
        teardown()
        lastError = nil
        guard url.isFileURL else {
            lastError = .unsupportedFormat
            onResult?(.failure(.unsupportedFormat))
            return
        }

        let gen = checkingGeneration
        let wish = VideoWish(
            url: url,
            autoplay: autoplay,
            muted: muted,
            loop: loop,
            desiredPlaying: autoplay,
            resumePosition: nil,
            isDeferredWhileHidden: isHidden,
            hasCheckedOK: false
        )
        pendingWish = wish
        isChecking = true
        isPlaying = autoplay && !isHidden

        checkingTask = Task { [weak self] in
            let result = await VideoReadingGate.checkVideoLeadingBytes(
                url: url,
                placeReader: placeReader,
                bookmark: bookmark
            )
            guard !Task.isCancelled, let self, self.checkingGeneration == gen else { return }
            self.isChecking = false
            self.checkingTask = nil

            switch result {
            case .failure(let error):
                self.pendingWish = nil
                self.isPlaying = false
                self.lastError = error
                onResult?(.failure(error))
            case .success:
                guard var currentWish = self.pendingWish else { return }
                currentWish.hasCheckedOK = true
                if currentWish.isDeferredWhileHidden {
                    self.pendingWish = currentWish
                    onResult?(.success(()))
                    return
                }
                self.pendingWish = nil
                self.createPlayer(from: currentWish)
                onResult?(.success(()))
            }
        }
    }

    private func createPlayer(from wish: VideoWish) {
        let asset = AVURLAsset(url: wish.url)
        let templateItem = AVPlayerItem(asset: asset)
        let queuePlayer = AVQueuePlayer()
        queuePlayer.isMuted = wish.muted
        queuePlayer.actionAtItemEnd = wish.loop ? .none : .pause
        activeTemplateItem = templateItem

        if wish.loop {
            playerLooper = AVPlayerLooper(player: queuePlayer, templateItem: templateItem)
        } else {
            queuePlayer.insert(templateItem, after: nil)
        }

        player = queuePlayer
        activeURL = wish.url
        applyHDRPolicyToCurrentItems()
        if let position = wish.resumePosition {
            resume(at: position, playing: wish.desiredPlaying)
        } else if wish.desiredPlaying {
            queuePlayer.play()
            isPlaying = true
        } else {
            queuePlayer.pause()
            isPlaying = false
        }
    }

    /// Where the video stands now, to go on there later.
    var position: CMTime? {
        player?.currentItem.map { $0.currentTime() } ?? pendingWish?.resumePosition ?? (isChecking ? .zero : nil)
    }

    /// Called by `hideTab()`: if a player exists, captures its position/playing state and tears it down.
    /// If still checking or pending, marks it deferred so no player is created while hidden.
    func deferForHide() -> (position: CMTime, isPlaying: Bool)? {
        if player != nil {
            let captured = position.map { ($0, isPlaying) }
            teardown()
            return captured
        }
        guard var wish = pendingWish else { return nil }
        wish.isDeferredWhileHidden = true
        pendingWish = wish
        return (wish.resumePosition ?? .zero, wish.desiredPlaying)
    }

    /// Called by `showTab()` when a pending video check was already running or deferred while hidden.
    func revealFromHide(at position: CMTime, playing: Bool) {
        guard var wish = pendingWish else { return }
        wish.isDeferredWhileHidden = false
        wish.resumePosition = position
        wish.desiredPlaying = playing
        if wish.hasCheckedOK {
            pendingWish = nil
            createPlayer(from: wish)
        } else {
            pendingWish = wish
            isPlaying = playing
        }
    }

    /// Pauses an active player or clears the desired playing state of an in-flight check.
    func pauseForPrompt() {
        if let player {
            player.pause()
            isPlaying = false
        } else if var wish = pendingWish {
            wish.desiredPlaying = false
            pendingWish = wish
            isPlaying = false
        }
    }

    /// Goes to `position` as soon as the video can be played, and then plays if it did before.
    func resume(at position: CMTime, playing: Bool) {
        if let player {
            player.pause()
            isPlaying = playing
            resumeTask = Task { [weak self] in
                for _ in 0..<200 where player.currentItem?.status != .readyToPlay { try? await Task.sleep(for: .milliseconds(10)) }
                guard !Task.isCancelled, let self, self.player === player else { return }
                await player.seek(to: position, toleranceBefore: .zero, toleranceAfter: .zero)
                if !Task.isCancelled, self.player === player, isPlaying { player.play() }
            }
            return
        }
        guard var wish = pendingWish else { return }
        wish.resumePosition = position
        wish.desiredPlaying = playing
        pendingWish = wish
        isPlaying = playing
    }

    public func togglePlayPause() {
        if let player {
            if player.rate > 0 {
                player.pause()
                isPlaying = false
            } else {
                player.play()
                isPlaying = true
            }
        } else if var wish = pendingWish {
            wish.desiredPlaying.toggle()
            pendingWish = wish
            isPlaying = wish.desiredPlaying
        }
    }

    /// Strict teardown sequence preventing `AVPlayerLooper` / `AVQueuePlayer` retain cycles
    /// and lingering audio (`V2`, `FR-005`), and cancelling any in-flight video check.
    public func teardown() {
        checkingGeneration &+= 1
        checkingTask?.cancel()
        checkingTask = nil
        isChecking = false
        pendingWish = nil
        resumeTask?.cancel()
        resumeTask = nil
        sdrCompositionTask?.cancel()
        sdrCompositionTask = nil
        activeTemplateItem = nil
        player?.pause()
        playerLooper?.disableLooping()
        playerLooper = nil
        player?.removeAllItems()
        player = nil
        activeURL = nil
        isPlaying = false
    }
}
