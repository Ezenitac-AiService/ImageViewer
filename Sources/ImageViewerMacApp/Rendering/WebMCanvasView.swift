import AppKit
import CoreVideo
import ImageViewerCore
import QuartzCore
import SwiftUI

/// `NSViewRepresentable` wrapping a Metal-backed WebM canvas with `018` right-drag gestures,
/// modal input suppression, hover callbacks, and dynamic HDR/SDR clamping (`022`, `C3`, `C4`).
public struct WebMCanvasView: NSViewRepresentable {
    public let colorBuffer: CVPixelBuffer?
    public let alphaBuffer: CVPixelBuffer?
    public let frameSequence: UInt64
    public let isHDR: Bool
    public let presentationAspectSize: CGSize
    public let hdrDisplayEnabled: Bool
    public let displaySupportsHDR: Bool
    public let mouseOptions: CanvasMouseOptions
    public let isPointerInputSuppressed: Bool
    public let onHoverChanged: @MainActor (Bool) -> Void
    public let onGestureCommand: @MainActor (GalleryCommand) -> Void
    public let onGestureHint: @MainActor (DragDirection?) -> Void

    public init(
        colorBuffer: CVPixelBuffer?,
        alphaBuffer: CVPixelBuffer?,
        frameSequence: UInt64,
        isHDR: Bool = false,
        presentationAspectSize: CGSize = .zero,
        hdrDisplayEnabled: Bool = true,
        displaySupportsHDR: Bool = false,
        mouseOptions: CanvasMouseOptions = CanvasMouseOptions(),
        isPointerInputSuppressed: Bool = false,
        onHoverChanged: @escaping @MainActor (Bool) -> Void = { _ in },
        onGestureCommand: @escaping @MainActor (GalleryCommand) -> Void = { _ in },
        onGestureHint: @escaping @MainActor (DragDirection?) -> Void = { _ in }
    ) {
        self.colorBuffer = colorBuffer
        self.alphaBuffer = alphaBuffer
        self.frameSequence = frameSequence
        self.isHDR = isHDR
        self.presentationAspectSize = presentationAspectSize
        self.hdrDisplayEnabled = hdrDisplayEnabled
        self.displaySupportsHDR = displaySupportsHDR
        self.mouseOptions = mouseOptions
        self.isPointerInputSuppressed = isPointerInputSuppressed
        self.onHoverChanged = onHoverChanged
        self.onGestureCommand = onGestureCommand
        self.onGestureHint = onGestureHint
    }

    public func makeNSView(context: Context) -> WebMCanvasNSView {
        let view = WebMCanvasNSView()
        update(view)
        return view
    }

    public func updateNSView(_ nsView: WebMCanvasNSView, context: Context) {
        update(nsView)
    }

    private func update(_ view: WebMCanvasNSView) {
        view.mouseOptions = mouseOptions
        view.onHoverChanged = onHoverChanged
        view.onGestureCommand = onGestureCommand
        view.onGestureHint = onGestureHint
        view.isPointerInputSuppressed = isPointerInputSuppressed
        view.renderer?.hdrDisplayEnabled = hdrDisplayEnabled
        view.renderer?.displaySupportsHDR = displaySupportsHDR
        view.updateFrame(
            colorBuffer: colorBuffer,
            alphaBuffer: alphaBuffer,
            frameSequence: frameSequence,
            isHDR: isHDR,
            presentationAspectSize: presentationAspectSize
        )
    }

    public static func dismantleNSView(_ nsView: WebMCanvasNSView, coordinator: ()) {
        nsView.renderer?.releaseTextures()
    }
}

@MainActor
public final class WebMCanvasNSView: NSView {
    let renderer = WebMMetalRenderer()
    private let metalLayer = CAMetalLayer()
    private var trackingArea: NSTrackingArea?
    private var lastRenderedSequence: UInt64 = 0
    private var lastColorBuffer: CVPixelBuffer?
    private var lastAlphaBuffer: CVPixelBuffer?
    private var lastIsHDR: Bool = false
    private var lastAspect: CGSize = .zero

    public var mouseOptions = CanvasMouseOptions()
    public var onHoverChanged: (@MainActor (Bool) -> Void)?
    public var onGestureCommand: (@MainActor (GalleryCommand) -> Void)?
    public var onGestureHint: (@MainActor (DragDirection?) -> Void)?
    public var isPointerInputSuppressed = false {
        didSet { if isPointerInputSuppressed { abandonGesture() } }
    }

    private var recognizer = RightDragGestureRecognizer(isEnabled: false, viewMode: .single)
    private var pressEvent: NSEvent?
    private var isDragging = false

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = metalLayer
        renderer?.configure(layer: metalLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2.0
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        redrawIfNeeded()
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    public override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverChanged?(true)
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverChanged?(false)
    }

    public func updateFrame(
        colorBuffer: CVPixelBuffer?,
        alphaBuffer: CVPixelBuffer?,
        frameSequence: UInt64,
        isHDR: Bool,
        presentationAspectSize: CGSize
    ) {
        let needsRedraw = frameSequence != lastRenderedSequence
            || isHDR != lastIsHDR
            || presentationAspectSize != lastAspect
        lastColorBuffer = colorBuffer
        lastAlphaBuffer = alphaBuffer
        lastRenderedSequence = frameSequence
        lastIsHDR = isHDR
        lastAspect = presentationAspectSize
        if needsRedraw {
            redrawIfNeeded()
        } else {
            renderer?.applyDynamicRange(to: metalLayer)
        }
    }

    private func redrawIfNeeded() {
        guard let colorBuffer = lastColorBuffer else {
            renderer?.applyDynamicRange(to: metalLayer)
            return
        }
        renderer?.render(
            colorBuffer: colorBuffer,
            alphaBuffer: lastAlphaBuffer,
            isHDR: lastIsHDR,
            presentationAspectSize: lastAspect,
            to: metalLayer
        )
    }

    var takesRightClick: Bool { mouseOptions.rightDragGesturesEnabled && !isPointerInputSuppressed }

    public override func rightMouseDown(with event: NSEvent) {
        guard takesRightClick else { return super.rightMouseDown(with: event) }
        pressEvent = event
        isDragging = false
        recognizer = RightDragGestureRecognizer(isEnabled: true, viewMode: .single)
        recognizer.begin(at: convert(event.locationInWindow, from: nil))
    }

    public override func rightMouseDragged(with event: NSEvent) {
        guard let pressEvent else { return super.rightMouseDragged(with: event) }
        let (start, now) = (pressEvent.locationInWindow, event.locationInWindow)
        if hypot(now.x - start.x, now.y - start.y) >= PointerPressClassifier.dragThreshold { isDragging = true }
        if isDragging, case .pending(let direction) = recognizer.update(to: convert(now, from: nil)) {
            onGestureHint?(direction)
        }
    }

    public override func rightMouseUp(with event: NSEvent) {
        guard pressEvent != nil else { return super.rightMouseUp(with: event) }
        pressEvent = nil
        let gesture = recognizer.end(at: convert(event.locationInWindow, from: nil))
        guard isDragging else { return }
        onGestureHint?(nil)
        if case .committed(let command) = gesture { onGestureCommand?(command) }
    }

    private func abandonGesture() {
        guard pressEvent != nil else { return }
        pressEvent = nil
        recognizer.cancel()
        onGestureHint?(nil)
    }
}
