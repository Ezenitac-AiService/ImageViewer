import AppKit
import SwiftUI

/// Shows `content` at its full height when every connected screen has room for it, and scrolls it
/// otherwise, so a window that sizes itself to its content never runs past the screen.
struct ScreenFittedScroll<Content: View>: View {
    @StateObject private var size = FittedScrollSize()
    private let maxHeight: CGFloat?
    private let content: Content

    /// `maxHeight` replaces the height of the screens.
    init(maxHeight: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.maxHeight = maxHeight
        self.content = content()
    }

    var body: some View {
        let available = maxHeight ?? size.available
        ScrollView(.vertical) {
            content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { size.content = $0 }
        }
        // Fixed, because a Settings window opens at a default size when its content is flexible.
        .frame(height: min(size.content ?? available, available))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            size.available = FittedScrollSize.availableHeight(visibleHeights: FittedScrollSize.screenHeights)
        }
    }
}

@MainActor
final class FittedScrollSize: ObservableObject {
    @Published var content: CGFloat?
    @Published var available = availableHeight(visibleHeights: screenHeights)

    static var screenHeights: [CGFloat] { NSScreen.screens.map(\.visibleFrame.height) }

    /// The room under the title bar on the smallest screen, because the window can move to any of
    /// them. Without a screen the smallest Mac display counts.
    static func availableHeight(visibleHeights: [CGFloat]) -> CGFloat {
        let frame = CGRect(x: 0, y: 0, width: 480, height: visibleHeights.min() ?? 600)
        return NSWindow.contentRect(forFrameRect: frame, styleMask: [.titled, .closable]).height - 16
    }
}
