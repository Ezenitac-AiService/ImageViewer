import AppKit
import CoreGraphics
import Foundation
import ImageIO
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
    public let transform: ViewTransform
    public let transitionTrigger: Int
    public let activeTransitionEffect: SlideshowTransitionEffect
    public let transitionDuration: Double
    public let onMagnify: @MainActor (Double) -> Void
    public let onPanDelta: @MainActor (CGPoint) -> Void
    public let onWheelNavigate: @MainActor (WheelNavigationAction) -> Void
    public let onDoubleClick: @MainActor () -> Void

    public init(
        image: CGImage?,
        transform: ViewTransform,
        transitionTrigger: Int = 0,
        activeTransitionEffect: SlideshowTransitionEffect = .none,
        transitionDuration: Double = 0.6,
        onMagnify: @escaping @MainActor (Double) -> Void = { _ in },
        onPanDelta: @escaping @MainActor (CGPoint) -> Void = { _ in },
        onWheelNavigate: @escaping @MainActor (WheelNavigationAction) -> Void = { _ in },
        onDoubleClick: @escaping @MainActor () -> Void = {}
    ) {
        self.image = image
        self.transform = transform
        self.transitionTrigger = transitionTrigger
        self.activeTransitionEffect = activeTransitionEffect
        self.transitionDuration = transitionDuration
        self.onMagnify = onMagnify
        self.onPanDelta = onPanDelta
        self.onWheelNavigate = onWheelNavigate
        self.onDoubleClick = onDoubleClick
    }

    public func makeNSView(context: Context) -> CanvasHostNSView {
        let view = CanvasHostNSView()
        view.onMagnify = onMagnify
        view.onPanDelta = onPanDelta
        view.onWheelNavigate = onWheelNavigate
        view.onDoubleClick = onDoubleClick
        return view
    }

    public func updateNSView(_ nsView: CanvasHostNSView, context: Context) {
        nsView.onMagnify = onMagnify
        nsView.onPanDelta = onPanDelta
        nsView.onWheelNavigate = onWheelNavigate
        nsView.onDoubleClick = onDoubleClick
        nsView.display(
            image: image,
            transform: transform,
            transitionTrigger: transitionTrigger,
            transitionEffect: activeTransitionEffect,
            transitionDuration: transitionDuration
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

    public override init(frame frameRect: NSRect) {
        self.metalRenderer = MetalImageRenderer.makeSystemDefault()
        if let renderer = self.metalRenderer {
            let mtk = MTKView(frame: frameRect, device: renderer.device)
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
        guard isZoomedIn else { return }
        onPanDelta?(CGPoint(x: event.deltaX, y: -event.deltaY))
    }

    public override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
        } else {
            super.mouseDown(with: event)
        }
    }

    public override func keyDown(with event: NSEvent) {
        let disallowed: NSEvent.ModifierFlags = [.command, .control, .option]
        if event.modifierFlags.intersection(disallowed).isEmpty,
           event.charactersIgnoringModifiers?.lowercased() == "f" {
            onDoubleClick?()
            return
        }
        super.keyDown(with: event)
    }

    public override func scrollWheel(with event: NSEvent) {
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
        transform: ViewTransform,
        transitionTrigger: Int,
        transitionEffect: SlideshowTransitionEffect,
        transitionDuration: Double
    ) {
        lastTransform = transform
        isZoomedIn = (transform.fitMode == .manual && transform.zoomScale > 1.0)

        let shouldAnimate = transitionTrigger != lastTransitionTrigger
            && image !== lastImageRef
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
            let uploaded = renderer.update(image: image, transform: transform, in: mtk)
            if !uploaded && image != nil {
                // Keep view clean if texture exceeded memory budget.
                mtk.needsDisplay = true
            }
        } else {
            imageLayer.contents = image
            applyFallbackLayerLayout()
        }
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
