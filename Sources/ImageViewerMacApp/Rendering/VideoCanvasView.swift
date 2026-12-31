import AVKit
import ImageViewerCore
import SwiftUI

/// Native `AVPlayerView` wrapper with clean-room `IINA`-inspired floating/inline controls (`Q6`)
/// and deterministic `dismantleNSView` detachment (`V2`).
public struct VideoCanvasView: NSViewRepresentable {
    public let player: AVPlayer?
    /// `022` `FR-011` dynamic HDR/SDR clamping without recreating `AVPlayerItem`.
    public let hdrDisplayEnabled: Bool
    public let displaySupportsHDR: Bool
    /// `018` right-drag gestures (FR-009, T104); the other mouse options do not apply to video.
    public let mouseOptions: CanvasMouseOptions
    public let isPointerInputSuppressed: Bool
    public let onGestureCommand: @MainActor (GalleryCommand) -> Void
    public let onGestureHint: @MainActor (DragDirection?) -> Void

    public init(
        player: AVPlayer?,
        hdrDisplayEnabled: Bool = true,
        displaySupportsHDR: Bool = false,
        mouseOptions: CanvasMouseOptions = CanvasMouseOptions(),
        isPointerInputSuppressed: Bool = false,
        onGestureCommand: @escaping @MainActor (GalleryCommand) -> Void = { _ in },
        onGestureHint: @escaping @MainActor (DragDirection?) -> Void = { _ in }
    ) {
        self.player = player
        self.hdrDisplayEnabled = hdrDisplayEnabled
        self.displaySupportsHDR = displaySupportsHDR
        self.mouseOptions = mouseOptions
        self.isPointerInputSuppressed = isPointerInputSuppressed
        self.onGestureCommand = onGestureCommand
        self.onGestureHint = onGestureHint
    }

    public func makeNSView(context: Context) -> VideoCanvasNSView {
        let view = VideoCanvasNSView()
        view.playerView.player = player
        configure(view)
        return view
    }

    public func updateNSView(_ nsView: VideoCanvasNSView, context: Context) {
        if nsView.playerView.player !== player {
            nsView.playerView.player = player
        }
        configure(nsView)
    }

    private func configure(_ view: VideoCanvasNSView) {
        view.mouseOptions = mouseOptions
        view.onGestureCommand = onGestureCommand
        view.onGestureHint = onGestureHint
        view.isPointerInputSuppressed = isPointerInputSuppressed
        view.applyDynamicRange(hdrDisplayEnabled: hdrDisplayEnabled, displaySupportsHDR: displaySupportsHDR)
    }

    public static func dismantleNSView(_ nsView: VideoCanvasNSView, coordinator: ()) {
        nsView.playerView.player?.pause()
        nsView.playerView.player = nil
    }
}

/// Hosts the player. Only right-button events are taken, and only while gestures are on; a clean
/// right click is passed on, so the player keeps its own menu (`018` T104, contract C2).
@MainActor
public final class VideoCanvasNSView: NSView {
    let playerView = AVPlayerView()
    var mouseOptions = CanvasMouseOptions()
    var onGestureCommand: (@MainActor (GalleryCommand) -> Void)?
    var onGestureHint: (@MainActor (DragDirection?) -> Void)?
    var isPointerInputSuppressed = false {
        didSet { if isPointerInputSuppressed { abandonGesture() } }
    }

    private var recognizer = RightDragGestureRecognizer(isEnabled: false, viewMode: .single)
    private var pressEvent: NSEvent?
    private var isDragging = false
    /// A clean right click is being handed to the player. What the player does not handle comes back
    /// up the responder chain, and must then pass through instead of starting another press.
    private var isHandingOver = false

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        playerView.controlsStyle = .inline
        playerView.videoGravity = .resizeAspect
        playerView.frame = bounds
        playerView.autoresizingMask = [.width, .height]
        addSubview(playerView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var takesRightClick: Bool { mouseOptions.rightDragGesturesEnabled && !isPointerInputSuppressed }

    /// Dynamically updates `preferredDynamicRange` and `wantsExtendedDynamicRangeContent`
    /// across the `AVPlayerView` layer subtree without recreating `AVPlayerItem` (`022`, `FR-011`, `C5`).
    public func applyDynamicRange(hdrDisplayEnabled: Bool, displaySupportsHDR: Bool) {
        let allowHDR = hdrDisplayEnabled && displaySupportsHDR
        if let rootLayer = playerView.layer {
            Self.applyDynamicRangeRecursively(to: rootLayer, allowHDR: allowHDR)
        }
    }

    private static func applyDynamicRangeRecursively(to layer: CALayer, allowHDR: Bool) {
        if #available(macOS 26.0, *) {
            layer.preferredDynamicRange = allowHDR ? .high : .standard
        } else if let avLayer = layer as? AVPlayerLayer {
            avLayer.wantsExtendedDynamicRangeContent = allowHDR
        }
        layer.sublayers?.forEach { applyDynamicRangeRecursively(to: $0, allowHDR: allowHDR) }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit != nil && takesRightClick && NSApp?.currentEvent?.type == .rightMouseDown ? self : hit
    }

    public override func rightMouseDown(with event: NSEvent) {
        guard takesRightClick, !isHandingOver else { return super.rightMouseDown(with: event) }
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
        guard let press = pressEvent else { return super.rightMouseUp(with: event) }
        pressEvent = nil
        let gesture = recognizer.end(at: convert(event.locationInWindow, from: nil))
        guard isDragging else {
            // The view under the pointer, as if this view had not been in between.
            let target = super.hitTest(superview?.convert(press.locationInWindow, from: nil) ?? press.locationInWindow)
            if let target, target !== self {
                isHandingOver = true
                defer { isHandingOver = false }
                target.rightMouseDown(with: press)
                target.rightMouseUp(with: event)
            }
            return
        }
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
