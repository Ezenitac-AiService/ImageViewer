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
    /// `W` (`018`, FR-010): same action and enable rule as `goUp`.
    case goUpKey
    /// `S` (`018`, FR-010): same action and enable rule as `historyBack`.
    case historyBackKey
    case openFilter
    case toggleBrowser
    /// `022` `Shift+Left` / `Shift+Right` (±5 s directional WebM keyframe seek, `C4`).
    case webmSeekBackward
    case webmSeekForward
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
    /// `018` New Folder from Selection name prompt (data-model §4).
    public var isNewFolderPromptOverlay: Bool
    /// `018` batch progress overlay (FR-015a, data-model §4).
    public var isBatchProgressOverlay: Bool
    /// `019` question before an address opens in the browser (FR-017).
    public var isAddressOverlay: Bool
    /// `022` focused WebM transport scrubber suppresses canvas `Left`/`Right` prev/next (`C4`).
    public var isWebMScrubberFocused: Bool
    public var accessMode: GateAccessMode
    public var viewMode: GalleryViewMode
    public var isAtAuthorizedRoot: Bool
    public var isZoomedBeyondFit: Bool

    public init(
        isTrashOverlay: Bool = false,
        isPasswordOverlay: Bool = false,
        isRenameOverlay: Bool = false,
        isTextInputFocused: Bool = false,
        isNewFolderPromptOverlay: Bool = false,
        isBatchProgressOverlay: Bool = false,
        isAddressOverlay: Bool = false,
        isWebMScrubberFocused: Bool = false,
        accessMode: GateAccessMode,
        viewMode: GalleryViewMode,
        isAtAuthorizedRoot: Bool = false,
        isZoomedBeyondFit: Bool = false
    ) {
        self.isTrashOverlay = isTrashOverlay
        self.isPasswordOverlay = isPasswordOverlay
        self.isRenameOverlay = isRenameOverlay
        self.isTextInputFocused = isTextInputFocused
        self.isNewFolderPromptOverlay = isNewFolderPromptOverlay
        self.isBatchProgressOverlay = isBatchProgressOverlay
        self.isAddressOverlay = isAddressOverlay
        self.isWebMScrubberFocused = isWebMScrubberFocused
        self.accessMode = accessMode
        self.viewMode = viewMode
        self.isAtAuthorizedRoot = isAtAuthorizedRoot
        self.isZoomedBeyondFit = isZoomedBeyondFit
    }

    public var hasBlockingFocus: Bool {
        isTrashOverlay || isPasswordOverlay || isRenameOverlay || isTextInputFocused
            || isNewFolderPromptOverlay || isBatchProgressOverlay || isAddressOverlay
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
        case .goUp, .goUpKey:
            if context.accessMode == .singleFile { return .needsFolderAccess }
            return context.isAtAuthorizedRoot ? .deny : .allow
        case .previousItem, .nextItem:
            return context.isWebMScrubberFocused ? .deny : .allow
        case .webmSeekBackward, .webmSeekForward:
            return context.viewMode == .single ? .allow : .deny
        case .historyBack, .historyBackKey, .historyForward, .openFilter, .toggleBrowser:
            return .allow
        }
    }

    public static func allows(_ command: GalleryCommand, context: ShortcutContext) -> Bool {
        decide(command, context: context) == .allow
    }
}
