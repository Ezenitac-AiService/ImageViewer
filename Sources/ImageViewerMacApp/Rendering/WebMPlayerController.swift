import CoreMedia
import CoreVideo
import Foundation
import ImageViewerCore
import VideoToolbox

/// Result box carrying decoded `CVPixelBuffer` handles from the background decode actor back to `@MainActor`.
private final class DecodedPixelPair: @unchecked Sendable {
    let colorBuffer: CVPixelBuffer
    let alphaBuffer: CVPixelBuffer?

    init(colorBuffer: CVPixelBuffer, alphaBuffer: CVPixelBuffer?) {
        self.colorBuffer = colorBuffer
        self.alphaBuffer = alphaBuffer
    }
}

/// Serial background worker owning hardware `VTDecompressionSession` handles so frame decoding
/// and `VTDecompressionSessionWaitForAsynchronousFrames` never block `@MainActor` (`022`, `FR-015`, `SC-002`).
private actor WebMFrameDecodeWorker {
    private var colorFormatDesc: CMVideoFormatDescription?
    private var colorSession: VTDecompressionSession?
    private var alphaFormatDesc: CMVideoFormatDescription?
    private var alphaSession: VTDecompressionSession?
    private var alphaMode: Bool = false

    func configure(metadata: WebMContainerMetadata, firstKeyframePayload: Data?) throws {
        invalidate()
        let isHDR = WebMHardwareDecoder.shouldUseHDRPixelFormat(
            colorInfo: metadata.colorInfo,
            firstKeyframePayload: firstKeyframePayload
        )
        let colorDesc = try WebMHardwareDecoder.makeFormatDescription(
            codec: metadata.codec,
            width: metadata.pixelWidth,
            height: metadata.pixelHeight,
            codecPrivate: metadata.codecPrivate,
            colorInfo: metadata.colorInfo,
            firstKeyframePayload: firstKeyframePayload
        )
        let colorSess = try WebMHardwareDecoder.makeHardwareSession(formatDescription: colorDesc, isHDR: isHDR)
        var alphaDesc: CMVideoFormatDescription?
        var alphaSess: VTDecompressionSession?
        if metadata.alphaMode {
            do {
                let desc = try WebMHardwareDecoder.makeFormatDescription(
                    codec: metadata.codec,
                    width: metadata.pixelWidth,
                    height: metadata.pixelHeight,
                    codecPrivate: metadata.codecPrivate,
                    colorInfo: metadata.colorInfo,
                    firstKeyframePayload: nil
                )
                let sess = try WebMHardwareDecoder.makeHardwareSession(formatDescription: desc, isHDR: false)
                alphaDesc = desc
                alphaSess = sess
            } catch {
                VTDecompressionSessionInvalidate(colorSess)
                throw error
            }
        }
        colorFormatDesc = colorDesc
        colorSession = colorSess
        alphaFormatDesc = alphaDesc
        alphaSession = alphaSess
        alphaMode = metadata.alphaMode
    }

    func decode(packet: WebMVideoFramePacket) throws -> DecodedPixelPair {
        guard let colorFormatDesc, let colorSession else {
            throw ViewerError.decodeFailed
        }
        let colorBuf = try WebMHardwareDecoder.decodeFrame(
            packet: packet.payload,
            formatDescription: colorFormatDesc,
            session: colorSession,
            presentationTimeNanoseconds: packet.presentationTimeNanoseconds
        )
        var alphaBuf: CVPixelBuffer?
        if alphaMode {
            guard let alphaPayload = packet.alphaPayload,
                  let alphaFormatDesc,
                  let alphaSession else {
                throw ViewerError.decodeFailed
            }
            alphaBuf = try WebMHardwareDecoder.decodeFrame(
                packet: alphaPayload,
                formatDescription: alphaFormatDesc,
                session: alphaSession,
                presentationTimeNanoseconds: packet.presentationTimeNanoseconds
            )
        }
        return DecodedPixelPair(colorBuffer: colorBuf, alphaBuffer: alphaBuf)
    }

    func invalidate() {
        if let colorSession {
            VTDecompressionSessionInvalidate(colorSession)
        }
        if let alphaSession {
            VTDecompressionSessionInvalidate(alphaSession)
        }
        colorSession = nil
        alphaSession = nil
        colorFormatDesc = nil
        alphaFormatDesc = nil
        alphaMode = false
    }
}

/// `@MainActor` controller managing hardware-only `.webm` playback, bounded cluster prefetch,
/// optional `AlphaMode = 1` dual-session decoding off the main actor, seeking, tab hide/show
/// intent preservation, and deterministic teardown (`022`, `FR-002`–`FR-011`, `C2`, `C3`).
@MainActor
public final class WebMPlayerController: ObservableObject {
    @Published public private(set) var state = WebMPlaybackSessionState()
    @Published public private(set) var metadata: WebMContainerMetadata?
    @Published public private(set) var currentColorBuffer: CVPixelBuffer?
    @Published public private(set) var currentAlphaBuffer: CVPixelBuffer?
    @Published public private(set) var frameSequence: UInt64 = 0
    @Published public private(set) var lastFailureMessage: String?

    private let decoderClient: IsolatedDecoderClient
    private let capabilityProvider: @Sendable () -> WebMHardwareCapability
    private let decodeWorker = WebMFrameDecodeWorker()
    public var onFailureAnnouncement: (@MainActor (String) -> Void)?

    private var activeURL: URL?
    private var openedInput: IsolatedDecoderClient.OpenedWebMInput?

    private var currentClusterOffset: UInt64?
    private var nextClusterOffset: UInt64?
    private var packetQueue: [WebMVideoFramePacket] = []
    private var isEndOfStream: Bool = false
    private var lastPresentedPTSNs: UInt64?
    private var activeTask: Task<Void, Never>?
    private var playbackTask: Task<Void, Never>?
    private var loadCompletion: (@MainActor (Result<Void, WebMPlaybackFailure>) -> Void)?

    public init(
        decoderClient: IsolatedDecoderClient = IsolatedDecoderClient(),
        capabilityProvider: @escaping @Sendable () -> WebMHardwareCapability = { WebMHardwareCapability.current() }
    ) {
        self.decoderClient = decoderClient
        self.capabilityProvider = capabilityProvider
    }

    public var isActiveForCurrentSession: Bool {
        activeURL != nil && state.phase != .idle
    }

    public func load(
        url: URL,
        autoplay: Bool,
        loop: Bool,
        isHidden: Bool = false,
        locale: AppLocale = .ko,
        onComplete: (@MainActor (Result<Void, WebMPlaybackFailure>) -> Void)? = nil
    ) {
        teardown()
        let genID = state.generationID &+ 1
        activeURL = url
        loadCompletion = onComplete
        state = WebMPlaybackSessionState(
            phase: .validating,
            wantsPlay: autoplay,
            loopsAtEnd: loop,
            currentTimeSeconds: 0,
            durationSeconds: nil,
            isSeekable: false,
            hasAudioTrack: false,
            isOverlayVisible: false,
            showsNoCuesNotice: false,
            generationID: genID
        )

        activeTask = Task { [weak self] in
            guard let self else { return }
            var inspectedCodecID: String?
            do {
                let opened = try await self.decoderClient.openWebMInput(url: url)
                guard self.state.generationID == genID, !Task.isCancelled else {
                    opened.release()
                    return
                }
                self.openedInput = opened

                let meta = try await self.decoderClient.inspectWebM(fileHandle: opened.fileHandle, generationID: genID)
                guard self.state.generationID == genID, !Task.isCancelled else { return }
                inspectedCodecID = meta.codec.codecID

                let capability = self.capabilityProvider()
                guard capability.supportsHardwareDecode(for: meta.codec) else {
                    self.fail(.unsupportedCodec(meta.codec.codecID), locale: locale, generationID: genID)
                    return
                }

                self.metadata = meta
                self.currentClusterOffset = meta.firstClusterOffset
                self.nextClusterOffset = meta.firstClusterOffset
                self.packetQueue.removeAll()
                self.isEndOfStream = false
                self.lastPresentedPTSNs = nil

                let hasDuration = (meta.durationSeconds ?? 0) > 0
                let hasCues = !meta.cues.isEmpty
                self.state.durationSeconds = hasDuration ? meta.durationSeconds : nil
                self.state.isSeekable = hasDuration && hasCues
                self.state.hasAudioTrack = meta.hasAudioTrack
                self.state.showsNoCuesNotice = hasDuration && !hasCues

                let loaded = try await self.fetchNextCluster(generationID: genID)
                guard self.state.generationID == genID, !Task.isCancelled else { return }
                guard loaded, let firstPacket = self.packetQueue.first else {
                    self.fail(.invalidContainer, locale: locale, generationID: genID)
                    return
                }
                self.packetQueue.removeFirst()

                try await self.decodeWorker.configure(metadata: meta, firstKeyframePayload: firstPacket.payload)
                guard self.state.generationID == genID, !Task.isCancelled else {
                    await self.decodeWorker.invalidate()
                    return
                }

                guard await self.decodeAndPresent(packet: firstPacket, locale: locale, generationID: genID) else {
                    return
                }

                let callback = self.loadCompletion
                self.loadCompletion = nil
                callback?(.success(()))

                if autoplay && !isHidden {
                    self.state.phase = .playing
                    self.startPlaybackLoop(locale: locale, generationID: genID)
                } else {
                    self.state.phase = .readyPaused
                }
            } catch let error as ViewerError {
                guard self.state.generationID == genID, !Task.isCancelled else { return }
                self.fail(Self.mapFailure(error, codecID: inspectedCodecID), locale: locale, generationID: genID)
            } catch {
                guard self.state.generationID == genID, !Task.isCancelled else { return }
                self.fail(.invalidContainer, locale: locale, generationID: genID)
            }
        }
    }

    public func play(locale: AppLocale = .ko) {
        guard let metadata else { return }
        switch state.phase {
        case .readyPaused, .paused:
            state.wantsPlay = true
            state.phase = .playing
            startPlaybackLoop(locale: locale, generationID: state.generationID)
        case .ended:
            state.wantsPlay = true
            restartFromBeginning(metadata: metadata, locale: locale)
        default:
            break
        }
    }

    public func pause() {
        switch state.phase {
        case .playing, .readyPaused:
            state.wantsPlay = false
            playbackTask?.cancel()
            playbackTask = nil
            state.phase = .paused
        default:
            break
        }
    }

    public func togglePlayPause(locale: AppLocale = .ko) {
        if state.phase == .playing {
            pause()
        } else {
            play(locale: locale)
        }
    }

    public func setOverlayVisible(_ visible: Bool) {
        if state.isOverlayVisible != visible {
            state.isOverlayVisible = visible
        }
    }

    public func seek(toSeconds targetSeconds: Double, locale: AppLocale = .ko) {
        guard let metadata, state.isSeekable, targetSeconds.isFinite else { return }
        let clampedSeconds = max(0, min(targetSeconds, metadata.durationSeconds ?? targetSeconds))
        let targetNs = UInt64(max(0, (clampedSeconds * 1_000_000_000.0).rounded()))
        guard let cue = WebMCueIndex.directScrubTarget(for: targetNs, cues: metadata.cues) else { return }
        performSeek(to: cue, resumePlay: state.wantsPlay && state.phase == .playing, locale: locale)
    }

    public func seekDirectional(deltaSeconds: Double, locale: AppLocale = .ko) {
        guard let metadata, state.isSeekable else { return }
        let currentNs = UInt64(max(0, (state.currentTimeSeconds * 1_000_000_000.0).rounded()))
        let deltaNs = Int64((deltaSeconds * 1_000_000_000.0).rounded())
        let durationNs = metadata.durationSeconds.map { UInt64(max(0, ($0 * 1_000_000_000.0).rounded())) }
        guard let cue = WebMCueIndex.directionalSeekTarget(
            currentNs: currentNs,
            deltaNs: deltaNs,
            durationNs: durationNs,
            cues: metadata.cues
        ) else {
            return
        }
        performSeek(to: cue, resumePlay: state.wantsPlay && state.phase == .playing, locale: locale)
    }

    public func deferForHide() -> (position: Double, wantsPlay: Bool) {
        let snapshot = (position: state.currentTimeSeconds, wantsPlay: state.wantsPlay)
        playbackTask?.cancel()
        playbackTask = nil
        if state.phase == .playing {
            state.phase = .paused
        }
        return snapshot
    }

    public func revealFromHide(at position: Double, wantsPlay: Bool, locale: AppLocale = .ko) {
        state.currentTimeSeconds = max(0, position)
        state.wantsPlay = wantsPlay
        guard metadata != nil else { return }
        if wantsPlay {
            play(locale: locale)
        }
    }

    public func teardown() {
        let nextGen = state.generationID &+ 1
        activeTask?.cancel()
        activeTask = nil
        playbackTask?.cancel()
        playbackTask = nil
        loadCompletion = nil
        releasePlaybackResources()

        activeURL = nil
        metadata = nil
        packetQueue.removeAll()
        currentClusterOffset = nil
        nextClusterOffset = nil
        isEndOfStream = false
        lastPresentedPTSNs = nil
        currentColorBuffer = nil
        currentAlphaBuffer = nil
        lastFailureMessage = nil
        state = WebMPlaybackSessionState(phase: .idle, generationID: nextGen)
    }

    private func releasePlaybackResources() {
        let worker = decodeWorker
        Task { await worker.invalidate() }
        openedInput?.release()
        openedInput = nil
    }

    private func restartFromBeginning(metadata: WebMContainerMetadata, locale: AppLocale) {
        let cue = WebMCuePoint(timeNanoseconds: 0, clusterFileOffset: metadata.firstClusterOffset)
        performSeek(to: cue, resumePlay: true, locale: locale)
    }

    private func performSeek(to cue: WebMCuePoint, resumePlay: Bool, locale: AppLocale) {
        let genID = state.generationID
        playbackTask?.cancel()
        playbackTask = nil
        packetQueue.removeAll()
        currentClusterOffset = cue.clusterFileOffset
        nextClusterOffset = cue.clusterFileOffset
        isEndOfStream = false
        lastPresentedPTSNs = nil
        state.currentTimeSeconds = Double(cue.timeNanoseconds) / 1_000_000_000.0

        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await self.fetchNextCluster(generationID: genID)
                guard self.state.generationID == genID, !Task.isCancelled else { return }
                guard loaded, let keyPacket = self.packetQueue.first(where: \.isKeyframe) ?? self.packetQueue.first else {
                    return
                }
                if let idx = self.packetQueue.firstIndex(of: keyPacket) {
                    self.packetQueue.removeFirst(idx + 1)
                }
                guard await self.decodeAndPresent(packet: keyPacket, locale: locale, generationID: genID) else {
                    return
                }
                if resumePlay {
                    self.state.phase = .playing
                    self.startPlaybackLoop(locale: locale, generationID: genID)
                } else {
                    self.state.phase = .paused
                }
            } catch let error as ViewerError {
                guard self.state.generationID == genID, !Task.isCancelled else { return }
                self.fail(Self.mapFailure(error, codecID: self.metadata?.codec.codecID), locale: locale, generationID: genID)
            } catch {
                guard self.state.generationID == genID, !Task.isCancelled else { return }
                self.fail(.invalidContainer, locale: locale, generationID: genID)
            }
        }
    }

    /// Computes wall-clock sleep duration for `framePTSNs` anchored to `(anchorPTSNs, anchorClock)`
    /// so playback tracks actual inter-frame PTS deltas and subtracts decode time (`022` PR 3, `Failure 2`).
    public nonisolated static func nextFrameWaitDuration(
        framePTSNs: UInt64,
        anchorPTSNs: UInt64,
        anchorClock: ContinuousClock.Instant,
        now: ContinuousClock.Instant
    ) -> Duration {
        guard framePTSNs > anchorPTSNs else { return .zero }
        let deltaNs = framePTSNs - anchorPTSNs
        let target = anchorClock + .nanoseconds(Int64(clamping: deltaNs))
        guard target > now else { return .zero }
        return min(now.duration(to: target), .milliseconds(500))
    }

    private func startPlaybackLoop(locale: AppLocale, generationID: UInt64) {
        playbackTask?.cancel()
        playbackTask = Task { [weak self] in
            guard let self else { return }
            var anchorPTSNs: UInt64?
            var anchorClock: ContinuousClock.Instant?
            while self.state.generationID == generationID && self.state.phase == .playing && !Task.isCancelled {
                if self.packetQueue.isEmpty {
                    if self.isEndOfStream || self.nextClusterOffset == nil {
                        if self.state.loopsAtEnd, let metadata = self.metadata {
                            self.restartFromBeginning(metadata: metadata, locale: locale)
                        } else {
                            self.state.wantsPlay = false
                            self.state.phase = .ended
                        }
                        return
                    }
                    do {
                        let loaded = try await self.fetchNextCluster(generationID: generationID)
                        guard self.state.generationID == generationID, !Task.isCancelled else { return }
                        if !loaded || self.packetQueue.isEmpty {
                            if self.state.loopsAtEnd, let metadata = self.metadata {
                                self.restartFromBeginning(metadata: metadata, locale: locale)
                            } else {
                                self.state.wantsPlay = false
                                self.state.phase = .ended
                            }
                            return
                        }
                    } catch let error as ViewerError {
                        guard self.state.generationID == generationID, !Task.isCancelled else { return }
                        self.fail(Self.mapFailure(error, codecID: self.metadata?.codec.codecID), locale: locale, generationID: generationID)
                        return
                    } catch {
                        guard self.state.generationID == generationID, !Task.isCancelled else { return }
                        self.fail(.invalidContainer, locale: locale, generationID: generationID)
                        return
                    }
                }

                let packet = self.packetQueue.removeFirst()
                if anchorPTSNs == nil || anchorClock == nil {
                    anchorPTSNs = self.lastPresentedPTSNs ?? packet.presentationTimeNanoseconds
                    anchorClock = ContinuousClock.now
                }
                if let aPTS = anchorPTSNs, let aClock = anchorClock {
                    let wait = Self.nextFrameWaitDuration(
                        framePTSNs: packet.presentationTimeNanoseconds,
                        anchorPTSNs: aPTS,
                        anchorClock: aClock,
                        now: ContinuousClock.now
                    )
                    if wait > .zero {
                        try? await Task.sleep(for: wait)
                    }
                    guard self.state.generationID == generationID && self.state.phase == .playing && !Task.isCancelled else { return }
                }
                guard await self.decodeAndPresent(packet: packet, locale: locale, generationID: generationID) else {
                    return
                }
            }
        }
    }

    private func fetchNextCluster(generationID: UInt64) async throws -> Bool {
        guard let metadata, let openedInput, let offset = nextClusterOffset else {
            isEndOfStream = true
            return false
        }
        let result = try await decoderClient.readWebMClusterPackets(
            fileHandle: openedInput.fileHandle,
            clusterOffset: offset,
            videoTrackNumber: metadata.videoTrackNumber,
            alphaMode: metadata.alphaMode,
            timecodeScaleNanoseconds: metadata.timecodeScaleNanoseconds,
            generationID: generationID
        )
        guard state.generationID == generationID else { return false }
        currentClusterOffset = result.clusterOffset
        nextClusterOffset = result.isEndOfStream ? nil : result.nextClusterOffset
        isEndOfStream = result.isEndOfStream
        packetQueue.append(contentsOf: result.packets)
        return !result.packets.isEmpty
    }

    private func decodeAndPresent(
        packet: WebMVideoFramePacket,
        locale: AppLocale,
        generationID: UInt64
    ) async -> Bool {
        // Fail closed on backward mid-stream timestamps (`022`, `FR-009`).
        if let lastPTS = lastPresentedPTSNs, packet.presentationTimeNanoseconds < lastPTS {
            fail(.invalidContainer, locale: locale, generationID: generationID)
            return false
        }
        do {
            let pair = try await decodeWorker.decode(packet: packet)
            guard state.generationID == generationID, !Task.isCancelled else { return false }
            lastPresentedPTSNs = packet.presentationTimeNanoseconds
            state.currentTimeSeconds = Double(packet.presentationTimeNanoseconds) / 1_000_000_000.0
            currentColorBuffer = pair.colorBuffer
            currentAlphaBuffer = pair.alphaBuffer
            frameSequence &+= 1
            return true
        } catch {
            guard state.generationID == generationID, !Task.isCancelled else { return false }
            fail(.decodeFailed, locale: locale, generationID: generationID)
            return false
        }
    }

    private func fail(_ failure: WebMPlaybackFailure, locale: AppLocale, generationID: UInt64) {
        guard state.generationID == generationID else { return }
        playbackTask?.cancel()
        playbackTask = nil
        releasePlaybackResources()
        let msg = Self.errorMessage(for: failure, locale: locale)
        lastFailureMessage = msg
        state.wantsPlay = false
        state.phase = .failed(failure)
        currentColorBuffer = nil
        currentAlphaBuffer = nil
        onFailureAnnouncement?(msg)
        let callback = loadCompletion
        loadCompletion = nil
        callback?(.failure(failure))
    }

    public static func mapFailure(_ error: ViewerError, codecID: String? = nil) -> WebMPlaybackFailure {
        switch error {
        case .unsupportedCodec: return .unsupportedCodec(codecID ?? "unknown")
        case .spoofedOrScriptablePayload: return .spoofedOrScriptablePayload
        case .symlinkRejected: return .symlinkRejected
        case .fileReadFailed, .helperCrashed, .helperTimedOut, .helperUnavailable: return .fileReadFailed
        case .sandboxAccessDenied: return .sandboxAccessDenied
        case .decodeFailed: return .decodeFailed
        default: return .invalidContainer
        }
    }

    public static func errorMessage(for failure: WebMPlaybackFailure, locale: AppLocale) -> String {
        switch failure {
        case .unsupportedCodec(let codecName):
            let template = AppLanguage.text("webm.error.unsupportedCodec", in: locale)
            return String(format: template, codecName)
        case .invalidContainer, .decodeFailed, .spoofedOrScriptablePayload, .symlinkRejected, .fileReadFailed, .sandboxAccessDenied:
            return AppLanguage.text("webm.error.invalidContainer", in: locale)
        }
    }

    static func localizedErrorMessage(for failure: WebMPlaybackFailure) -> LocalizedMessage {
        switch failure {
        case .unsupportedCodec:
            return .error(.unsupportedCodec)
        case .fileReadFailed:
            return .error(.fileReadFailed)
        case .sandboxAccessDenied:
            return .error(.sandboxAccessDenied)
        case .symlinkRejected:
            return .error(.symlinkRejected)
        case .spoofedOrScriptablePayload:
            return .error(.spoofedOrScriptablePayload)
        case .invalidContainer, .decodeFailed:
            return .key("webm.error.invalidContainer")
        }
    }
}
