import Foundation

/// The settings fields each window or tab keeps for itself (`019`, FR-001/FR-001a, data-model §1).
/// Every other field of `AppSettings` belongs to the whole app.
public struct SessionViewOptions: Equatable, Sendable {
    public var sortKey: BrowserSortKey
    public var sortAscending: Bool
    public var layoutStyle: BrowserLayoutStyle
    public var cardSize: Double
    public var locks: ViewLockState
    public var isRecursive: Bool
    public var pageLayoutMode: PageLayoutMode
    public var readingDirection: ReadingDirection
    public var spreadPairingOffset: SpreadPairingOffset

    /// The saved settings are the starting values of a new window or tab.
    public init(defaults: AppSettings) {
        sortKey = defaults.browserSortKey
        sortAscending = defaults.browserSortAscending
        layoutStyle = defaults.browserLayoutStyle
        cardSize = defaults.thumbnailCardSize
        locks = ViewLockState(settings: defaults)
        isRecursive = defaults.recursiveSubfoldersEnabled
        pageLayoutMode = defaults.pageLayoutMode
        readingDirection = defaults.readingDirection
        spreadPairingOffset = defaults.spreadPairingOffset
    }

    /// `settings` with this session's own fields laid over it.
    public func overlay(on settings: AppSettings) -> AppSettings {
        var result = settings
        result.browserSortKey = sortKey
        result.browserSortAscending = sortAscending
        result.browserLayoutStyle = layoutStyle
        result.thumbnailCardSize = cardSize  // clamped by `AppSettings`
        locks.write(to: &result)
        result.recursiveSubfoldersEnabled = isRecursive
        result.pageLayoutMode = pageLayoutMode
        result.readingDirection = readingDirection
        result.spreadPairingOffset = spreadPairingOffset
        return result
    }

    /// Takes over only the fields that differ between `old` and `new`.
    public mutating func adopt(changesFrom old: SessionViewOptions, to new: SessionViewOptions) {
        if new.sortKey != old.sortKey { sortKey = new.sortKey }
        if new.sortAscending != old.sortAscending { sortAscending = new.sortAscending }
        if new.layoutStyle != old.layoutStyle { layoutStyle = new.layoutStyle }
        if new.cardSize != old.cardSize { cardSize = new.cardSize }
        if new.locks != old.locks { locks = new.locks }
        if new.isRecursive != old.isRecursive { isRecursive = new.isRecursive }
        if new.pageLayoutMode != old.pageLayoutMode { pageLayoutMode = new.pageLayoutMode }
        if new.readingDirection != old.readingDirection { readingDirection = new.readingDirection }
        if new.spreadPairingOffset != old.spreadPairingOffset { spreadPairingOffset = new.spreadPairingOffset }
    }
}
