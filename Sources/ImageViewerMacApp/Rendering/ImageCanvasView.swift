import AppKit
import CoreGraphics
import Foundation
import ImageIO
import ImageViewerCore
import SwiftUI

/// AppKit/CoreAnimation-backed image canvas bypassing SwiftUI per-frame view invalidation.
public struct ImageCanvasView: NSViewRepresentable {
    public let image: CGImage?
    public let zoomScale: Double
    public let panOffset: CGPoint

    public init(image: CGImage?, zoomScale: Double, panOffset: CGPoint) {
        self.image = image
        self.zoomScale = zoomScale
        self.panOffset = panOffset
    }

    public func makeNSView(context: Context) -> CanvasHostNSView {
        CanvasHostNSView()
    }

    public func updateNSView(_ nsView: CanvasHostNSView, context: Context) {
        nsView.display(image: image, zoomScale: zoomScale, panOffset: panOffset)
    }
}

/// Layer-backed `NSView` updating `CALayer.contents` directly on the render server.
@MainActor
public final class CanvasHostNSView: NSView {
    private let imageLayer = CALayer()

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.magnificationFilter = .trilinear
        imageLayer.minificationFilter = .trilinear
        layer?.addSublayer(imageLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        CATransaction.commit()
    }

    public func display(image: CGImage?, zoomScale: Double, panOffset: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = image
        let clampedZoom = max(0.1, min(32.0, zoomScale.isFinite ? zoomScale : 1.0))
        let tx = panOffset.x.isFinite ? panOffset.x : 0
        let ty = panOffset.y.isFinite ? panOffset.y : 0
        var transform = CATransform3DIdentity
        transform = CATransform3DTranslate(transform, tx, ty, 0)
        transform = CATransform3DScale(transform, clampedZoom, clampedZoom, 1.0)
        imageLayer.transform = transform
        CATransaction.commit()
    }
}
