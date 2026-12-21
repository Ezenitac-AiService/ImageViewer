import Foundation

/// Focusable action buttons inside the custom Trash confirmation modal (`Q2: A`, `Q4: A`).
public enum TrashConfirmationButton: String, Codable, Equatable, Sendable {
    case cancel
    case moveToTrash

    /// Strictly toggles between `.cancel` and `.moveToTrash` for `←`/`→` navigation.
    public func toggled() -> TrashConfirmationButton {
        self == .cancel ? .moveToTrash : .cancel
    }
}

/// Immutable target snapshot captured when the Trash confirmation overlay opens (`E1`).
/// Prevents slideshow or background navigation from deleting the wrong image.
public struct TrashConfirmationState: Equatable, Sendable {
    public let entryID: String
    public let url: URL
    public let sanitizedDisplayName: String
    public var focusedButton: TrashConfirmationButton
    public var rememberChoice: Bool

    public init(
        entryID: String,
        url: URL,
        focusedButton: TrashConfirmationButton = .cancel,
        rememberChoice: Bool = false
    ) {
        self.entryID = entryID
        self.url = url
        self.sanitizedDisplayName = LogRedactor.sanitize(entryID)
        self.focusedButton = focusedButton
        self.rememberChoice = rememberChoice
    }
}

/// Single reversible Trash record kept per active folder session for `⌘Z` Undo (`Q3: A`).
public struct LastTrashedRecord: Equatable, Sendable {
    public let entry: ImageEntry
    public let originalIndex: Int
    public let originalURL: URL
    public let trashedURL: URL
    public let isSingleFileMode: Bool

    public init(
        entry: ImageEntry,
        originalIndex: Int,
        originalURL: URL,
        trashedURL: URL,
        isSingleFileMode: Bool
    ) {
        self.entry = entry
        self.originalIndex = originalIndex
        self.originalURL = originalURL
        self.trashedURL = trashedURL
        self.isSingleFileMode = isSingleFileMode
    }
}

/// Categorized Trash/Undo errors mapped to localized `ko`/`en` diagnostics (`R1`, `R2`, `S1`, `S3`).
public enum TrashDeletionError: Error, Equatable, Sendable {
    case outsideAuthorizedRoot
    case trashUnsupportedOnVolume
    case permissionDenied
    case fileMissing
    case undoCollision
    case undoRequiresFinder
    case failed
}
