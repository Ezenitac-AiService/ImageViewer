import AppKit
import SwiftUI

/// What macOS puts over the top of a fullscreen window. With the pointer at the top of the screen the menu bar comes,
/// which takes the pointer out of the window on a display with a notch, and then the title bar moves down over the
/// content and stays there until the pointer is well below it (`019` T197).
struct FullscreenTopChrome: Equatable {
    /// The top `12 pt` of the content and everything above them: tab bar, title bar, and menu bar.
    var isPointerAtTop = false
    /// How much of the content the title bar covers.
    var covered: CGFloat = 0

    static let hoverHeight: CGFloat = 12
}

extension FullscreenTopChrome {
    /// All in the coordinates of the screens.
    init(pointer: CGPoint, content: CGRect, screen: CGRect, titleBar: CGRect?) {
        // The top edge itself counts, because the pointer stops there.
        isPointerAtTop = (content.minX...content.maxX).contains(pointer.x)
            && (content.maxY - Self.hoverHeight...max(content.maxY, screen.maxY)).contains(pointer.y)
        covered = titleBar.map { max(0, content.maxY - max($0.minY, content.minY)) } ?? 0
    }

    /// `nil` when the window is not in front of the user.
    @MainActor init?(window: NSWindow?) {
        guard let window, window.isVisible, window.isOnActiveSpace, let content = window.contentView, let screen = window.screen else { return nil }
        self.init(pointer: NSEvent.mouseLocation, content: window.convertToScreen(content.convert(content.bounds, to: nil)),
                  screen: screen.frame, titleBar: Self.titleBar(of: window))
    }

    /// The bar with the buttons of the window and the tabs. In fullscreen macOS moves it into a window of its own and
    /// tells nobody where it is, so it is looked up by the name of its class. Without it nothing counts as covered.
    @MainActor static func titleBar(of window: NSWindow) -> CGRect? {
        var view = window.standardWindowButton(.closeButton)?.superview
        while let bar = view {
            if NSStringFromClass(type(of: bar)).contains("TitlebarContainer") {
                return bar.window?.convertToScreen(bar.convert(bar.bounds, to: nil))
            }
            view = bar.superview
        }
        return nil
    }
}

extension MacViewerModel {
    /// Called when the pointer moves and when a tab comes to the front. The title bar also moves while the pointer
    /// rests, and nothing reports that, so this goes on looking for as long as the toolbar is shown.
    func followTopChrome() {
        guard topChromeTask == nil, updateTopChrome() else { return }
        topChromeTask = Task { [weak self] in
            repeat { try? await Task.sleep(for: .milliseconds(16)) } while !Task.isCancelled && self?.updateTopChrome() == true
            self?.topChromeTask = nil
        }
    }

    private func updateTopChrome() -> Bool {
        let now = isFullscreen && !isTabHidden ? readTopChrome() : nil
        if topChrome != now ?? .init() { topChrome = now ?? .init() }
        return now != nil && shouldShowTopChrome
    }
}

/// Gives the bars at the top less room than they are high. The rest of them lies over what comes below.
struct TopChromeLayout: Layout {
    enum Room: Equatable {
        case all, none
        case without(CGFloat)
    }

    var room: Room

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard var size = subviews.first?.sizeThatFits(proposal) else { return .zero }
        switch room {
        case .all: break
        case .none: size.height = 0
        case .without(let covered): size.height = max(0, size.height - covered)
        }
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: proposal)
    }
}
