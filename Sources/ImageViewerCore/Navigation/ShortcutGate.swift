import Foundation

/// Commands routed through the single gate (`017`, contract C1).
public enum GalleryCommand: String, CaseIterable, Equatable, Sendable {
    case previousItem
    case nextItem
    case rowUp
    case rowDown
    case panUp
    case panDown
    case containerJumpPrevious
    case containerJumpNext
    case historyBack
    case historyForward
    case goUp
    case openFilter
    case toggleBrowser
}

public enum GateAccessMode: Equatable, Sendable {
    case singleFile
    case folder
    case archive
}

public enum GalleryViewMode: Equatable, Sendable {
    case browser
    case single
}

public struct ShortcutContext: Equatable, Sendable {
    public var isTrashOverlay: Bool
    public var isPasswordOverlay: Bool
    public var isRenameOverlay: Bool
    public var isTextInputFocused: Bool
    public var accessMode: GateAccessMode
    public var viewMode: GalleryViewMode
    public var isAtAuthorizedRoot: Bool
    public var isZoomedBeyondFit: Bool

    public init(
        isTrashOverlay: Bool = false,
        isPasswordOverlay: Bool = false,
        isRenameOverlay: Bool = false,
        isTextInputFocused: Bool = false,
        accessMode: GateAccessMode,
        viewMode: GalleryViewMode,
        isAtAuthorizedRoot: Bool = false,
        isZoomedBeyondFit: Bool = false
    ) {
        self.isTrashOverlay = isTrashOverlay
        self.isPasswordOverlay = isPasswordOverlay
        self.isRenameOverlay = isRenameOverlay
        self.isTextInputFocused = isTextInputFocused
        self.accessMode = accessMode
        self.viewMode = viewMode
        self.isAtAuthorizedRoot = isAtAuthorizedRoot
        self.isZoomedBeyondFit = isZoomedBeyondFit
    }

    public var hasBlockingFocus: Bool {
        isTrashOverlay || isPasswordOverlay || isRenameOverlay || isTextInputFocused
    }
}

public enum ShortcutDecision: Equatable, Sendable {
    case allow
    case deny
    /// Single-file mode: show the "Grant Folder Access…" hint instead (Q25).
    case needsFolderAccess
}

/// Single modal/focus/access-mode gate for every `017` shortcut (`017`, R9; data-model §4 `ShortcutGate`).
public enum ShortcutGate {
    public static func decide(_ command: GalleryCommand, context: ShortcutContext) -> ShortcutDecision {
        guard !context.hasBlockingFocus else { return .deny }

        switch command {
        case .rowUp, .rowDown:
            return context.viewMode == .browser ? .allow : .deny
        case .panUp, .panDown:
            return (context.viewMode == .single && context.isZoomedBeyondFit) ? .allow : .deny
        case .containerJumpPrevious, .containerJumpNext:
            return context.accessMode == .singleFile ? .needsFolderAccess : .allow
        case .goUp:
            if context.accessMode == .singleFile { return .needsFolderAccess }
            return context.isAtAuthorizedRoot ? .deny : .allow
        case .previousItem, .nextItem, .historyBack, .historyForward, .openFilter, .toggleBrowser:
            return .allow
        }
    }

    public static func allows(_ command: GalleryCommand, context: ShortcutContext) -> Bool {
        decide(command, context: context) == .allow
    }
}
