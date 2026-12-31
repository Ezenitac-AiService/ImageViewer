import AVFoundation
import CoreGraphics
import Foundation
import ImageViewerCore

/// What a tab was doing when it was hidden, and one small still picture (`019` FR-011, R7).
struct HiddenTabState {
    static let maxPreviewSide = 1_280

    var preview: CGImage?
    var video: (position: CMTime, isPlaying: Bool)?
    var webM: (position: Double, wantsPlay: Bool)?
    var hadSlideshow = false
    var wasReadingCaptureDates = false
    var previewTask: Task<Void, Never>?

    /// Another item is current now: neither the picture nor the position belongs to it.
    mutating func forgetItem() {
        previewTask?.cancel()
        previewTask = nil
        preview = nil
        video = nil
        webM = nil
    }
}

extension MacViewerModel {
    /// Stops everything that only a visible tab needs, and lets go of its pictures. A file operation of this
    /// tab goes on, and open prompts stay.
    func hideTab() {
        guard !isTabHidden else { return }
        var state = HiddenTabState()
        state.hadSlideshow = session.isSlideshowActive
        stopSlideshow()
        if videoController.player != nil || videoController.isChecking || videoController.hasPendingVideo {
            state.video = videoController.deferForHide()
        }
        if webMController.isActiveForCurrentSession {
            state.webM = webMController.deferForHide()
        }
        decodeTask?.cancel()
        clearSpreadPartner()
        closeSelectionInfo()
        state.wasReadingCaptureDates = scanCoordinator.isReadingCaptureDates
        whileHidden = state
        isTabHidden = true
        makePreview(image: currentImage, frame: currentSurface)
        currentImage = nil
        currentSurface = nil
        thumbnailCoordinator.suspend()
        scanCoordinator.suspend()
        if relistTask != nil { isListStale = true }
    }

    /// Shows the tab as it was: first the small picture, then everything again.
    func showTab() {
        guard isTabHidden else { return }
        isTabHidden = false
        speakMessageSoon()
        let state = whileHidden
        state.previewTask?.cancel()
        whileHidden = HiddenTabState()
        thumbnailCoordinator.resume()
        scanCoordinator.resume()
        if archiveOpening?.isWaitingAnnouncementPending == true, let notice = archiveOpeningNotice {
            archiveOpening?.isWaitingAnnouncementPending = false
            gallery.announce(notice, .low)
        }
        announcePendingRefreshIfNeeded()
        guard madeFor == nil else { return openMadeForPlace() }
        if missingLocation != nil { return reopenReturnedLocation() }
        catchUpWithFolder()
        guard let entry = session.currentEntry else { return }
        // Actual size counts pixels, and the small picture has fewer.
        if session.transform.fitMode != .actualSize { currentImage = state.preview }
        if isCurrentEntryWebM, let webM = state.webM {
            webMController.revealFromHide(at: webM.position, wantsPlay: webM.wantsPlay && !hasOpenPrompt, locale: settings.locale)
        } else if entry.mediaKind == .video, let video = state.video, videoController.hasPendingVideo(for: entry.url) {
            videoController.revealFromHide(at: video.position, playing: video.isPlaying && !hasOpenPrompt)
        } else {
            scheduleDecode(url: entry.url, isSlideshowAdvance: false, keepsMessage: true, isNewImage: false)
            if let video = state.video { videoController.resume(at: video.position, playing: video.isPlaying && !hasOpenPrompt) }
        }
        if state.hadSlideshow, !session.isSlideshowActive { toggleSlideshow() }
        if state.wasReadingCaptureDates { startCaptureDateLoadingIfNeeded() }
    }

    /// Reads the folder again when it changed meanwhile, and only its cards otherwise.
    private func catchUpWithFolder() {
        guard case .folder(let url, _) = session.accessMode, url.path != "/" else { isListStale = false; return }
        if isListStale {
            isListStale = false
            isCatchingUp = true
            relistCurrentFolder()
        } else {
            Task { await rescanCards() }
        }
    }

    private func makePreview(image: CGImage?, frame: IsolatedDecodedFrame?) {
        guard image != nil || frame != nil else { return }
        whileHidden.previewTask = Task { [weak self] in
            let preview = await Task.detached(priority: .userInitiated) {
                // Not through a copy of the whole picture, which would stay in memory (SC-003).
                image.map(Self.reduced) ?? frame.flatMap { CanvasHostNSView.withCGImage(of: $0, Self.reduced) }
            }.value
            guard let self, isTabHidden, !Task.isCancelled else { return }
            whileHidden.preview = preview
        }
    }

    nonisolated static func reduced(_ image: CGImage) -> CGImage? {
        let scale = min(1, Double(HiddenTabState.maxPreviewSide) / Double(max(image.width, image.height)))
        let size = (width: max(1, Int(Double(image.width) * scale)), height: max(1, Int(Double(image.height) * scale)))
        let isWide = image.colorSpace.map { $0.isWideGamutRGB || CGColorSpaceUsesExtendedRange($0) || CGColorSpaceUsesITUR_2100TF($0) } ?? false
        let targetSpace = (isWide ? CGColorSpace(name: CGColorSpace.displayP3) : CGColorSpace(name: CGColorSpace.sRGB))
            ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: targetSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        return context.makeImage()
    }
}
