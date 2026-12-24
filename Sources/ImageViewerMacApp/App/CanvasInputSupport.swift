import AppKit
import ImageViewerCore

/// `018` US3 helpers shared by the canvas and the app (gestures, wheel zoom, context menu).
extension MacViewerModel {
    public func gestureHintText(_ direction: DragDirection) -> String {
        switch direction {
        case .left: localized("gesture.hint.previousContainer")
        case .right: localized("gesture.hint.nextContainer")
        case .up: localized("gesture.hint.goUp")
        case .down: localized("gesture.hint.back")
        }
    }

    /// Wheel zoom anchored at the pointer (`018` FR-011): the canvas computes the
    /// new scale from the one on screen, and the pan.
    public func zoomAnchored(scale: Double, pan: CGPoint) {
        guard scale.isFinite, scale > 0 else { return }
        noteNonBoundaryInput()
        session.setZoom(scale)
        session.setPan(pan)
        refreshInfoZoom()
        recordUserTransformForLocks()
    }

    /// The single-view context menu (a clean right click, gestures on or off).
    public func canvasContextMenu() -> NSMenu? {
        guard session.currentEntry != nil else { return nil }
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(title: localized("menu.copyImage")) { [weak self] in
            Task { await self?.copyCurrentImage() }
        })
        menu.addItem(ClosureMenuItem(title: localized("menu.revealInFinder")) { [weak self] in self?.revealCurrentInFinder() })
        if canRecognize {
            menu.addItem(ClosureMenuItem(title: localized("menu.recognizeText")) { [weak self] in self?.recognizeText() })
            menu.addItem(ClosureMenuItem(title: localized("menu.readQRCode")) { [weak self] in self?.readQRCodes() })
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: localized("menu.rotateCW")) { [weak self] in self?.rotateClockwise() })
        menu.addItem(ClosureMenuItem(title: localized("menu.rotateCCW")) { [weak self] in self?.rotateCounterClockwise() })
        return menu
    }
}

/// `NSMenuItem` that runs a main-actor closure.
@MainActor
final class ClosureMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(title: String, isEnabled: Bool = true, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        self.target = self
        self.isEnabled = isEnabled
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func run() {
        handler()
    }
}

extension CanvasHostNSView {
    /// The edge-click action a left mouse-down would trigger on a canvas, if any.
    @MainActor
    static func edgeAction(for event: NSEvent) -> EdgeClickAction? {
        guard let content = event.window?.contentView,
              var view = content.hitTest(content.convert(event.locationInWindow, from: nil)) else { return nil }
        while !(view is CanvasHostNSView) {
            guard let parent = view.superview else { return nil }
            view = parent
        }
        guard let canvas = view as? CanvasHostNSView else { return nil }
        return canvas.edgeAction(at: canvas.convert(event.locationInWindow, from: nil))
    }
}
