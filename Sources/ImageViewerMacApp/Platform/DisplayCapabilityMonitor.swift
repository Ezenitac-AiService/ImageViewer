import AppKit
import ImageViewerCore

/// Reusable `@MainActor` monitor for active window display color-gamut and EDR headroom changes
/// (`029` `FR-006`, `C3`; shared foundation for future `022-webm-hardware-playback`).
@MainActor
public final class DisplayCapabilityMonitor {
    private weak var window: NSWindow?
    private let notificationCenter: NotificationCenter
    private let onChange: @MainActor (DisplayCapabilitySnapshot) -> Void
    private var tokens: [NSObjectProtocol] = []
    private(set) var lastSnapshot: DisplayCapabilitySnapshot?

    public init(
        window: NSWindow,
        notificationCenter: NotificationCenter = .default,
        onChange: @escaping @MainActor (DisplayCapabilitySnapshot) -> Void
    ) {
        self.window = window
        self.notificationCenter = notificationCenter
        self.onChange = onChange
    }

    isolated deinit {
        for token in tokens {
            notificationCenter.removeObserver(token)
        }
        tokens.removeAll()
    }

    public func start() {
        guard tokens.isEmpty, let window else { return }
        lastSnapshot = Self.snapshot(for: window.screen ?? NSScreen.main)

        let screenToken = notificationCenter.addObserver(
            forName: NSWindow.didChangeScreenNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate(forceNotify: false) }
        }
        let profileToken = notificationCenter.addObserver(
            forName: NSWindow.didChangeScreenProfileNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate(forceNotify: true) }
        }
        let paramsToken = notificationCenter.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.evaluate(forceNotify: false) }
        }
        tokens = [screenToken, profileToken, paramsToken]
    }

    public func stop() {
        for token in tokens {
            notificationCenter.removeObserver(token)
        }
        tokens.removeAll()
    }

    /// Re-evaluates the current screen capability and invokes `onChange` when changed or forced.
    public func evaluate(forceNotify: Bool = false) {
        guard let window else { return }
        let current = Self.snapshot(for: window.screen ?? NSScreen.main)
        if forceNotify || current != lastSnapshot {
            lastSnapshot = current
            onChange(current)
        }
    }

    public static func snapshot(for screen: NSScreen?) -> DisplayCapabilitySnapshot {
        guard let screen else { return .sdrDefault }
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        let screenID = number?.uint32Value
        let edr = Double(screen.maximumExtendedDynamicRangeColorComponentValue)
        let colorSpaceName = screen.colorSpace?.localizedName
        return DisplayCapabilitySnapshot(
            screenID: screenID,
            maxEDRHeadroom: edr,
            colorSpaceName: colorSpaceName
        )
    }
}
