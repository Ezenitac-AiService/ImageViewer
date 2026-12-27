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
    case codes([RecognizedCode])
}

/// What is looked for, and the messages that belong to it.
enum RecognitionKind: Sendable {
    case text, codes

    var runningKey: String { self == .text ? "recognition.running" : "qr.running" }
    var preparingKey: String { self == .text ? "recognition.preparing" : "qr.preparing" }
    var nothingKey: String { self == .text ? "recognition.noText" : "qr.noCode" }
    var foundKey: String { self == .text ? "recognition.found" : "qr.found" }

    func key(for error: RecognitionError) -> String {
        switch error {
        case .imageChanged: "recognition.imageChanged"
        case .timedOut: self == .text ? "recognition.timedOut" : "qr.timedOut"
        case .failed: self == .text ? "recognition.failed" : "qr.failed"
        }
    }
}

struct RecognitionDelays: Equatable, Sendable {
    var progress: Duration = .milliseconds(500)
    var preparing: Duration = .seconds(3)
}

/// The question before an address of a QR code opens in the browser.
struct AddressConfirmation: Equatable, Sendable {
    let url: URL
    let host: String
    /// Cancel is the default.
    var isOpenFocused = false
}

/// "Recognize Text" and "Read QR Code" for one window or tab (`019` FR-012–FR-016, contract C8). What is found is untrusted
/// and private: it is only shown, copied when the user asks, and in no message, log, or setting (FR-018, FR-020).
extension MacViewerModel {
    var recognizedText: RecognizedText? {
        if case .text(let text) = recognition { return text }
        return nil
    }

    /// Only for an image that is seen alone, and not under a prompt. The next item is chosen before its picture appears: until then
    /// the picture on screen is another one (`019` T172). Marks would lie wrong over two pages.
    var canRecognize: Bool {
        viewMode == .singleImage && !isTabHidden && missingLocation == nil && currentSurface != nil && isPictureOfCurrentItem && activeSpread?.isPaired != true
            && session.currentEntry.map { $0.mediaKind != .video } == true && !shortcutContext.hasBlockingFocus
    }

    /// Shown with a Cancel button once a recognition takes longer.
    var recognitionNotice: String? {
        switch recognition {
        case .running(.visible): localized(recognitionKind.runningKey)
        case .running(.preparing): localized(recognitionKind.preparingKey)
        case .idle, .running(.quiet), .text, .codes: nil
        }
    }

    func recognizeText() {
        recognize(.text) { client, call in
            let text = try await client.recognizeText(url: call.url, shown: call.shown, generationID: call.generationID, source: call.source, limits: call.limits)
            return Found(state: text.lines.isEmpty ? nil : .text(text), count: text.lines.count)
        }
    }

    func readQRCodes() {
        recognize(.codes) { client, call in
            let reply = try await client.readCodes(url: call.url, shown: call.shown, generationID: call.generationID, source: call.source, limits: call.limits)
            return Found(state: reply.codes.isEmpty ? nil : .codes(reply.codes), count: reply.codes.count, hasCodeWithoutText: reply.unreadableCount > 0)
        }
    }

    private struct Found: Sendable {
        /// `nil` when there is nothing to show.
        let state: RecognitionState?
        let count: Int
        /// A code was found whose content is not text (FR-016).
        var hasCodeWithoutText = false
    }

    private struct Call: Sendable {
        let url: URL
        let shown: FileSnapshot
        let generationID: UInt64
        let source: RecognitionSource
        let limits: ResourceLimits
    }

    private func recognize(_ kind: RecognitionKind, _ read: @escaping @Sendable (IsolatedDecoderClient, Call) async throws -> Found) {
        guard canRecognize, let frame = currentSurface, let entry = session.currentEntry else { return }
        endRecognition()
        stopSlideshow()  // the next image would end it
        recognitionKind = kind
        guard let shown = frame.file else { return gallery.post(.recognition, .key(kind.key(for: .failed))) }
        let source: RecognitionSource = entry.archiveDescriptor.map { .archiveEntry($0, password: activeArchivePassword, frameIndex: frame.frameIndex) }
            ?? .frame(frame.frameIndex)
        let call = Call(url: entry.url, shown: shown, generationID: frame.metadata.generationID, source: source,
                        limits: ResourceLimits(maxPixelCount: Int64(settings.maxPixelMegapixels) * 1_000_000))
        let (client, delays) = (isolatedDecoderClient, recognitionDelays)
        recognition = .running(.quiet)
        recognitionProgress = Task { [weak self] in
            try await Task.sleep(for: delays.progress)
            self?.showRecognitionPhase(.visible)
            try await Task.sleep(for: delays.preparing - delays.progress)
            self?.showRecognitionPhase(.preparing)
        }
        recognitionTask = Task { [weak self] in
            do {
                let found = try await read(client, call)
                guard let self, !Task.isCancelled else { return }
                recognitionDidEnd()
                guard let state = found.state else {
                    recognition = .idle
                    return gallery.post(.recognition, .key(found.hasCodeWithoutText ? "qr.notText" : kind.nothingKey))
                }
                chosenCodeIndex = 0
                recognition = state
                let message = String(format: localized(kind.foundKey), found.count)
                if found.hasCodeWithoutText {
                    gallery.post(.recognition, .key("qr.notText"), after: message)
                } else {
                    gallery.announce(message, .high)
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                recognitionDidEnd()
                recognition = .idle
                gallery.post(.recognition, .key(kind.key(for: error as? RecognitionError ?? .failed)))
            }
        }
    }

    private func showRecognitionPhase(_ phase: RecognitionState.Phase) {
        guard case .running = recognition, !Task.isCancelled else { return }
        recognition = .running(phase)
        if let recognitionNotice { gallery.announce(recognitionNotice, .low) }
    }

    /// The timer stops at once. The task itself can still wait until its connection is closed, and a timer that
    /// ends with it would count for the next recognition.
    private func recognitionDidEnd() {
        recognitionTask = nil
        recognitionProgress?.cancel()
        recognitionProgress = nil
    }

    /// Stops a recognition or puts its result away. `false` when there was none.
    @discardableResult
    func endRecognition() -> Bool {
        guard recognition != .idle || recognitionTask != nil else { return false }
        recognitionTask?.cancel()
        recognitionDidEnd()
        recognitionSelection = nil
        addressConfirmation = nil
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
        await copy(recognitionSelection?.text(in: recognizedText) ?? recognizedText.fullText)
    }

    /// What is shown: text, or the complete content of the chosen code.
    func copyRecognized() async {
        if let chosenCode { await copy(chosenCode.content) } else { await copyRecognizedText() }
    }

    private func copy(_ text: String) async {
        if await clipboardPresenter.copyText(text) { gallery.announce(localized("recognition.copied"), .high) }
    }

    // MARK: QR codes

    var recognizedCodes: [RecognizedCode] {
        if case .codes(let codes) = recognition { return codes }
        return []
    }

    var chosenCode: RecognizedCode? { recognizedCodes.indices.contains(chosenCodeIndex) ? recognizedCodes[chosenCodeIndex] : nil }

    func chooseCode(_ index: Int) {
        if recognizedCodes.indices.contains(index), addressConfirmation == nil { chosenCodeIndex = index }
    }

    private var chosenAddress: AddressConfirmation? {
        guard let chosenCode, case .web(let url, let host) = CodeAction.classify(chosenCode.content) else { return nil }
        return AddressConfirmation(url: url, host: host)
    }

    /// Only a valid web address can be opened (contract C9).
    var canOpenChosenCode: Bool { chosenAddress != nil }

    /// Asks first. Nothing else sets the question, and only its answer opens an address (FR-017).
    func askToOpenChosenCode() {
        guard !shortcutContext.hasBlockingFocus, let chosenAddress else { return }
        makeWayForPrompt()
        addressConfirmation = chosenAddress
    }

    func cancelOpeningAddress() { addressConfirmation = nil }

    func toggleAddressChoice() {
        addressConfirmation?.isOpenFocused.toggle()
        if let isOpen = addressConfirmation?.isOpenFocused {
            gallery.announce(localized(isOpen ? "qr.confirm.open" : "qr.confirm.cancel"), .high)
        }
    }

    /// `Return`: the marked button, which is Cancel at first.
    func activateAddressChoice() {
        if addressConfirmation?.isOpenFocused == true { openConfirmedAddress() } else { cancelOpeningAddress() }
    }

    func openConfirmedAddress() {
        guard let question = addressConfirmation else { return }
        addressConfirmation = nil
        Task {
            // The browser can report a failure late.
            if !(await addressOpener.open(question.url)) { gallery.post(.recognition, .key("qr.openFailed")) }
        }
    }
}
