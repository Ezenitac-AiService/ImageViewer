import AppKit
import CoreGraphics
import Foundation
import IOSurface
import ImageViewerCore
import MetalKit
import SwiftUI

/// AppKit/Metal/CoreAnimation-backed image canvas handling pinch zoom, drag/scroll pan,
/// Mos-safe wheel navigation (`WheelNavigationDebouncer`), view-only 90° rotation,
/// double-click / `F` fullscreen, `CALayer` slideshow transitions, and hardware-native
/// Metal linear-light mipmap / `MPSImageLanczosScale` rendering with safe `CALayer`
/// fallback (`FR-001`, `FR-002`, `FR-010`, `FR-014`, `FR-016`, `T040`).
public struct ImageCanvasView: NSViewRepresentable {
    public let image: CGImage?
    public let surfaceFrame: IsolatedDecodedFrame?
    public let transform: ViewTransform
    public let transitionTrigger: Int
    public let activeTransitionEffect: SlideshowTransitionEffect
    public let transitionDuration: Double
    public let hdrDisplayEnabled: Bool
    public let onMagnify: @MainActor (Double) -> Void
    public let onPanDelta: @MainActor (CGPoint) -> Void
    public let onWheelNavigate: @MainActor (WheelNavigationAction) -> Void
    public let onDoubleClick: @MainActor () -> Void
    /// `018` hold-to-zoom: button and the pan that anchors the held view at the press point.
    public let onHoldBegin: @MainActor (PointerButton, CGPoint) -> Void
    public let onHoldEnd: @MainActor () -> Void
    /// Overlay or text focus: pointer presses pass through unclassified (contract C1).
    public let isPointerInputSuppressed: Bool
    /// `018` US3 mouse options (FR-009–FR-012).
    public let mouseOptions: CanvasMouseOptions
    public let onGestureCommand: @MainActor (GalleryCommand) -> Void
    public let onGestureHint: @MainActor (DragDirection?) -> Void
    public let onWheelZoom: @MainActor (Double, CGPoint) -> Void
    public let onEdgeClick: @MainActor (EdgeClickAction) -> Void
    public let contextMenuProvider: @MainActor () -> NSMenu?

    public init(
        image: CGImage?,
        surfaceFrame: IsolatedDecodedFrame? = nil,
        transform: ViewTransform,
        transitionTrigger: Int = 0,
        activeTransitionEffect: SlideshowTransitionEffect = .none,
        transitionDuration: Double = 0.6,
        hdrDisplayEnabled: Bool = true,
        onMagnify: @escaping @MainActor (Double) -> Void = { _ in },
        onPanDelta: @escaping @MainActor (CGPoint) -> Void = { _ in },
        onWheelNavigate: @escaping @MainActor (WheelNavigationAction) -> Void = { _ in },
        onDoubleClick: @escaping @MainActor () -> Void = {},
        onHoldBegin: @escaping @MainActor (PointerButton, CGPoint) -> Void = { _, _ in },
        onHoldEnd: @escaping @MainActor () -> Void = {},
        isPointerInputSuppressed: Bool = false,
        mouseOptions: CanvasMouseOptions = CanvasMouseOptions(),
        onGestureCommand: @escaping @MainActor (GalleryCommand) -> Void = { _ in },
        onGestureHint: @escaping @MainActor (DragDirection?) -> Void = { _ in },
        onWheelZoom: @escaping @MainActor (Double, CGPoint) -> Void = { _, _ in },
        onEdgeClick: @escaping @MainActor (EdgeClickAction) -> Void = { _ in },
        contextMenuProvider: @escaping @MainActor () -> NSMenu? = { nil }
    ) {
        self.image = image
        self.surfaceFrame = surfaceFrame
        self.transform = transform
        self.transitionTrigger = transitionTrigger
        self.activeTransitionEffect = activeTransitionEffect
        self.transitionDuration = transitionDuration
        self.hdrDisplayEnabled = hdrDisplayEnabled
        self.onMagnify = onMagnify
        self.onPanDelta = onPanDelta
        self.onWheelNavigate = onWheelNavigate
        self.onDoubleClick = onDoubleClick
        self.onHoldBegin = onHoldBegin
        self.onHoldEnd = onHoldEnd
        self.isPointerInputSuppressed = isPointerInputSuppressed
        self.mouseOptions = mouseOptions
        self.onGestureCommand = onGestureCommand
        self.onGestureHint = onGestureHint
        self.onWheelZoom = onWheelZoom
        self.onEdgeClick = onEdgeClick
        self.contextMenuProvider = contextMenuProvider
    }

    public func makeNSView(context: Context) -> CanvasHostNSView {
        let view = CanvasHostNSView()
        view.onMagnify = onMagnify
        view.onPanDelta = onPanDelta
        view.onWheelNavigate = onWheelNavigate
        view.onDoubleClick = onDoubleClick
        view.onHoldBegin = onHoldBegin
        view.onHoldEnd = onHoldEnd
        view.isPointerInputSuppressed = isPointerInputSuppressed
        view.mouseOptions = mouseOptions
        view.onGestureCommand = onGestureCommand
        view.onGestureHint = onGestureHint
        view.onWheelZoom = onWheelZoom
        view.onEdgeClick = onEdgeClick
        view.contextMenuProvider = contextMenuProvider
        return view
    }

    public func updateNSView(_ nsView: CanvasHostNSView, context: Context) {
        nsView.onMagnify = onMagnify
        nsView.onPanDelta = onPanDelta
        nsView.onWheelNavigate = onWheelNavigate
        nsView.onDoubleClick = onDoubleClick
        nsView.onHoldBegin = onHoldBegin
        nsView.onHoldEnd = onHoldEnd
        nsView.isPointerInputSuppressed = isPointerInputSuppressed
        nsView.mouseOptions = mouseOptions
        nsView.onGestureCommand = onGestureCommand
        nsView.onGestureHint = onGestureHint
        nsView.onWheelZoom = onWheelZoom
        nsView.onEdgeClick = onEdgeClick
        nsView.contextMenuProvider = contextMenuProvider
        nsView.reportsPicture = context.environment.wasOpenedByMacOS
        nsView.display(
            image: image,
            surfaceFrame: surfaceFrame,
            transform: transform,
            transitionTrigger: transitionTrigger,
            transitionEffect: activeTransitionEffect,
            transitionDuration: transitionDuration,
            hdrDisplayEnabled: hdrDisplayEnabled
        )
    }
}

/// `018` US3 canvas mouse options, mirrored from `AppSettings` (all off/unchanged by default).
public struct CanvasMouseOptions: Equatable, Sendable {
    public var rightDragGesturesEnabled: Bool
    public var wheelMode: WheelMode
    public var wheelSensitivity: Int
    public var edgeClickNavigationEnabled: Bool
    /// `020` reading direction for RTL-aware edge clicks and horizontal wheel routing.
    public var readingDirection: ReadingDirection

    public init(
        rightDragGesturesEnabled: Bool = false,
        wheelMode: WheelMode = .navigate,
        wheelSensitivity: Int = AppSettings.defaultWheelSensitivity,
        edgeClickNavigationEnabled: Bool = false,
        readingDirection: ReadingDirection = .leftToRight
    ) {
        self.rightDragGesturesEnabled = rightDragGesturesEnabled
        self.wheelMode = wheelMode
        self.wheelSensitivity = wheelSensitivity
        self.edgeClickNavigationEnabled = edgeClickNavigationEnabled
        self.readingDirection = readingDirection
    }

    public init(settings: AppSettings) {
        self.init(
            rightDragGesturesEnabled: settings.rightDragGesturesEnabled,
            wheelMode: settings.wheelMode,
            wheelSensitivity: settings.wheelSensitivity,
            edgeClickNavigationEnabled: settings.edgeClickNavigationEnabled,
            readingDirection: settings.readingDirection
        )
    }
}

/// Layer-backed `NSView` preferring `MTKView` + `MetalImageRenderer` (linear-light sRGB
/// mipmapping + `MPSImageLanczosScale`, on-demand `isPaused = true`) and falling back
/// cleanly to a `CALayer` (`.trilinear` minification, `.linear` magnification) when
/// Metal/MPS is unavailable (e.g., headless CI VMs).
@MainActor
public final class CanvasHostNSView: NSView {
    private let metalRenderer: MetalImageRenderer?
    private let metalView: MTKView?
    private let imageLayer = CALayer()
    private var wheelDebouncer = WheelNavigationDebouncer()
    private var lastImageRef: CGImage?
    private var lastTransform: ViewTransform = ViewTransform()
    private var lastTransitionTrigger: Int = 0
    private var isZoomedIn: Bool = false

    public var isUsingMetal: Bool { metalRenderer != nil && metalView != nil }

    public var onMagnify: (@MainActor (Double) -> Void)?
    public var onPanDelta: (@MainActor (CGPoint) -> Void)?
    public var onWheelNavigate: (@MainActor (WheelNavigationAction) -> Void)?
    public var onDoubleClick: (@MainActor () -> Void)?
    public var onHoldBegin: (@MainActor (PointerButton, CGPoint) -> Void)?
    public var onHoldEnd: (@MainActor () -> Void)?
    public var isPointerInputSuppressed: Bool = false {
        didSet { if isPointerInputSuppressed { abandonPress() } }
    }

    // `018` press classification (contract C1, research R6).
    private var pressClassifier = PointerPressClassifier()
    private var holdTimer: Task<Void, Never>?
    private var pressLocation: CGPoint = .zero
    var pressClock: MonotonicClock = SystemMonotonicClock()
    public var onGestureCommand: (@MainActor (GalleryCommand) -> Void)?
    public var onGestureHint: (@MainActor (DragDirection?) -> Void)?
    public var onWheelZoom: (@MainActor (Double, CGPoint) -> Void)?
    public var onEdgeClick: (@MainActor (EdgeClickAction) -> Void)?
    public var contextMenuProvider: (@MainActor () -> NSMenu?)?
    public var mouseOptions = CanvasMouseOptions() {
        didSet {
            if mouseOptions.wheelMode != wheelRouter.mode || mouseOptions.wheelSensitivity != wheelRouter.sensitivity {
                wheelRouter = WheelInputRouter(mode: mouseOptions.wheelMode, sensitivity: mouseOptions.wheelSensitivity)
            }
        }
    }
    private var gestureRecognizer = RightDragGestureRecognizer(isEnabled: false, viewMode: .single)
    private var wheelRouter = WheelInputRouter(mode: .navigate, sensitivity: AppSettings.defaultWheelSensitivity)
    /// Number of context menus opened (test observation, contract C2 / SC-006).
    private(set) var contextMenuOpenCount = 0
    /// Context-menu presentation boundary (tests replace the modal pop-up).
    var presentContextMenu: @MainActor (NSMenu, NSEvent, NSView) -> Void = { menu, event, view in
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }
    private var lastContentSize: CGSize = .zero
    /// `019` T164: a picture drawn from now on gets the entry in the log of the system.
    var reportsPicture = false {
        didSet {
            guard reportsPicture != oldValue else { return }
            metalRenderer?.pictureWasDrawn = nil
            if reportsPicture { metalRenderer?.pictureWasDrawn = { FirstPictureLog.shared.pictureWasDrawn() } }
        }
    }

    public override init(frame frameRect: NSRect) {
        self.metalRenderer = MetalImageRenderer.makeSystemDefault()
        if let renderer = self.metalRenderer {
            let mtk = OnDemandMetalView(frame: frameRect, device: renderer.device)
            MetalImageRenderer.configure(mtkView: mtk, device: renderer.device)
            mtk.delegate = renderer
            self.metalView = mtk
        } else {
            self.metalView = nil
        }

        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        if let mtk = metalView {
            mtk.autoresizingMask = [.width, .height]
            mtk.frame = bounds
            addSubview(mtk)
        } else {
            imageLayer.backgroundColor = NSColor.windowBackgroundColor.cgColor
            imageLayer.contentsGravity = .resizeAspect
            // Minification uses GPU trilinear mipmaps; magnification stays linear (`FR-014`).
            imageLayer.minificationFilter = .trilinear
            imageLayer.magnificationFilter = .linear
            layer?.addSublayer(imageLayer)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override var acceptsFirstResponder: Bool { true }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 1.0
        layer?.contentsScale = scale
        if let mtk = metalView {
            mtk.layer?.contentsScale = scale
            mtk.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            mtk.needsDisplay = true
        } else {
            imageLayer.contentsScale = scale
            applyFallbackLayerLayout()
        }
    }

    public override func layout() {
        super.layout()
        if let mtk = metalView {
            mtk.frame = bounds
            let scale = window?.backingScaleFactor ?? 1.0
            mtk.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            mtk.needsDisplay = true
        } else {
            applyFallbackLayerLayout()
        }
    }

    public override func magnify(with event: NSEvent) {
        let factor = 1.0 + Double(event.magnification)
        guard factor.isFinite, factor > 0 else { return }
        onMagnify?(factor)
    }

    public override func mouseDragged(with event: NSEvent) {
        if pressClassifier.activeButton == .left {
            handle(pressClassifier.move(location: convert(event.locationInWindow, from: nil), time: pressClock.now()))
        }
        // Zoomed-in panning is unchanged; a temporary hold never pans.
        guard isZoomedIn, !pressClassifier.isHolding else { return }
        onPanDelta?(CGPoint(x: event.deltaX, y: -event.deltaY))
    }

    public override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            abandonPress()
            onDoubleClick?()
            return
        }
        guard beginPress(.left, event: event) else {
            super.mouseDown(with: event)
            return
        }
    }

    public override func mouseUp(with event: NSEvent) {
        guard pressClassifier.activeButton == .left else {
            super.mouseUp(with: event)
            return
        }
        let output = pressClassifier.release(time: pressClock.now())
        holdTimer?.cancel()
        if output == .click(.left), event.clickCount <= 1,
           let edge = edgeAction(at: convert(event.locationInWindow, from: nil)) {
            onEdgeClick?(edge)
            return
        }
        handle(output)
    }

    /// Edge click in the outer 15% of the image rect, fit zoom only (contract C5).
    func edgeAction(at point: CGPoint) -> EdgeClickAction? {
        let fitted = ViewportGeometry.fittedSize(
            imageSize: lastContentSize, viewportSize: bounds.size, quarterTurns: lastTransform.quarterTurns,
            fitMode: lastTransform.fitMode, zoomScale: lastTransform.zoomScale,
            backingScaleFactor: Double(window?.backingScaleFactor ?? 1.0)
        )
        let rect = ViewportGeometry.centeredRect(contentSize: fitted, viewportSize: bounds.size, panOffset: lastTransform.panOffset)
        return EdgeClickZone.action(
            for: point, in: rect, isAtFit: lastTransform.fitMode == .fitToWindow,
            isEnabled: mouseOptions.edgeClickNavigationEnabled, viewMode: .single,
            readingDirection: mouseOptions.readingDirection
        )
    }

    public override func rightMouseDown(with event: NSEvent) {
        guard beginPress(.right, event: event) else {
            super.rightMouseDown(with: event)
            return
        }
        gestureRecognizer = RightDragGestureRecognizer(isEnabled: mouseOptions.rightDragGesturesEnabled, viewMode: .single)
        gestureRecognizer.begin(at: pressLocation)
    }

    public override func rightMouseDragged(with event: NSEvent) {
        guard pressClassifier.activeButton == .right else {
            super.rightMouseDragged(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        handle(pressClassifier.move(location: point, time: pressClock.now()))
        if pressClassifier.isDragging, gestureRecognizer.isEngaged,
           case .pending(let direction) = gestureRecognizer.update(to: point) {
            onGestureHint?(direction)
        }
    }

    public override func rightMouseUp(with event: NSEvent) {
        guard pressClassifier.activeButton == .right else {
            super.rightMouseUp(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let output = pressClassifier.release(time: pressClock.now())
        holdTimer?.cancel()
        let wasGesture = output == .dragEnd(.right) && gestureRecognizer.isEngaged
        let gesture = gestureRecognizer.end(at: point)
        onGestureHint?(nil)
        if wasGesture {
            // A committed or cancelled drag never opens the context menu (contract C2).
            if case .committed(let command) = gesture { onGestureCommand?(command) }
            return
        }
        if output == .click(.right) {
            // A clean right click still opens the context menu, gestures on or off (C1/C2).
            if let menu = contextMenuProvider?() ?? menu(for: event) {
                contextMenuOpenCount += 1
                presentContextMenu(menu, event, self)
            }
            return
        }
        handle(output)
    }

    /// Starts classifying a press. Returns `false` when input is suppressed (the event passes on).
    private func beginPress(_ button: PointerButton, event: NSEvent) -> Bool {
        guard !isPointerInputSuppressed else { return false }
        window?.makeFirstResponder(self)
        pressLocation = convert(event.locationInWindow, from: nil)
        _ = pressClassifier.press(button: button, location: pressLocation, time: pressClock.now())
        holdTimer?.cancel()
        holdTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: PointerPressClassifier.holdDelay)
            guard !Task.isCancelled, let self else { return }
            self.handle(self.pressClassifier.tick(time: self.pressClock.now()))
        }
        return true
    }

    private func abandonPress() {
        holdTimer?.cancel()
        let wasHolding = pressClassifier.isHolding
        pressClassifier.cancel()
        if gestureRecognizer.isEngaged {
            gestureRecognizer.cancel()
            onGestureHint?(nil)
        }
        if wasHolding { onHoldEnd?() }
    }

    private func handle(_ output: PointerPressEvent?) {
        switch output {
        case .beginHold(let button):
            onHoldBegin?(button, button == .left ? anchoredActualSizePan(at: pressLocation) : .zero)
        case .endHold:
            onHoldEnd?()
        case .click, .dragStart, .dragEnd, nil:
            break
        }
    }

    /// Manual scale after one wheel step, starting from the scale on screen (T089), and the pan that
    /// keeps the pixel under the pointer fixed.
    func wheelZoomTarget(factor: Double, anchor: CGPoint) -> (scale: Double, pan: CGPoint) {
        let backing = Double(window?.backingScaleFactor ?? 1.0)
        var target = lastTransform
        target.setZoom(factor * ViewportGeometry.equivalentManualScale(
            imageSize: lastContentSize, viewportSize: bounds.size, transform: lastTransform, backingScaleFactor: backing
        ))
        let pan = ViewportGeometry.anchoredPan(
            imageSize: lastContentSize, viewportSize: bounds.size, current: lastTransform, target: target,
            anchor: anchor, backingScaleFactor: backing
        )
        return (target.zoomScale, pan)
    }

    /// Pan for 100% that keeps the pixel under the press point in place (contract C1).
    func anchoredActualSizePan(at point: CGPoint) -> CGPoint {
        var target = lastTransform
        target.actualSize()
        return ViewportGeometry.anchoredPan(
            imageSize: lastContentSize,
            viewportSize: bounds.size,
            current: lastTransform,
            target: target,
            anchor: point,
            backingScaleFactor: Double(window?.backingScaleFactor ?? 1.0)
        )
    }

    public override func keyDown(with event: NSEvent) {
        let disallowed: NSEvent.ModifierFlags = [.command, .control, .option]
        if event.modifierFlags.intersection(disallowed).isEmpty,
           GalleryKeyMap.shortcutLetter(for: event) == "f" {
            onDoubleClick?()
            return
        }
        // `W` / `S` (FR-010) are routed by the app-wide key monitor with `A`/`D`, in both the
        // browser and the single view, through `ShortcutGate` (contract C3).
        super.keyDown(with: event)
    }

    public override func scrollWheel(with event: NSEvent) {
        let optionDown = event.modifierFlags.contains(.option)
        let isPhased = !event.phase.isEmpty
        let isMomentumEvent = !event.momentumPhase.isEmpty
        let isTrackpad = event.hasPreciseScrollingDeltas && (isPhased || isMomentumEvent)
        if !isTrackpad {
            // `018` mouse wheel: mode, sensitivity, and `⌥` inversion (FR-011, contract C5).
            if isZoomedIn, wheelRouter.effectiveMode(optionDown: optionDown) == .navigate {
                onPanDelta?(CGPoint(x: event.scrollingDeltaX, y: -event.scrollingDeltaY))
                return
            }
            if wheelRouter.effectiveMode(optionDown: optionDown) == .navigate,
               abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
                let action = wheelRouter.routeHorizontal(
                    deltaX: Double(event.scrollingDeltaX),
                    readingDirection: mouseOptions.readingDirection,
                    hasPreciseDeltas: event.hasPreciseScrollingDeltas,
                    isPhased: isPhased,
                    isMomentum: isMomentumEvent,
                    now: event.timestamp
                )
                if action != .none { onWheelNavigate?(action) }
                return
            }
            let route = wheelRouter.route(
                deltaY: Double(event.scrollingDeltaY), hasPreciseDeltas: event.hasPreciseScrollingDeltas,
                isPhased: isPhased, isMomentum: isMomentumEvent, optionDown: optionDown, now: event.timestamp
            )
            switch route {
            case .navigate(let action):
                if action != .none { onWheelNavigate?(action) }
                return
            case .zoom(let factor):
                guard factor != 1 else { return }
                let target = wheelZoomTarget(factor: factor, anchor: convert(event.locationInWindow, from: nil))
                onWheelZoom?(target.scale, target.pan)
                return
            case .passthrough:
                break
            }
        }
        legacyScrollWheel(event)
    }

    /// Pre-`018` trackpad handling, unchanged at every setting (contract C5).
    private func legacyScrollWheel(_ event: NSEvent) {
        // When zoomed in, scroll always pans instead of switching images (`UX-C3`).
        if isZoomedIn {
            onPanDelta?(CGPoint(x: event.scrollingDeltaX, y: -event.scrollingDeltaY))
            return
        }
        let isMomentum = !event.momentumPhase.isEmpty
        let action = wheelDebouncer.consume(
            deltaY: Double(event.scrollingDeltaY),
            hasPreciseDeltas: event.hasPreciseScrollingDeltas,
            isMomentum: isMomentum,
            now: event.timestamp
        )
        if action != .none {
            onWheelNavigate?(action)
        }
    }

    public func display(
        image: CGImage?,
        surfaceFrame: IsolatedDecodedFrame? = nil,
        transform: ViewTransform,
        transitionTrigger: Int,
        transitionEffect: SlideshowTransitionEffect,
        transitionDuration: Double,
        hdrDisplayEnabled: Bool = true
    ) {
        lastTransform = transform
        if let frame = surfaceFrame {
            lastContentSize = CGSize(width: IOSurfaceGetWidth(frame.surface), height: IOSurfaceGetHeight(frame.surface))
        } else if let image {
            lastContentSize = CGSize(width: image.width, height: image.height)
        } else {
            lastContentSize = .zero
        }
        isZoomedIn = (transform.fitMode == .manual && transform.zoomScale > 1.0)
        metalRenderer?.hdrDisplayEnabled = hdrDisplayEnabled

        let shouldAnimate = transitionTrigger != lastTransitionTrigger
            && (image !== lastImageRef || surfaceFrame != nil)
            && transitionEffect != .none
        lastTransitionTrigger = transitionTrigger
        lastImageRef = image

        // Apply CATransition on the host layer consistently across Metal & CALayer paths (`FR-010`).
        if shouldAnimate, let hostLayer = layer {
            hostLayer.removeAnimation(forKey: "slideshowTransition")
            let transition = CATransition()
            transition.duration = max(0.2, min(2.0, transitionDuration.isFinite ? transitionDuration : 0.6))
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            switch transitionEffect {
            case .crossfade, .zoomFade:
                transition.type = .fade
            case .push:
                transition.type = .push
                transition.subtype = .fromRight
            case .wipe, .centerOpen, .iris:
                transition.type = .reveal
                transition.subtype = .fromRight
            case .none, .random:
                transition.type = .fade
            }
            hostLayer.add(transition, forKey: "slideshowTransition")
        }

        if let renderer = metalRenderer, let mtk = metalView {
            if let frame = surfaceFrame {
                let dynamicRange = frame.metadata.colorProfile?.dynamicRange
                    ?? (frame.metadata.declaredPixelFormat == .rgba16Half ? .sdrWideGamut : .sdrStandard)
                _ = renderer.update(
                    surface: frame.surface,
                    colorSpace: frame.metadata.colorSpace,
                    pixelFormat: frame.metadata.declaredPixelFormat,
                    transform: transform,
                    in: mtk,
                    dynamicRange: dynamicRange
                )
            } else {
                let dynamicRange: DynamicRangeKind
                if let cs = image?.colorSpace, (CGColorSpaceUsesExtendedRange(cs) || CGColorSpaceUsesITUR_2100TF(cs)) {
                    dynamicRange = .hdrLinearOrTransfer
                } else if image?.colorSpace?.isWideGamutRGB == true {
                    dynamicRange = .sdrWideGamut
                } else {
                    dynamicRange = .sdrStandard
                }
                _ = renderer.update(image: image, transform: transform, in: mtk, dynamicRange: dynamicRange)
            }
        } else {
            if let frame = surfaceFrame {
                imageLayer.contents = Self.copyCGImage(from: frame)
            } else {
                imageLayer.contents = image
            }
            applyFallbackLayerLayout()
        }
    }

    /// Safely copies pixels from a validated `IOSurface` under `.readOnly` lock into an
    /// owned `CGImage` for non-Metal `CALayer` fallback (`T024`, prevents Use-After-Unlock)
    /// and clipboard Copy Image (`015`).
    nonisolated static func copyCGImage(from frame: IsolatedDecodedFrame) -> CGImage? {
        withLockedPixels(of: frame) { pixels in
            CGDataProvider(data: Data(bytes: pixels.baseAddress!, count: pixels.count) as CFData)
                .flatMap { cgImage(of: frame, provider: $0) }
        }
    }

    /// Draws a frame without copying its pixels first. The image that `body` gets is only valid inside it.
    nonisolated static func withCGImage<Result>(of frame: IsolatedDecodedFrame, _ body: (CGImage) -> Result?) -> Result? {
        withLockedPixels(of: frame) { pixels in
            let surface = Unmanaged.passRetained(frame.surface)
            guard let provider = CGDataProvider(dataInfo: surface.toOpaque(), data: pixels.baseAddress!, size: pixels.count, releaseData: { info, _, _ in
                if let info { Unmanaged<IOSurfaceRef>.fromOpaque(info).release() }
            }) else {
                surface.release()
                return nil
            }
            return cgImage(of: frame, provider: provider).flatMap(body)
        }
    }

    private nonisolated static func withLockedPixels<Result>(of frame: IsolatedDecodedFrame, _ body: (UnsafeRawBufferPointer) -> Result?) -> Result? {
        let surface = frame.surface
        IOSurfaceLock(surface, .readOnly, nil)
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let byteCount = IOSurfaceGetBytesPerRow(surface) * IOSurfaceGetHeight(surface)
        guard byteCount > 0, Int64(byteCount) <= ResourceLimits.defaultMaxAnimationStreamBytes else { return nil }
        return body(UnsafeRawBufferPointer(start: IOSurfaceGetBaseAddress(surface), count: byteCount))
    }

    private nonisolated static func cgImage(of frame: IsolatedDecodedFrame, provider: CGDataProvider) -> CGImage? {
        let surface = frame.surface
        let width = IOSurfaceGetWidth(surface)
        let height = IOSurfaceGetHeight(surface)
        guard width > 0, height > 0 else { return nil }
        let colorSpace: CGColorSpace
        if let name = frame.metadata.colorSpace.canonicalName,
           let parsed = CGColorSpace(name: name as CFString) {
            colorSpace = parsed
        } else if let icc = frame.metadata.colorSpace.iccProfileData,
                  let parsed = CGColorSpace(iccData: icc as CFData) {
            colorSpace = parsed
        } else {
            colorSpace = CGColorSpace(name: frame.metadata.declaredPixelFormat == .rgba16Half ? CGColorSpace.extendedLinearDisplayP3 : CGColorSpace.sRGB)!
        }

        let bpc = (frame.metadata.declaredPixelFormat == .rgba16Half) ? 16 : 8
        let bitmapInfo: UInt32
        if frame.metadata.declaredPixelFormat == .rgba16Half {
            bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
                | CGBitmapInfo.floatComponents.rawValue
                | CGBitmapInfo.byteOrder16Little.rawValue
        } else {
            bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue
        }

        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: bpc,
            bitsPerPixel: Int(frame.metadata.declaredPixelFormat.bytesPerPixel) * 8,
            bytesPerRow: IOSurfaceGetBytesPerRow(surface),
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private func applyFallbackLayerLayout() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let image = lastImageRef {
            let imgSize = CGSize(width: image.width, height: image.height)
            let fitted = ViewportGeometry.fittedSize(
                imageSize: imgSize,
                viewportSize: bounds.size,
                quarterTurns: lastTransform.quarterTurns,
                fitMode: lastTransform.fitMode,
                zoomScale: lastTransform.zoomScale,
                backingScaleFactor: Double(window?.backingScaleFactor ?? 1.0)
            )
            let rect = ViewportGeometry.centeredRect(
                contentSize: fitted,
                viewportSize: bounds.size,
                panOffset: lastTransform.panOffset
            )
            let turns = ((lastTransform.quarterTurns % 4) + 4) % 4
            let isOdd = (turns % 2 == 1)
            imageLayer.bounds = CGRect(
                origin: .zero,
                size: isOdd ? CGSize(width: rect.height, height: rect.width) : rect.size
            )
            imageLayer.position = CGPoint(x: rect.midX, y: rect.midY)
            let angle = -CGFloat(turns) * (.pi / 2.0)
            imageLayer.transform = CATransform3DMakeRotation(angle, 0, 0, 1)
        } else {
            imageLayer.frame = bounds
            imageLayer.transform = CATransform3DIdentity
        }
        CATransaction.commit()
    }
}
