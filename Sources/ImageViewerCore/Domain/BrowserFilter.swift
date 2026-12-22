import Foundation

/// Media-kind predicate of the `⌘F` bar (`017`, data-model §2 `BrowserFilter.kind`).
public enum MediaKindFilter: String, Codable, CaseIterable, Equatable, Sendable {
    case all
    case images
    case videos
}

/// Pure `⌘F` filter (`017`, R6, Q7/Q20). Its result is the single navigation set.
public struct BrowserFilter: Equatable, Sendable {
    public var text: String {
        didSet { foldedText = BrowserItem.foldedSearchKey(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
    public var tags: TagFilterState
    public var kind: MediaKindFilter
    public private(set) var foldedText: String

    public init(text: String = "", tags: TagFilterState = TagFilterState(), kind: MediaKindFilter = .all) {
        self.text = text
        self.tags = tags
        self.kind = kind
        self.foldedText = BrowserItem.foldedSearchKey(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public var isActive: Bool {
        !foldedText.isEmpty || tags.isActive || kind != .all
    }

    public func matches(_ item: BrowserItem) -> Bool {
        if item.kind.isContainer {
            // Containers match by name only (Q20).
            return foldedText.isEmpty || item.searchKey.contains(foldedText)
        }
        return matchesMedia(searchKey: item.searchKey, isVideo: item.kind == .video, tags: item.tags)
    }

    /// Media predicate over a pre-folded name (`R6`: no per-keystroke folding of every entry).
    public func matchesMedia(searchKey: String, isVideo: Bool, tags itemTags: Set<FinderColorTag>) -> Bool {
        if !foldedText.isEmpty, !searchKey.contains(foldedText) { return false }
        guard tags.matches(entryTags: itemTags) else { return false }
        switch kind {
        case .all: return true
        case .images: return !isVideo
        case .videos: return isVideo
        }
    }

    public func apply(_ items: [BrowserItem]) -> [BrowserItem] {
        guard isActive else { return items }
        return items.filter(matches)
    }
}
