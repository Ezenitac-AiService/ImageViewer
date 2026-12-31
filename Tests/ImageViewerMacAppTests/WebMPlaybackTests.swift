import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageViewerCore
import ImageViewerDecoderService
import QuartzCore
import Testing
@testable import ImageViewerMacApp

private final class LocalWebMPlaybackTransport: DecoderXPCTransport, @unchecked Sendable {
    let helper = IsolatedImageDecoder()
    var inspectCalls = 0
    var readClusterCalls = 0

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata { throw ViewerError.unsupportedFormat }
    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.unsupportedFormat }
    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.unsupportedFormat }
    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult { throw ViewerError.unsupportedFormat }
    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.unsupportedFormat }
    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.unsupportedFormat }
    func invalidate() async {}

    func inspectWebM(generationID: UInt64, fileHandle: FileHandle, maxFileSizeBytes: UInt64, maxElements: Int) async throws -> WebMContainerMetadata {
        inspectCalls += 1
        return try await withCheckedThrowingContinuation { cont in
            helper.inspectWebM(generationID: generationID, fileHandle: fileHandle, maxFileSizeBytes: Int64(clamping: maxFileSizeBytes), maxElements: Int64(clamping: maxElements)) { data, err in
                if let err { cont.resume(throwing: ViewerError(rawValue: err.intValue) ?? .decodeFailed); return }
                guard let data, let meta = try? JSONDecoder().decode(WebMContainerMetadata.self, from: data) else {
                    cont.resume(throwing: ViewerError.decodeFailed); return
                }
                cont.resume(returning: meta)
            }
        }
    }

    func readWebMClusterPackets(generationID: UInt64, fileHandle: FileHandle, clusterOffset: UInt64, videoTrackNumber: UInt64, alphaMode: Bool, timecodeScaleNanoseconds: UInt64, maxClusterBytes: Int, maxFrameBytes: Int, maxElements: Int) async throws -> WebMClusterPackets {
        readClusterCalls += 1
        return try await withCheckedThrowingContinuation { cont in
            helper.readWebMClusterPackets(generationID: generationID, fileHandle: fileHandle, clusterOffset: clusterOffset, videoTrackNumber: videoTrackNumber, alphaMode: alphaMode, timecodeScaleNanoseconds: timecodeScaleNanoseconds, maxClusterBytes: Int64(clamping: maxClusterBytes), maxFrameBytes: Int64(clamping: maxFrameBytes), maxElements: Int64(clamping: maxElements)) { data, err in
                if let err { cont.resume(throwing: ViewerError(rawValue: err.intValue) ?? .decodeFailed); return }
                guard let data, let packets = try? WebMClusterPackets.decodeBinary(data) else {
                    cont.resume(throwing: ViewerError.decodeFailed); return
                }
                cont.resume(returning: packets)
            }
        }
    }
}

@Suite("022 WebM playback, alpha compositing, ShortcutGate, fallback & FR-011 VideoCanvasView tests")
struct WebMPlaybackTests {
    @Test("US1: WebMPlayerController honors autoplay=false, loop=false, play/pause, and tab hide/show intent")
    @MainActor
    func playbackStateAndTabVisibility() async throws {
        let transport = LocalWebMPlaybackTransport()
        let url = try WebMFixtureBuilder.writeTempFile(WebMFixtureBuilder.makeValidVP9(duration: 1_000, includeCues: true, hasAudioTrack: true))
        defer { try? FileManager.default.removeItem(at: url) }

        let controller = WebMPlayerController(
            decoderClient: IsolatedDecoderClient { transport },
            capabilityProvider: { WebMHardwareCapability.current() }
        )

        controller.load(url: url, autoplay: false, loop: false, locale: .ko)
        let ready = await waitUntil(timeout: .seconds(5)) { controller.state.phase == .readyPaused }
        #expect(ready)
        #expect(controller.state.wantsPlay == false)
        #expect(controller.state.loopsAtEnd == false)
        #expect(controller.state.isSeekable == true)
        #expect(controller.state.hasAudioTrack == true)
        #expect(controller.state.showsNoCuesNotice == false)
        #expect(controller.currentColorBuffer != nil)

        controller.play(locale: .ko)
        let ended = await waitUntil(timeout: .seconds(5)) { controller.state.phase == .ended }
        #expect(ended)

        // Tab hide/show preserves wantsPlay (false after non-looping .ended) and currentTimeSeconds
        let snapshot = controller.deferForHide()
        #expect(snapshot.wantsPlay == false)
        controller.revealFromHide(at: 0.25, wantsPlay: false, locale: .ko)
        #expect(controller.state.currentTimeSeconds == 0.25)
        #expect(controller.state.wantsPlay == false)

        controller.teardown()
        #expect(controller.state.phase == .idle)
        #expect(controller.currentColorBuffer == nil)
        #expect(controller.metadata == nil)
    }

    @Test("US1: Missing Cues and missing Duration configure transport state properly")
    @MainActor
    func missingCuesAndDurationStates() async throws {
        let transport = LocalWebMPlaybackTransport()
        let noCuesURL = try WebMFixtureBuilder.writeTempFile(WebMFixtureBuilder.makeValidVP9(duration: 5_000, includeCues: false))
        let noDurURL = try WebMFixtureBuilder.writeTempFile(WebMFixtureBuilder.makeValidVP9(duration: nil, includeCues: false))
        defer {
            try? FileManager.default.removeItem(at: noCuesURL)
            try? FileManager.default.removeItem(at: noDurURL)
        }

        let controller = WebMPlayerController(decoderClient: IsolatedDecoderClient { transport })

        controller.load(url: noCuesURL, autoplay: false, loop: true)
        #expect(await waitUntil(timeout: .seconds(5)) { controller.state.phase == .readyPaused })
        #expect(controller.state.durationSeconds != nil)
        #expect(controller.state.isSeekable == false)
        #expect(controller.state.showsNoCuesNotice == true)

        controller.load(url: noDurURL, autoplay: false, loop: true)
        #expect(await waitUntil(timeout: .seconds(5)) { controller.state.phase == .readyPaused })
        #expect(controller.state.durationSeconds == nil)
        #expect(controller.state.isSeekable == false)
        #expect(controller.state.showsNoCuesNotice == false)
        controller.teardown()
    }

    @Test("US1: AlphaMode=1 compositing produces expected transparent pixels")
    func alphaCompositingPositivePixels() throws {
        var colorBuf: CVPixelBuffer?
        var alphaBuf: CVPixelBuffer?
        let attrs = [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary
        #expect(CVPixelBufferCreate(kCFAllocatorDefault, 2, 2, kCVPixelFormatType_32BGRA, attrs, &colorBuf) == kCVReturnSuccess)
        #expect(CVPixelBufferCreate(kCFAllocatorDefault, 2, 2, kCVPixelFormatType_32BGRA, attrs, &alphaBuf) == kCVReturnSuccess)
        guard let colorBuf, let alphaBuf else { Issue.record("Buffer creation failed"); return }

        CVPixelBufferLockBaseAddress(colorBuf, [])
        CVPixelBufferLockBaseAddress(alphaBuf, [])
        if let cb = CVPixelBufferGetBaseAddress(colorBuf)?.assumingMemoryBound(to: UInt8.self),
           let ab = CVPixelBufferGetBaseAddress(alphaBuf)?.assumingMemoryBound(to: UInt8.self) {
            // Pixel (0,0): pure red, opaque (alpha 255). Pixel (1,0): pure red, transparent (alpha 0).
            cb[0] = 0; cb[1] = 0; cb[2] = 255; cb[3] = 255
            cb[4] = 0; cb[5] = 0; cb[6] = 255; cb[7] = 255
            ab[0] = 255; ab[1] = 255; ab[2] = 255; ab[3] = 255
            ab[4] = 0; ab[5] = 0; ab[6] = 0; ab[7] = 255
        }
        CVPixelBufferUnlockBaseAddress(alphaBuf, [])
        CVPixelBufferUnlockBaseAddress(colorBuf, [])

        let composited = try #require(WebMMetalRenderer.compositeBGRAWithAlpha(colorBuffer: colorBuf, alphaBuffer: alphaBuf))
        let data = try #require(composited.dataProvider?.data as Data?)
        // Pixel (0,0) RGBA = (255, 0, 0, 255)
        #expect(data[0] == 255 && data[3] == 255)
        // Pixel (1,0) RGBA = (0, 0, 0, 0)
        #expect(data[4] == 0 && data[7] == 0)
    }

    @Test("US1: ShortcutGate guards Shift+Left/Shift+Right and scrubber focus suppresses Left/Right")
    func shortcutGatePrecedence() {
        let single = ShortcutContext(accessMode: .folder, viewMode: .single)
        #expect(ShortcutGate.allows(.webmSeekBackward, context: single))
        #expect(ShortcutGate.allows(.webmSeekForward, context: single))
        #expect(ShortcutGate.allows(.previousItem, context: single))
        #expect(ShortcutGate.allows(.nextItem, context: single))

        let focusedScrubber = ShortcutContext(isWebMScrubberFocused: true, accessMode: .folder, viewMode: .single)
        #expect(!ShortcutGate.allows(.previousItem, context: focusedScrubber))
        #expect(!ShortcutGate.allows(.nextItem, context: focusedScrubber))
        #expect(ShortcutGate.allows(.webmSeekBackward, context: focusedScrubber))

        let textInput = ShortcutContext(isTextInputFocused: true, accessMode: .folder, viewMode: .single)
        #expect(!ShortcutGate.allows(.webmSeekBackward, context: textInput))
        #expect(!ShortcutGate.allows(.webmSeekForward, context: textInput))

        let modalOpen = ShortcutContext(isRenameOverlay: true, accessMode: .folder, viewMode: .single)
        #expect(!ShortcutGate.allows(.webmSeekBackward, context: modalOpen))
        #expect(!ShortcutGate.allows(.webmSeekForward, context: modalOpen))

        let browser = ShortcutContext(accessMode: .folder, viewMode: .browser)
        #expect(!ShortcutGate.allows(.webmSeekBackward, context: browser))
        #expect(!ShortcutGate.allows(.webmSeekForward, context: browser))
    }

    @Test("US3: Simulated M1 AV1 and VP8 fail closed with localized message, VoiceOver announcement, and 0 retries")
    @MainActor
    func unsupportedCodecFallbackAndAnnouncement() async throws {
        let transport = LocalWebMPlaybackTransport()
        let av1URL = try WebMFixtureBuilder.writeTempFile(WebMFixtureBuilder.makeValidAV1())
        let vp8URL = try WebMFixtureBuilder.writeTempFile(WebMFixtureBuilder.buildWebM(
            tracks: [WebMFixtureBuilder.TrackSpec(codecID: "V_VP8", pixelWidth: 64, pixelHeight: 64)]
        ))
        defer {
            try? FileManager.default.removeItem(at: av1URL)
            try? FileManager.default.removeItem(at: vp8URL)
        }

        var announcements: [String] = []
        let controller = WebMPlayerController(
            decoderClient: IsolatedDecoderClient { transport },
            capabilityProvider: { WebMHardwareCapability(vp9HardwareSupported: true, av1HardwareSupported: false) }
        )
        controller.onFailureAnnouncement = { announcements.append($0) }

        controller.load(url: av1URL, autoplay: true, loop: true, locale: .ko)
        #expect(await waitUntil(timeout: .seconds(5)) {
            if case .failed(.unsupportedCodec("V_AV1")) = controller.state.phase { return true }
            return false
        })
        #expect(transport.inspectCalls == 1)
        #expect(announcements.count == 1)
        #expect(announcements[0].contains("V_AV1"))

        controller.load(url: vp8URL, autoplay: true, loop: true, locale: .en)
        #expect(await waitUntil(timeout: .seconds(5)) {
            if case .failed(.unsupportedCodec("V_VP8")) = controller.state.phase { return true }
            return false
        })
        #expect(transport.inspectCalls == 2)
        #expect(announcements.count == 2)
        #expect(announcements[1].contains("V_VP8"))
        controller.teardown()
    }

    @Test("US3: VideoCanvasNSView updates preferredDynamicRange dynamically without recreating AVPlayerItem (FR-011)")
    @MainActor
    func videoCanvasDynamicRangeToggle() {
        let view = VideoCanvasNSView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        view.playerView.wantsLayer = true
        let player = AVPlayer()
        view.playerView.player = player
        let item = player.currentItem

        view.applyDynamicRange(hdrDisplayEnabled: false, displaySupportsHDR: true)
        if #available(macOS 26.0, *), let layer = view.playerView.layer {
            #expect(layer.preferredDynamicRange == .standard)
        }
        view.applyDynamicRange(hdrDisplayEnabled: true, displaySupportsHDR: true)
        if #available(macOS 26.0, *), let layer = view.playerView.layer {
            #expect(layer.preferredDynamicRange == .high)
        }
        #expect(view.playerView.player?.currentItem === item)
    }

    @Test("US1: WebMCanvasNSView respects 018 right-drag suppression")
    @MainActor
    func webMCanvasRightDragSuppression() {
        let view = WebMCanvasNSView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        view.mouseOptions = CanvasMouseOptions(rightDragGesturesEnabled: true)
        view.isPointerInputSuppressed = false
        #expect(view.takesRightClick == true)
        view.isPointerInputSuppressed = true
        #expect(view.takesRightClick == false)
    }

    @Test("PR3 Failure 1: WebMPlayerController publishes objectWillChange directly for WebMViewerContainer")
    @MainActor
    func modelForwardsWebMObjectWillChange() {
        let model = MacViewerModel()
        var changeCount = 0
        let cancellable = model.webMController.objectWillChange.sink { changeCount += 1 }
        defer { cancellable.cancel() }
        model.webMController.setOverlayVisible(true)
        #expect(changeCount >= 1)
    }

    @Test("PR3 Failure 2: Wall-clock PTS pacing handles 60 fps and 24 fps deltas accounting for decode time")
    func wallClockPTSPacing() {
        let anchorClock = ContinuousClock.now
        // 60 fps: frame at 16.666 ms after 5 ms decode should wait ~11.666 ms
        let wait60 = WebMPlayerController.nextFrameWaitDuration(
            framePTSNs: 16_666_666,
            anchorPTSNs: 0,
            anchorClock: anchorClock,
            now: anchorClock + .milliseconds(5)
        )
        #expect(wait60 >= .milliseconds(10) && wait60 <= .milliseconds(13))

        // 24 fps: frame at 41.666 ms after 5 ms decode should wait ~36.666 ms
        let wait24 = WebMPlayerController.nextFrameWaitDuration(
            framePTSNs: 41_666_666,
            anchorPTSNs: 0,
            anchorClock: anchorClock,
            now: anchorClock + .milliseconds(5)
        )
        #expect(wait24 >= .milliseconds(35) && wait24 <= .milliseconds(38))

        // Late frame: should wait 0 (no sleep)
        let waitLate = WebMPlayerController.nextFrameWaitDuration(
            framePTSNs: 16_666_666,
            anchorPTSNs: 0,
            anchorClock: anchorClock,
            now: anchorClock + .milliseconds(50)
        )
        #expect(waitLate == .zero)
    }

    @Test("PR3 Failure 5: WebMMetalRenderer uses sRGB colorspace for SDR and extendedLinearDisplayP3 for HDR")
    @MainActor
    func webMMetalRendererLayerColorspace() {
        guard let renderer = WebMMetalRenderer() else { return }
        let layer = CAMetalLayer()
        renderer.configure(layer: layer)
        #expect(layer.colorspace?.name == CGColorSpace.sRGB)

        renderer.hdrDisplayEnabled = true
        renderer.displaySupportsHDR = true
        renderer.setContentHDR(true, on: layer)
        #expect(layer.colorspace?.name == CGColorSpace.extendedLinearDisplayP3)

        renderer.setContentHDR(false, on: layer)
        #expect(layer.colorspace?.name == CGColorSpace.sRGB)
    }

    @Test("PR3 Failure 4: VideoPlayerController dynamically toggles SDR AVVideoComposition without recreating AVPlayerItem")
    @MainActor
    func videoPlayerControllerDynamicSDRComposition() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("webm-sdr-comp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let mp4URL = try await GalleryFixtureBuilder.writeClip("sample.mp4", in: dir)
        let model = GalleryTestModel.make(settingsDir: dir)

        let controller = VideoPlayerController()
        controller.load(url: mp4URL, autoplay: false, muted: true, loop: true, placeReader: model.context.placeReader)
        let loaded = await waitUntil(timeout: .seconds(5)) { controller.player?.currentItem != nil }
        #expect(loaded)
        let originalItem = try #require(controller.player?.currentItem)

        controller.setHDRDisplayAllowed(false)
        #expect(controller.isHDRDisplayAllowed == false)
        let applied = await waitUntil(timeout: .seconds(5)) { originalItem.videoComposition != nil }
        #expect(applied)
        let comp = try #require(originalItem.videoComposition)
        #expect(comp.colorPrimaries == AVVideoColorPrimaries_ITU_R_709_2)
        #expect(comp.colorTransferFunction == AVVideoTransferFunction_ITU_R_709_2)
        #expect(comp.colorYCbCrMatrix == AVVideoYCbCrMatrix_ITU_R_709_2)
        #expect(controller.player?.currentItem === originalItem)

        controller.setHDRDisplayAllowed(true)
        #expect(controller.isHDRDisplayAllowed == true)
        #expect(originalItem.videoComposition == nil)
        #expect(controller.player?.currentItem === originalItem)

        controller.teardown()
    }

    @Test("PR3 Spec 2: ViewerCanvasBackdrop exposes shared app canvas background color")
    func viewerCanvasBackdropShared() {
        #expect(ViewerCanvasBackdrop.color == .black)
        #expect(ViewerCanvasBackdrop.nsColor == .black)
    }
}
