import AppKit
import MetalKit

/// On-demand `MTKView` that keeps drawing after its window was closed and shown again.
///
/// Stock `MTKView` turns `needsDisplay` into a draw through an internal dispatch source, which it
/// cancels for good on `NSWindow.willCloseNotification`. SwiftUI closes and re-shows the same
/// `NSWindow` while handling an open event at launch, so the canvas stayed blank from then on.
/// Drawing straight from the layer display pass removes that dependency; Core Animation still
/// coalesces `needsDisplay` into at most one draw per pass, so there is no idle rendering.
final class OnDemandMetalView: MTKView {
    override func display(_ layer: CALayer) {
        draw()
    }
}
