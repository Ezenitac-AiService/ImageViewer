import AppKit
import ImageViewerCore
import SwiftUI

/// Marks places on the image (`019` FR-014, contract C8). It takes the mouse only over the marks. The wheel, a pinch,
/// and the context menu always go on to the image.
class ImageMarksView: NSView {
    /// The view that shows the image.
    lazy var viewBelow: () -> NSView? = { [weak self] in Self.canvas(in: self?.window?.contentView) }

    /// What is marked, `0…1` from the top left corner of the image.
    private(set) var marks: [NormalizedQuad] = []
    fileprivate var elements: [MarkElement] = []
    fileprivate var imageSize = CGSize.zero
    fileprivate var transform = ViewTransform()
    fileprivate var markCursor: NSCursor { .arrow }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    fileprivate func place(_ marks: [NormalizedQuad], imageSize: CGSize, transform: ViewTransform) {
        if marks != self.marks || transform != self.transform || imageSize != self.imageSize { window?.invalidateCursorRects(for: self) }
        (self.marks, self.imageSize, self.transform) = (marks, imageSize, transform)
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    // MARK: Places

    fileprivate var backingScale: Double { Double(window?.backingScaleFactor ?? 1) }

    private func point(_ place: CGPoint) -> CGPoint {
        ViewportGeometry.viewPoint(place, imageSize: imageSize, viewportSize: bounds.size, transform: transform, backingScaleFactor: backingScale)
    }

    fileprivate func path(_ corners: [CGPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        for (index, corner) in corners.map(point).enumerated() { if index == 0 { path.move(to: corner) } else { path.line(to: corner) } }
        path.close()
        return path
    }

    func outline(_ index: Int) -> NSBezierPath { path(marks[index].corners) }

    /// The mark at a point of this view, with a little around it, so that a small one is easy to hit.
    fileprivate func mark(at location: CGPoint) -> Int? {
        marks.indices.first { outline($0).bounds.insetBy(dx: -3, dy: -3).contains(location) }
    }

    // MARK: Mouse

    override func hitTest(_ point: NSPoint) -> NSView? {
        // `point` is in the coordinates of the view around this one.
        super.hitTest(point) != nil && mark(at: convert(point, from: superview)) != nil ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    override func resetCursorRects() {
        for index in marks.indices {
            let area = outline(index).bounds.intersection(bounds)
            if !area.isEmpty { addCursorRect(area, cursor: markCursor) }
        }
    }

    // MARK: What belongs to the image

    override func scrollWheel(with event: NSEvent) { viewBelow()?.scrollWheel(with: event) }
    override func magnify(with event: NSEvent) { viewBelow()?.magnify(with: event) }
    override func rightMouseDown(with event: NSEvent) { viewBelow()?.rightMouseDown(with: event) }
    override func rightMouseDragged(with event: NSEvent) { viewBelow()?.rightMouseDragged(with: event) }
    override func rightMouseUp(with event: NSEvent) { viewBelow()?.rightMouseUp(with: event) }

    private static func canvas(in view: NSView?) -> NSView? {
        guard let view else { return nil }
        if view is CanvasHostNSView { return view }
        return view.subviews.lazy.compactMap(canvas).first
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { elements }

    /// One mark at its place on the screen, also after the window or the image moved.
    fileprivate final class MarkElement: NSAccessibilityElement {
        private weak var view: ImageMarksView?
        private let index: Int
        private let press: (@MainActor @Sendable () -> Void)?

        init(view: ImageMarksView, index: Int, role: NSAccessibility.Role, label: String? = nil, value: String, press: (@MainActor @Sendable () -> Void)? = nil) {
            (self.view, self.index, self.press) = (view, index, press)
            super.init()
            setAccessibilityRole(role)
            if let label { setAccessibilityLabel(label) }
            setAccessibilityValue(value)
            setAccessibilityParent(view)
            setAccessibilityEnabled(true)  // otherwise VoiceOver calls it dimmed
        }

        override func accessibilityFrame() -> NSRect {
            let (view, index) = (view, index)
            return MainActor.assumeIsolated {
                guard let view, let window = view.window, view.marks.indices.contains(index) else { return .zero }
                return window.convertToScreen(view.convert(view.outline(index).bounds, to: nil))
            }
        }

        override func accessibilityPerformPress() -> Bool {
            guard let press else { return false }
            MainActor.assumeIsolated { press() }
            return true
        }
    }
}

/// Recognized text, which the user selects by dragging.
final class RecognitionOverlayView: ImageMarksView {
    /// `nil` when a click cleared the selection.
    var onSelect: (ImageViewerCore.TextSelection?) -> Void = { _ in }

    private var text = RecognizedText(lines: [])
    private var selection: ImageViewerCore.TextSelection?
    private var dragStart: TextPosition?
    private var didDrag = false
    override fileprivate var markCursor: NSCursor { .iBeam }

    func show(text: RecognizedText, selection: ImageViewerCore.TextSelection?, imageSize: CGSize, transform: ViewTransform) {
        if text != self.text {
            self.text = text
            elements = text.lines.indices.map { MarkElement(view: self, index: $0, role: .staticText, value: text.lines[$0].text) }
        }
        self.selection = selection
        place(text.lines.map(\.box), imageSize: imageSize, transform: transform)
    }

    private func position(at location: CGPoint) -> TextPosition? {
        ViewportGeometry.imagePoint(location, imageSize: imageSize, viewportSize: bounds.size, transform: transform, backingScaleFactor: backingScale)
            .flatMap(text.position(at:))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
        NSColor.controlAccentColor.withAlphaComponent(0.7).setStroke()
        for index in marks.indices {
            let outline = outline(index)
            guard outline.bounds.intersects(dirtyRect) else { continue }
            outline.fill()
            outline.lineWidth = 1
            outline.stroke()
        }
        NSColor.controlAccentColor.withAlphaComponent(0.42).setFill()
        for part in selection?.ranges(in: text) ?? [] {
            let boxes = text.lines[part.line].characterBoxes
            let (first, last) = (boxes[part.characters.lowerBound], boxes[part.characters.upperBound - 1])
            path([first.topLeft, last.topRight, last.bottomRight, first.bottomLeft]).fill()
        }
    }

    override func mouseDown(with event: NSEvent) { dragStart = position(at: convert(event.locationInWindow, from: nil)) }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart, let focus = position(at: convert(event.locationInWindow, from: nil)) else { return }
        onSelect(ImageViewerCore.TextSelection(anchor: dragStart, focus: focus))
        didDrag = true
    }

    override func mouseUp(with event: NSEvent) {
        if !didDrag { onSelect(nil) }
        (dragStart, didDrag) = (nil, false)
    }
}

/// Found QR codes, of which the user chooses one by clicking (`019` FR-016).
final class CodeOverlayView: ImageMarksView {
    var onChoose: (Int) -> Void = { _ in }

    private var codes: [RecognizedCode] = []
    private var names: [String] = []
    private var chosen = 0
    override fileprivate var markCursor: NSCursor { .pointingHand }

    /// `names` are what VoiceOver calls the codes.
    func show(codes: [RecognizedCode], chosen: Int, names: [String], imageSize: CGSize, transform: ViewTransform) {
        if codes != self.codes || names != self.names {
            (self.codes, self.names) = (codes, names)
            elements = zip(codes, names).enumerated().map { index, code in
                MarkElement(view: self, index: index, role: .button, label: code.1, value: code.0.displayContent) { [weak self] in self?.onChoose(index) }
            }
        }
        self.chosen = chosen
        place(codes.map(\.box), imageSize: imageSize, transform: transform)
    }

    override func draw(_ dirtyRect: NSRect) {
        for index in marks.indices {
            let outline = outline(index)
            let isChosen = index == chosen
            guard outline.bounds.insetBy(dx: -4, dy: -4).intersects(dirtyRect) else { continue }
            NSColor.controlAccentColor.withAlphaComponent(isChosen ? 0.25 : 0.1).setFill()
            NSColor.controlAccentColor.withAlphaComponent(isChosen ? 1 : 0.7).setStroke()
            outline.fill()
            outline.lineWidth = isChosen ? 4 : 2
            outline.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        if let index = mark(at: convert(event.locationInWindow, from: nil)) { onChoose(index) }
    }
}

struct RecognitionOverlay: NSViewRepresentable {
    let text: RecognizedText
    let selection: ImageViewerCore.TextSelection?
    let imageSize: CGSize
    let transform: ViewTransform
    let onSelect: (ImageViewerCore.TextSelection?) -> Void

    func makeNSView(context: Context) -> RecognitionOverlayView { RecognitionOverlayView(frame: .zero) }

    func updateNSView(_ view: RecognitionOverlayView, context: Context) {
        view.onSelect = onSelect
        view.show(text: text, selection: selection, imageSize: imageSize, transform: transform)
    }
}

struct CodeOverlay: NSViewRepresentable {
    let codes: [RecognizedCode]
    let chosen: Int
    let names: [String]
    let imageSize: CGSize
    let transform: ViewTransform
    let onChoose: (Int) -> Void

    func makeNSView(context: Context) -> CodeOverlayView { CodeOverlayView(frame: .zero) }

    func updateNSView(_ view: CodeOverlayView, context: Context) {
        view.onChoose = onChoose
        view.show(codes: codes, chosen: chosen, names: names, imageSize: imageSize, transform: transform)
    }
}

/// Copy and Close for a visible text.
struct RecognitionResultBar: View {
    let title: String
    /// Says that a very long text was shortened.
    let note: String?
    let copyTitle: String
    let closeTitle: String
    let copy: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout)
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            Button(copyTitle, action: copy)
            Button(closeTitle, action: close)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .contain)
    }
}

/// Everything about a recognition that lies over the image.
struct RecognitionLayer: View {
    @ObservedObject var model: MacViewerModel

    var body: some View {
        if let text = model.recognizedText, let frame = model.currentSurface {
            RecognitionOverlay(
                text: text, selection: model.recognitionSelection,
                imageSize: CGSize(width: frame.metadata.pixelWidth, height: frame.metadata.pixelHeight), transform: model.session.transform,
                onSelect: { model.recognitionSelection = $0 }
            )
            bottom {
                RecognitionResultBar(
                    title: String(format: model.localized("recognition.found"), text.lines.count),
                    note: text.isShortened ? model.localized("recognition.shortened") : nil,
                    copyTitle: model.localized(model.recognitionSelection?.isEmpty == false ? "recognition.copySelection" : "recognition.copy"),
                    closeTitle: model.localized("recognition.close"),
                    copy: { Task { await model.copyRecognizedText() } }, close: { model.endRecognition() }
                )
            }
        } else if let code = model.chosenCode, let frame = model.currentSurface {
            let codes = model.recognizedCodes
            let index = model.chosenCodeIndex
            CodeOverlay(
                codes: codes, chosen: index, names: codes.indices.map { String(format: model.localized("qr.codeName"), $0 + 1) },
                imageSize: CGSize(width: frame.metadata.pixelWidth, height: frame.metadata.pixelHeight), transform: model.session.transform,
                onChoose: model.chooseCode
            )
            bottom {
                CodeCard(
                    content: code.displayContent, position: "\(index + 1) / \(codes.count)", canOpen: model.canOpenChosenCode, canStep: codes.count > 1,
                    text: model.localized, step: { model.chooseCode((index + $0 + codes.count) % codes.count) },
                    copy: { Task { await model.copyRecognized() } }, open: model.askToOpenChosenCode, close: { model.endRecognition() }
                )
            }
        } else if let notice = model.recognitionNotice {
            bottom { ArchiveOpeningNotice(text: notice, cancelTitle: model.localized("batch.cancel")) { model.endRecognition() } }
        }
    }

    private func bottom(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(.bottom, model.archiveOpeningNotice == nil ? 72 : 120)  // above the brief notices and an archive that opens
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}
