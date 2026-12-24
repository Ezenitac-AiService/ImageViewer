import AppKit
import ImageViewerCore
import SwiftUI

/// Marks recognized text on the image and lets the user select it (`019` FR-014, contract C8). It takes the mouse only
/// over the text. The wheel, a pinch, and the context menu always go on to the image.
final class RecognitionOverlayView: NSView {
    /// `nil` when a click cleared the selection.
    var onSelect: (ImageViewerCore.TextSelection?) -> Void = { _ in }
    /// The view that shows the image.
    lazy var viewBelow: () -> NSView? = { [weak self] in Self.canvas(in: self?.window?.contentView) }

    private var text = RecognizedText(lines: [])
    private var selection: ImageViewerCore.TextSelection?
    private var imageSize = CGSize.zero
    private var transform = ViewTransform()
    private var dragStart: TextPosition?
    private var lineElements: [LineElement] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    func show(text: RecognizedText, selection: ImageViewerCore.TextSelection?, imageSize: CGSize, transform: ViewTransform) {
        if text != self.text || lineElements.count != text.lines.count {
            self.text = text
            lineElements = text.lines.indices.map { LineElement(view: self, line: $0, text: text.lines[$0].text) }
            window?.invalidateCursorRects(for: self)
        }
        if transform != self.transform || imageSize != self.imageSize { window?.invalidateCursorRects(for: self) }
        (self.selection, self.imageSize, self.transform) = (selection, imageSize, transform)
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    // MARK: Places

    private var backingScale: Double { Double(window?.backingScaleFactor ?? 1) }

    private func point(_ place: CGPoint) -> CGPoint {
        ViewportGeometry.viewPoint(place, imageSize: imageSize, viewportSize: bounds.size, transform: transform, backingScaleFactor: backingScale)
    }

    private func path(_ corners: [CGPoint]) -> NSBezierPath {
        let path = NSBezierPath()
        for (index, corner) in corners.map(point).enumerated() { if index == 0 { path.move(to: corner) } else { path.line(to: corner) } }
        path.close()
        return path
    }

    func outline(ofLine index: Int) -> NSBezierPath { path(text.lines[index].box.corners) }

    private func position(at location: CGPoint) -> TextPosition? {
        ViewportGeometry.imagePoint(location, imageSize: imageSize, viewportSize: bounds.size, transform: transform, backingScaleFactor: backingScale)
            .flatMap(text.position(at:))
    }

    private func isOverText(_ location: CGPoint) -> Bool {
        text.lines.indices.contains { index in
            // A little around the line, so that small text is easy to hit.
            outline(ofLine: index).bounds.insetBy(dx: -3, dy: -3).contains(location)
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.16).setFill()
        NSColor.controlAccentColor.withAlphaComponent(0.7).setStroke()
        for index in text.lines.indices {
            let outline = outline(ofLine: index)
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

    // MARK: Selecting

    override func hitTest(_ point: NSPoint) -> NSView? {
        // `point` is in the coordinates of the view around this one.
        super.hitTest(point) != nil && isOverText(convert(point, from: superview)) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    override func resetCursorRects() {
        for index in text.lines.indices {
            let area = outline(ofLine: index).bounds.intersection(bounds)
            if !area.isEmpty { addCursorRect(area, cursor: .iBeam) }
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
    private var didDrag = false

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
    override func accessibilityChildren() -> [Any]? { lineElements }

    /// One line of text at its place on the screen, also after the window or the image moved.
    private final class LineElement: NSAccessibilityElement {
        private weak var view: RecognitionOverlayView?
        private let line: Int

        init(view: RecognitionOverlayView, line: Int, text: String) {
            self.view = view
            self.line = line
            super.init()
            setAccessibilityRole(.staticText)
            setAccessibilityValue(text)
            setAccessibilityParent(view)
        }

        override func accessibilityFrame() -> NSRect {
            let (view, line) = (view, line)
            return MainActor.assumeIsolated {
                guard let view, let window = view.window, view.text.lines.indices.contains(line) else { return .zero }
                return window.convertToScreen(view.convert(view.outline(ofLine: line).bounds, to: nil))
            }
        }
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

/// Copy and Close for a visible result.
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
