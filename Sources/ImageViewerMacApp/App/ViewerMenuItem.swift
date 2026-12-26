import ImageViewerCore

/// The menu items that act on the shown tab and have no rule of their own in `canPerform` or `ShortcutGate`
/// (`019` T137, contract C2). The menu bar and the tests ask the same function.
enum ViewerMenuItem: CaseIterable, Sendable {
    case filterUntagged, clearTagFilter
    case filter, slideshow, sidebar, infoHUD
    case zoomIn, zoomOut, fitToWindow, actualSize, rotateClockwise, rotateCounterClockwise
    case thumbnailStrip, hdrDisplay, browserMode
}

extension MacViewerModel {
    /// None of them while a prompt is open: the keyboard focus of the prompt is no protection, because a menu
    /// item gets its shortcut first (research R15).
    func allows(_ item: ViewerMenuItem) -> Bool {
        guard !hasOpenPrompt else { return false }
        switch item {
        case .clearTagFilter:
            return tagFilter.isActive
        case .filter:
            return isFilterBarVisible || ShortcutGate.allows(.openFilter, context: shortcutContext)
        case .slideshow:
            return !isMessageButtonFocused && !isTextInputFocused && (session.canNavigateSiblings || session.currentEntry?.mediaKind == .video)
        case .filterUntagged, .sidebar, .infoHUD, .zoomIn, .zoomOut, .fitToWindow, .actualSize,
             .rotateClockwise, .rotateCounterClockwise, .thumbnailStrip, .hdrDisplay, .browserMode:
            return true
        }
    }
}
