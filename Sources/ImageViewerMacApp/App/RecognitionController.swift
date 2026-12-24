import Foundation
import ImageViewerCore

/// Where a recognition stands (`019` data-model §4). It belongs to the one picture that is displayed.
enum RecognitionState: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        /// Too short to say anything about it.
        case quiet
        case visible
        /// The system prepares recognition once after the app was installed, which takes about 16 s.
        case preparing
    }

    case idle
    case running(Phase)
    case text(RecognizedText)
}

struct RecognitionDelays: Equatable, Sendable {
    var progress: Duration = .milliseconds(500)
    var preparing: Duration = .seconds(3)
}

/// "Recognize Text" for one window or tab (`019` FR-012–FR-015, contract C8). Recognized text is untrusted and private:
/// it is only shown, copied when the user asks, and in no message, log, or setting (FR-018, FR-020).
extension MacViewerModel {
    var recognizedText: RecognizedText? {
        if case .text(let text) = recognition { return text }
        return nil
    }

    /// Only for an image that is seen, and not under a prompt.
    var canRecognize: Bool {
        viewMode == .singleImage && !isTabHidden && missingLocation == nil && currentSurface != nil
            && session.currentEntry.map { $0.mediaKind != .video } == true && !shortcutContext.hasBlockingFocus
    }

    /// Shown with a Cancel button once a recognition takes longer.
    var recognitionNotice: String? {
        switch recognition {
        case .running(.visible): localized("recognition.running")
        case .running(.preparing): localized("recognition.preparing")
        case .idle, .running(.quiet), .text: nil
        }
    }

    func recognizeText() {
        guard canRecognize, let frame = currentSurface, let entry = session.currentEntry else { return }
        endRecognition()
        stopSlideshow()  // the next image would end it
        guard let shown = frame.file else { return postRecognition(.failed) }
        let source: RecognitionSource = entry.archiveDescriptor.map { .archiveEntry($0, password: activeArchivePassword) } ?? .frame(frame.frameIndex)
        let limits = ResourceLimits(maxPixelCount: Int64(settings.maxPixelMegapixels) * 1_000_000)
        let (client, url, id, delays) = (isolatedDecoderClient, entry.url, frame.metadata.generationID, recognitionDelays)
        recognition = .running(.quiet)
        recognitionTask = Task { [weak self] in
            let progress = Task { [weak self] in
                try await Task.sleep(for: delays.progress)
                self?.showRecognitionPhase(.visible)
                try await Task.sleep(for: delays.preparing - delays.progress)
                self?.showRecognitionPhase(.preparing)
            }
            defer { progress.cancel() }
            do {
                let text = try await client.recognizeText(url: url, shown: shown, generationID: id, source: source, limits: limits)
                guard let self, !Task.isCancelled else { return }
                recognitionTask = nil
                guard !text.lines.isEmpty else {
                    recognition = .idle
                    return postRecognition(nil)
                }
                recognition = .text(text)
                AccessibilityAnnouncer.announce(String(format: localized("recognition.found"), text.lines.count))
            } catch {
                guard let self, !Task.isCancelled else { return }
                recognitionTask = nil
                recognition = .idle
                postRecognition(error as? RecognitionError ?? .failed)
            }
        }
    }

    private func showRecognitionPhase(_ phase: RecognitionState.Phase) {
        guard case .running = recognition, !Task.isCancelled else { return }
        recognition = .running(phase)
        if let recognitionNotice { AccessibilityAnnouncer.announce(recognitionNotice) }
    }

    /// How it ended without a result; `nil` means that there is no text.
    private func postRecognition(_ error: RecognitionError?) {
        let key = switch error {
        case nil: "recognition.noText"
        case .imageChanged: "recognition.imageChanged"
        case .timedOut: "recognition.timedOut"
        case .failed: "recognition.failed"
        }
        gallery.post(.recognition, .key(key))
    }

    /// Stops a recognition or puts its result away. `false` when there was none.
    @discardableResult
    func endRecognition() -> Bool {
        guard recognition != .idle || recognitionTask != nil else { return false }
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionSelection = nil
        recognition = .idle
        return true
    }

    /// An animated image waits here while the text of its frame is read or shown.
    func waitForRecognitionToEnd() async {
        while recognition != .idle, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(30)) }
    }

    // MARK: Selecting and copying

    func selectAllRecognizedText() {
        if let recognizedText { recognitionSelection = .all(of: recognizedText) }
    }

    /// Copies the selection, or everything when nothing is selected (US3/AC2).
    func copyRecognizedText() async {
        guard let recognizedText else { return }
        let text = recognitionSelection?.text(in: recognizedText) ?? recognizedText.fullText
        if await clipboardPresenter.copyText(text) { AccessibilityAnnouncer.announce(localized("recognition.copied")) }
    }
}
