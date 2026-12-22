import AppKit
import Foundation

/// Fullscreen-only cursor auto-hide after `2 s` idle (`017`, research R11, FR-002).
/// Suspended while a modal or text field is active. The OS boundary (hiding the cursor) is a
/// narrow injected closure; production uses `NSCursor.setHiddenUntilMouseMoves(true)`, which the
/// system undoes on the next mouse movement.
@MainActor
public final class CursorAutoHider {
    public static let idleDelay: Duration = .seconds(2)

    public private(set) var isArmed = false
    public private(set) var hideCount = 0
    private let delay: Duration
    private let hide: @MainActor () -> Void
    private var timer: Task<Void, Never>?

    public init(delay: Duration = CursorAutoHider.idleDelay, hide: @escaping @MainActor () -> Void = { NSCursor.setHiddenUntilMouseMoves(true) }) {
        self.delay = delay
        self.hide = hide
    }

    /// Re-evaluates the conditions and restarts the idle timer (call on mouse movement too).
    public func update(isFullscreen: Bool, isEnabled: Bool, isSuspended: Bool) {
        timer?.cancel()
        timer = nil
        isArmed = isFullscreen && isEnabled && !isSuspended
        guard isArmed else { return }
        let delay = self.delay
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled, self.isArmed else { return }
            self.hideCount += 1
            self.hide()
        }
    }

    public func stop() {
        timer?.cancel()
        timer = nil
        isArmed = false
    }
}
