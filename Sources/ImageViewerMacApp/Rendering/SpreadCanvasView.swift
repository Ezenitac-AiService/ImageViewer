import AppKit
import CoreGraphics
import ImageViewerCore
import SwiftUI

/// Side-by-side two-page spread canvas (`020-two-page-spread-view`, FR-010).
/// Displays two decoded pages flush (`spacing: 0`) scaled proportionally to equal shared height,
/// applying unified fit/zoom/pan/rotation and combined-rect outer-edge click navigation.
public struct SpreadCanvasView: View {
    public let leftImage: CGImage?
    public let leftSurface: IsolatedDecodedFrame?
    public let leftAspectRatio: CGFloat
    public let rightImage: CGImage?
    public let rightSurface: IsolatedDecodedFrame?
    public let rightAspectRatio: CGFloat
    public let transform: ViewTransform
    public let hdrDisplayEnabled: Bool
    public let mouseOptions: CanvasMouseOptions
    public let readingDirection: ReadingDirection
    public let isPointerInputSuppressed: Bool
    public let accessibilityLabelText: String
    public let onMagnify: @MainActor (Double) -> Void
    public let onPanDelta: @MainActor (CGPoint) -> Void
    public let onWheelNavigate: @MainActor (WheelNavigationAction) -> Void
    public let onWheelZoom: @MainActor (Double, CGPoint) -> Void
    public let onDoubleClick: @MainActor () -> Void
    public let onEdgeClick: @MainActor (EdgeClickAction) -> Void

    public init(
        leftImage: CGImage? = nil,
        leftSurface: IsolatedDecodedFrame? = nil,
        leftAspectRatio: CGFloat = 0.7,
        rightImage: CGImage? = nil,
        rightSurface: IsolatedDecodedFrame? = nil,
        rightAspectRatio: CGFloat = 0.7,
        transform: ViewTransform,
        hdrDisplayEnabled: Bool = true,
        mouseOptions: CanvasMouseOptions = CanvasMouseOptions(),
        readingDirection: ReadingDirection = .leftToRight,
        isPointerInputSuppressed: Bool = false,
        accessibilityLabelText: String = "",
        onMagnify: @escaping @MainActor (Double) -> Void = { _ in },
        onPanDelta: @escaping @MainActor (CGPoint) -> Void = { _ in },
        onWheelNavigate: @escaping @MainActor (WheelNavigationAction) -> Void = { _ in },
        onWheelZoom: @escaping @MainActor (Double, CGPoint) -> Void = { _, _ in },
        onDoubleClick: @escaping @MainActor () -> Void = {},
        onEdgeClick: @escaping @MainActor (EdgeClickAction) -> Void = { _ in }
    ) {
        self.leftImage = leftImage
        self.leftSurface = leftSurface
        self.leftAspectRatio = leftAspectRatio.isFinite && leftAspectRatio > 0 ? leftAspectRatio : 0.7
        self.rightImage = rightImage
        self.rightSurface = rightSurface
        self.rightAspectRatio = rightAspectRatio.isFinite && rightAspectRatio > 0 ? rightAspectRatio : 0.7
        self.transform = transform
        self.hdrDisplayEnabled = hdrDisplayEnabled
        self.mouseOptions = mouseOptions
        self.readingDirection = readingDirection
        self.isPointerInputSuppressed = isPointerInputSuppressed
        self.accessibilityLabelText = accessibilityLabelText
        self.onMagnify = onMagnify
        self.onPanDelta = onPanDelta
        self.onWheelNavigate = onWheelNavigate
        self.onWheelZoom = onWheelZoom
        self.onDoubleClick = onDoubleClick
        self.onEdgeClick = onEdgeClick
    }

    /// Computes exact side-by-side slot sizes sharing one proportional height inside `container`.
    public static func fittedSizes(
        container: CGSize,
        leftAspect: CGFloat,
        rightAspect: CGFloat
    ) -> (left: CGSize, right: CGSize) {
        guard container.width > 0, container.height > 0,
              leftAspect > 0, rightAspect > 0 else {
            return (.zero, .zero)
        }
        let totalAspect = leftAspect + rightAspect
        let heightByWidth = container.width / totalAspect
        let sharedHeight = min(container.height, heightByWidth)
        return (
            left: CGSize(width: sharedHeight * leftAspect, height: sharedHeight),
            right: CGSize(width: sharedHeight * rightAspect, height: sharedHeight)
        )
    }

    public var body: some View {
        let childTransform = ViewTransform(
            zoomScale: 1.0,
            panOffset: .zero,
            fitMode: .fitToWindow,
            quarterTurns: transform.quarterTurns
        )
        let isRotatedSideways = transform.quarterTurns == 1 || transform.quarterTurns == 3
        let effectiveLeftAspect = isRotatedSideways ? (1.0 / leftAspectRatio) : leftAspectRatio
        let effectiveRightAspect = isRotatedSideways ? (1.0 / rightAspectRatio) : rightAspectRatio
        let isAtFit = transform.fitMode == .fitToWindow && abs(transform.zoomScale - 1.0) < 0.001

        GeometryReader { proxy in
            let fitted = Self.fittedSizes(
                container: proxy.size,
                leftAspect: effectiveLeftAspect,
                rightAspect: effectiveRightAspect
            )
            let spreadWidth = fitted.left.width + fitted.right.width
            let spreadHeight = fitted.left.height
            let spreadOriginX = (proxy.size.width - spreadWidth) / 2.0
            let spreadOriginY = (proxy.size.height - spreadHeight) / 2.0
            let spreadRect = CGRect(x: spreadOriginX, y: spreadOriginY, width: spreadWidth, height: spreadHeight)

            ZStack {
                ViewerCanvasBackdrop.color

                HStack(spacing: 0) {
                    ImageCanvasView(
                        image: leftImage,
                        surfaceFrame: leftSurface,
                        transform: childTransform,
                        hdrDisplayEnabled: hdrDisplayEnabled,
                        isPointerInputSuppressed: true,
                        mouseOptions: mouseOptions
                    )
                    .frame(width: fitted.left.width, height: fitted.left.height)

                    ImageCanvasView(
                        image: rightImage,
                        surfaceFrame: rightSurface,
                        transform: childTransform,
                        hdrDisplayEnabled: hdrDisplayEnabled,
                        isPointerInputSuppressed: true,
                        mouseOptions: mouseOptions
                    )
                    .frame(width: fitted.right.width, height: fitted.right.height)
                }
                .allowsHitTesting(false)
                .scaleEffect(transform.zoomScale)
                .offset(x: transform.panOffset.x, y: transform.panOffset.y)

                if !isPointerInputSuppressed {
                    SpreadScrollCaptureView(
                        mouseOptions: mouseOptions,
                        readingDirection: readingDirection,
                        isZoomedIn: !isAtFit,
                        transform: transform,
                        contentSize: spreadRect.size,
                        onPanDelta: onPanDelta,
                        onWheelNavigate: onWheelNavigate,
                        onWheelZoom: onWheelZoom
                    )
                    .allowsHitTesting(true)

                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            onDoubleClick()
                        }
                        .onSpatialTapIfAvailable(spreadRect: spreadRect, isAtFit: isAtFit, isEnabled: mouseOptions.edgeClickNavigationEnabled, readingDirection: readingDirection, onEdgeClick: onEdgeClick)
                        .gesture(
                            DragGesture(minimumDistance: 4)
                                .onChanged { value in
                                    guard !isAtFit else { return }
                                    onPanDelta(CGPoint(x: value.translation.width * 0.08, y: value.translation.height * 0.08))
                                }
                        )
                        .gesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    onMagnify(Double(value))
                                }
                        )
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityLabelText)
        }
    }
}

extension View {
    @ViewBuilder
    fileprivate func onSpatialTapIfAvailable(
        spreadRect: CGRect,
        isAtFit: Bool,
        isEnabled: Bool,
        readingDirection: ReadingDirection,
        onEdgeClick: @escaping @MainActor (EdgeClickAction) -> Void
    ) -> some View {
        self.onTapGesture(count: 1, coordinateSpace: .local) { location in
            if let action = EdgeClickZone.action(
                for: location,
                in: spreadRect,
                isAtFit: isAtFit,
                isEnabled: isEnabled,
                viewMode: .single,
                readingDirection: readingDirection
            ) {
                onEdgeClick(action)
            }
        }
    }
}

/// Transparent AppKit scroll-wheel bridge reusing `CanvasHostNSView.scrollWheel` routing (`020`, FR-008; `028`, FR-001).
private struct SpreadScrollCaptureView: NSViewRepresentable {
    let mouseOptions: CanvasMouseOptions
    let readingDirection: ReadingDirection
    let isZoomedIn: Bool
    let transform: ViewTransform
    let contentSize: CGSize
    let onPanDelta: @MainActor (CGPoint) -> Void
    let onWheelNavigate: @MainActor (WheelNavigationAction) -> Void
    let onWheelZoom: @MainActor (Double, CGPoint) -> Void

    func makeNSView(context: Context) -> ScrollCaptureNSView {
        let view = ScrollCaptureNSView()
        update(view)
        return view
    }

    func updateNSView(_ nsView: ScrollCaptureNSView, context: Context) {
        update(nsView)
    }

    private func update(_ view: ScrollCaptureNSView) {
        view.mouseOptions = mouseOptions
        view.readingDirection = readingDirection
        view.isZoomedIn = isZoomedIn
        view.transform = transform
        view.contentSize = contentSize
        view.onPanDelta = onPanDelta
        view.onWheelNavigate = onWheelNavigate
        view.onWheelZoom = onWheelZoom
    }
}

/// Normalized scroll input passed through `ScrollCaptureNSView` routing (also used directly in unit tests).
struct ScrollInputSnapshot {
    let deltaX: CGFloat
    let deltaY: CGFloat
    let hasPreciseScrollingDeltas: Bool
    let isPhased: Bool
    let isMomentum: Bool
    let optionDown: Bool
    let locationInView: CGPoint
    let timestamp: Double
}

@MainActor
final class ScrollCaptureNSView: NSView {
    var mouseOptions = CanvasMouseOptions() {
        didSet {
            if mouseOptions.wheelMode != wheelRouter.mode || mouseOptions.wheelSensitivity != wheelRouter.sensitivity {
                wheelRouter = WheelInputRouter(mode: mouseOptions.wheelMode, sensitivity: mouseOptions.wheelSensitivity)
            }
        }
    }
    var readingDirection: ReadingDirection = .leftToRight
    var isZoomedIn = false
    var transform = ViewTransform()
    var contentSize: CGSize = .zero
    var onPanDelta: (@MainActor (CGPoint) -> Void)?
    var onWheelNavigate: (@MainActor (WheelNavigationAction) -> Void)?
    var onWheelZoom: (@MainActor (Double, CGPoint) -> Void)?

    private var wheelRouter = WheelInputRouter(mode: .navigate, sensitivity: AppSettings.defaultWheelSensitivity)
    private var wheelDebouncer = WheelNavigationDebouncer()
    nonisolated(unsafe) private var scrollMonitor: Any?

    var hasScrollMonitor: Bool { scrollMonitor != nil }

    deinit {
        if let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Only intercept scroll-wheel events via the local monitor; let SwiftUI handle clicks, drags, and magnification.
        return nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            removeScrollMonitor()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installScrollMonitorIfNeeded()
        } else {
            removeScrollMonitor()
        }
    }

    func installScrollMonitorIfNeeded() {
        guard scrollMonitor == nil, window != nil else { return }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            guard self.shouldMonitorEvent(eventWindow: event.window, locationInWindow: event.locationInWindow) else {
                return event
            }
            return self.handleScrollWheel(event) ? nil : event
        }
    }

    func removeScrollMonitor() {
        if let monitor = scrollMonitor {
            NSEvent.removeMonitor(monitor)
            scrollMonitor = nil
        }
    }

    func shouldMonitorEvent(eventWindow: NSWindow?, locationInWindow: NSPoint) -> Bool {
        guard let window = self.window,
              eventWindow === window,
              !self.isHiddenOrHasHiddenAncestor else {
            return false
        }
        return bounds.contains(convert(locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        _ = handleScrollWheel(event)
    }

    @discardableResult
    func handleScrollWheel(_ event: NSEvent) -> Bool {
        let snapshot = ScrollInputSnapshot(
            deltaX: event.scrollingDeltaX,
            deltaY: event.scrollingDeltaY,
            hasPreciseScrollingDeltas: event.hasPreciseScrollingDeltas,
            isPhased: !event.phase.isEmpty,
            isMomentum: !event.momentumPhase.isEmpty,
            optionDown: event.modifierFlags.contains(.option),
            locationInView: convert(event.locationInWindow, from: nil),
            timestamp: event.timestamp
        )
        return handleScrollInput(snapshot)
    }

    @discardableResult
    func handleScrollInput(_ input: ScrollInputSnapshot) -> Bool {
        let isTrackpad = input.hasPreciseScrollingDeltas && (input.isPhased || input.isMomentum)
        if !isTrackpad {
            // Discrete mouse wheel: mode, sensitivity, and Option inversion (mirroring `CanvasHostNSView`).
            if isZoomedIn, wheelRouter.effectiveMode(optionDown: input.optionDown) == .navigate {
                onPanDelta?(CGPoint(x: input.deltaX, y: -input.deltaY))
                return true
            }
            if wheelRouter.effectiveMode(optionDown: input.optionDown) == .navigate,
               abs(input.deltaX) > abs(input.deltaY) {
                let action = wheelRouter.routeHorizontal(
                    deltaX: Double(input.deltaX),
                    readingDirection: readingDirection,
                    hasPreciseDeltas: input.hasPreciseScrollingDeltas,
                    isPhased: input.isPhased,
                    isMomentum: input.isMomentum,
                    now: input.timestamp
                )
                if action != .none {
                    onWheelNavigate?(action)
                    return true
                }
                return false
            }
            let route = wheelRouter.route(
                deltaY: Double(input.deltaY),
                hasPreciseDeltas: input.hasPreciseScrollingDeltas,
                isPhased: input.isPhased,
                isMomentum: input.isMomentum,
                optionDown: input.optionDown,
                now: input.timestamp
            )
            switch route {
            case .navigate(let action):
                if action != .none {
                    onWheelNavigate?(action)
                    return true
                }
                return false
            case .zoom(let factor):
                guard factor != 1 else { return false }
                let target = wheelZoomTarget(factor: factor, anchor: input.locationInView)
                onWheelZoom?(target.scale, target.pan)
                return true
            case .passthrough:
                break
            }
        }
        return handleLegacyScrollWheel(input)
    }

    private func handleLegacyScrollWheel(_ input: ScrollInputSnapshot) -> Bool {
        if isZoomedIn {
            onPanDelta?(CGPoint(x: input.deltaX, y: -input.deltaY))
            return true
        }
        let action = wheelDebouncer.consume(
            deltaY: Double(input.deltaY),
            hasPreciseDeltas: input.hasPreciseScrollingDeltas,
            isMomentum: input.isMomentum,
            now: input.timestamp
        )
        if action != .none {
            onWheelNavigate?(action)
            return true
        }
        return false
    }

    func wheelZoomTarget(factor: Double, anchor: CGPoint) -> (scale: Double, pan: CGPoint) {
        let backing = Double(window?.backingScaleFactor ?? 1.0)
        var target = transform
        target.setZoom(factor * ViewportGeometry.equivalentManualScale(
            imageSize: contentSize,
            viewportSize: bounds.size,
            transform: transform,
            backingScaleFactor: backing
        ))
        let pan = ViewportGeometry.anchoredPan(
            imageSize: contentSize,
            viewportSize: bounds.size,
            current: transform,
            target: target,
            anchor: anchor,
            backingScaleFactor: backing
        )
        return (target.zoomScale, pan)
    }
}
