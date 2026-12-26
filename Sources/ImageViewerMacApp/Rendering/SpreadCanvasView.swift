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
                Color.black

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
                        onPanDelta: onPanDelta,
                        onWheelNavigate: onWheelNavigate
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

/// Transparent AppKit scroll-wheel bridge reusing `CanvasHostNSView.scrollWheel` routing (`020`, FR-008).
private struct SpreadScrollCaptureView: NSViewRepresentable {
    let mouseOptions: CanvasMouseOptions
    let readingDirection: ReadingDirection
    let isZoomedIn: Bool
    let onPanDelta: @MainActor (CGPoint) -> Void
    let onWheelNavigate: @MainActor (WheelNavigationAction) -> Void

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
        view.onPanDelta = onPanDelta
        view.onWheelNavigate = onWheelNavigate
    }
}

@MainActor
private final class ScrollCaptureNSView: NSView {
    var mouseOptions = CanvasMouseOptions() {
        didSet {
            if mouseOptions.wheelMode != wheelRouter.mode || mouseOptions.wheelSensitivity != wheelRouter.sensitivity {
                wheelRouter = WheelInputRouter(mode: mouseOptions.wheelMode, sensitivity: mouseOptions.wheelSensitivity)
            }
        }
    }
    var readingDirection: ReadingDirection = .leftToRight
    var isZoomedIn = false
    var onPanDelta: (@MainActor (CGPoint) -> Void)?
    var onWheelNavigate: (@MainActor (WheelNavigationAction) -> Void)?
    private var wheelRouter = WheelInputRouter(mode: .navigate, sensitivity: AppSettings.defaultWheelSensitivity)

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Only intercept scroll-wheel events; let SwiftUI handle clicks, drags, and magnification.
        return nil
    }

    override func scrollWheel(with event: NSEvent) {
        let optionDown = event.modifierFlags.contains(.option)
        let isPhased = !event.phase.isEmpty
        let isMomentumEvent = !event.momentumPhase.isEmpty
        if isZoomedIn, wheelRouter.effectiveMode(optionDown: optionDown) == .navigate {
            onPanDelta?(CGPoint(x: event.scrollingDeltaX, y: -event.scrollingDeltaY))
            return
        }
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            let action = wheelRouter.routeHorizontal(
                deltaX: Double(event.scrollingDeltaX),
                readingDirection: readingDirection,
                hasPreciseDeltas: event.hasPreciseScrollingDeltas,
                isPhased: isPhased,
                isMomentum: isMomentumEvent,
                now: event.timestamp
            )
            if action != .none { onWheelNavigate?(action) }
            return
        }
        let route = wheelRouter.route(
            deltaY: Double(event.scrollingDeltaY),
            hasPreciseDeltas: event.hasPreciseScrollingDeltas,
            isPhased: isPhased,
            isMomentum: isMomentumEvent,
            optionDown: optionDown,
            now: event.timestamp
        )
        if case .navigate(let action) = route, action != .none {
            onWheelNavigate?(action)
        }
    }
}
