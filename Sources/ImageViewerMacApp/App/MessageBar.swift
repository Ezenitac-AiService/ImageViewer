import AppKit
import ImageViewerCore
import SwiftUI

/// What the message bar shows and what takes it away (`019` T169, FR-027 (g)). `diagnostic` holds the text.
struct MessageBarState {
    /// The picture that a message can belong to.
    struct Picture: Equatable {
        let id: String
        let url: URL
    }

    enum Kind {
        case message
        case pictureError(isSpoken: Bool)
    }

    /// New for each message, also for the same text: it can be caused twice.
    private(set) var id = UUID()
    /// The shown message is the error of the current picture.
    private(set) var isPictureError = false
    /// VoiceOver has not said it yet (T139).
    var isUnspoken = false
    /// What the next change of `diagnostic` is.
    var next = Kind.message
    var picture: Picture?
    /// It has no answer yet: neither shown nor refused.
    var isPictureLoading = false
    /// Its error needs no announcement any more when the same picture is decoded again.
    var isErrorKnown = false
    /// The message that says that the settings could not be read. Every tab shows it, and only the first one says it.
    var settingsError: UUID?
    /// The message that goes when the picture that the user opened has its answer.
    var leaving: UUID?
    /// The error of the current picture, until the message that is shown now is gone.
    var waiting: (error: LocalizedMessage, isSpoken: Bool)?

    mutating func didChange(hasMessage: Bool) {
        id = UUID()
        switch next {
        case .message: (isPictureError, isUnspoken) = (false, hasMessage)
        case .pictureError(let isSpoken): (isPictureError, isUnspoken) = (hasMessage, hasMessage && isSpoken)
        }
        next = .message
    }
}

extension MacViewerModel {
    /// Called for every change of `diagnostic`.
    func messageDidChange(from old: LocalizedMessage? = nil) {
        // It is still true when the message in its place is gone, and it was said when it appeared.
        if case .message = messageBar.next, diagnostic != nil, messageBar.isPictureError, let old {
            messageBar.waiting = (old, messageBar.isUnspoken)
        }
        messageBar.didChange(hasMessage: diagnostic != nil)
        if diagnostic == nil {
            if let waiting = messageBar.waiting { showPictureError(waiting.error, isSpoken: waiting.isSpoken) }
        } else {
            speakMessageSoon()
        }
    }

    /// The button of the message bar.
    func closeMessage() { diagnostic = nil }

    private func showPictureError(_ error: LocalizedMessage, isSpoken: Bool) {
        messageBar.waiting = nil
        messageBar.next = .pictureError(isSpoken: isSpoken)
        diagnostic = error
    }

    // MARK: Pictures

    /// Another picture, or the same one again, is going to be shown.
    /// - Parameter opensByUser: Not for one that comes by itself: in a slideshow, after a change of the list, or when the tab is shown again.
    func pictureWillLoad(_ entry: ImageEntry?, opensByUser: Bool) {
        let isKnown = messageBar.waiting.map { !$0.isSpoken } ?? (messageBar.isErrorKnown || messageBar.isPictureError && !messageBar.isUnspoken)
        messageBar.waiting = nil
        let picture = entry.map { MessageBarState.Picture(id: $0.id, url: $0.url) }
        messageBar.isErrorKnown = isKnown && picture == messageBar.picture && !opensByUser
        if picture != messageBar.picture {
            messageBar.picture = picture
            if messageBar.isPictureError { diagnostic = nil }
        }
        messageBar.isPictureLoading = picture != nil
        if opensByUser { messageBar.leaving = diagnostic == nil ? nil : messageBar.id }
    }

    /// The current picture is shown, or cannot be shown because of `error`. A message that came after the user opened it stays.
    func pictureDidLoad(error: LocalizedMessage? = nil, opensByUser: Bool = false, isSlideshowAdvance: Bool = false) {
        let givesWay = diagnostic == nil || messageBar.isPictureError || messageBar.leaving == messageBar.id
        messageBar.leaving = nil
        messageBar.isPictureLoading = false
        guard let error else {
            messageBar.isErrorKnown = false
            if givesWay, diagnostic != nil { diagnostic = nil }
            return
        }
        // Nobody asked for the picture of a slideshow. An error that is there already is not said again.
        let isKnown = messageBar.isErrorKnown || messageBar.isPictureError && !messageBar.isUnspoken
        let isSpoken = !isSlideshowAdvance && (opensByUser || !isKnown)
        if givesWay { showPictureError(error, isSpoken: isSpoken) } else { messageBar.waiting = (error, isSpoken) }
    }

    /// The same picture has another name now.
    func pictureWasRenamed(to entry: ImageEntry) { messageBar.picture = .init(id: entry.id, url: entry.url) }

    /// A file action stopped the decoding of the current picture and then failed. Without this the picture before it would stay, and
    /// an animated one would stand still.
    func resumePicture() {
        let isAnimated = isPictureOfCurrentItem && (currentInfo?.frameCount ?? 1) > 1
        guard messageBar.isPictureLoading || isAnimated, let entry = session.currentEntry else { return }
        scheduleDecode(url: entry.url, isSlideshowAdvance: false, keepsMessage: true, isNewImage: false)
    }

    // MARK: VoiceOver (T139, FR-027 (b))

    /// Says the message, unless another one takes its place at once. A hidden tab says it when it is shown.
    func speakMessageSoon() {
        guard messageBar.isUnspoken else { return }
        let id = messageBar.id
        Task { [weak self] in
            guard let self, messageBar.id == id, messageBar.isUnspoken, !isTabHidden, let diagnostic else { return }
            messageBar.isUnspoken = false
            if messageBar.settingsError == id, !context.settings.takeLoadErrorAnnouncement() { return }
            gallery.announce(LogRedactor.sanitize(diagnostic.spokenText(in: settings.locale)), .high)
        }
    }
}

// MARK: Views (T142, FR-027 (c)–(e))

/// The text of the message bar with the button that closes it.
struct MessageBarView: View {
    let text: String
    let closeTitle: String
    /// Over the picture, on a background of its own, while the toolbar is hidden.
    let floats: Bool
    let onFocus: @MainActor (Bool) -> Void
    let close: @MainActor () -> Void
    @FocusState private var isButtonFocused: Bool
    /// Not at once: a window that opens with a message would give the focus to the button, and `Space` would close the message.
    @State private var takesFocus = false

    static let maxTextHeight: CGFloat = 120
    /// Beside it the pointer reaches the picture.
    static let maxFloatingWidth: CGFloat = 480
    /// At least 4.5:1 on the bar in both appearances. The red of the system has 3.2:1 in the light one (research R18).
    static let textColor = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 1, green: 0.62, blue: 0.59, alpha: 1)
            : NSColor(srgbRed: 0.66, green: 0.04, blue: 0.06, alpha: 1)
    })

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            AtMost(height: Self.maxTextHeight) {
                ScrollView { Text(text).frame(maxWidth: .infinity, alignment: .leading) }
                    .scrollBounceBehavior(.basedOnSize)
            }
            Button(action: close) {
                Image(systemName: "xmark").font(.caption.weight(.bold)).frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tooltip(closeTitle)
            .accessibilityLabel(closeTitle)
            .focusable(takesFocus)
            .focused($isButtonFocused)
            .onKeyPress(keys: [.space, .return], phases: .down) { _ in
                close()
                return .handled
            }
        }
        .foregroundStyle(Self.textColor)
        .padding(6)
        .background(Color.red.opacity(0.08))
        .background(floats ? Color(nsColor: .windowBackgroundColor) : .clear)
        .frame(maxWidth: floats ? Self.maxFloatingWidth : .infinity)
        .onChange(of: isButtonFocused) { _, isFocused in onFocus(isFocused) }
        .task { takesFocus = true }
        .onDisappear { onFocus(false) }
    }
}

/// As high as its content, but no higher than `height`.
private struct AtMost: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: size.width, height: min(size.height, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

extension MessageBarView {
    init(model: MacViewerModel, text: String, floats: Bool) {
        self.init(text: LogRedactor.sanitize(text), closeTitle: model.localized("message.close"), floats: floats,
                  onFocus: { if model.isMessageButtonFocused != $0 { model.isMessageButtonFocused = $0 } }, close: { model.closeMessage() })
    }
}

/// What lies over the canvas at its top right corner, below each other, so that nothing covers another one.
struct CanvasOverlayColumn: View {
    @ObservedObject var model: MacViewerModel
    /// The toolbar, which holds the message otherwise, is hidden.
    let showsMessage: Bool
    /// Reports the frames of `message` and `status` (layout tests).
    var onFrame: (@MainActor (String, CGRect) -> Void)?

    private nonisolated static let space = "canvasOverlayColumn"

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if showsMessage, let message = model.diagnosticMessage {
                MessageBarView(model: model, text: message, floats: true)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { onFrame?("message", $0) }
                    .padding(.top, 12)  // the pointer shows the toolbar there
                    .padding(.horizontal, 10)
            }
            CanvasStatusColumn(model: model)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { onFrame?("status", $0) }
        }
        .coordinateSpace(.named(Self.space))
    }
}
