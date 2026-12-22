import Foundation

/// One Back/Forward stop (`017`, data-model §4 `HistoryEntry`).
public struct HistoryEntry: Equatable, Sendable {
    public let location: ContainerLocation
    public var scrollAnchorID: String?
    public var selectedItemID: String?

    public init(location: ContainerLocation, scrollAnchorID: String? = nil, selectedItemID: String? = nil) {
        self.location = location
        self.scrollAnchorID = scrollAnchorID
        self.selectedItemID = selectedItemID
    }
}

/// Per-window, memory-only Back/Forward history capped at 50 entries combined (`017`, Q10;
/// data-model §4 `NavigationHistory.entries`, `NavigationHistory.cursor`). Never persisted.
public struct NavigationHistory: Equatable, Sendable {
    public static let capacity = 50

    public private(set) var entries: [HistoryEntry] = []
    /// Index of the current entry; `-1` when empty.
    public private(set) var cursor: Int = -1

    public init() {}

    public var current: HistoryEntry? {
        entries.indices.contains(cursor) ? entries[cursor] : nil
    }

    public var canGoBack: Bool { cursor > 0 }
    public var canGoForward: Bool { cursor >= 0 && cursor < entries.count - 1 }

    /// Records a new location; truncates the Forward tail and evicts the oldest entry beyond capacity.
    public mutating func push(_ entry: HistoryEntry) {
        if cursor < entries.count - 1 {
            entries.removeSubrange((cursor + 1)...)
        }
        if let current, current.location == entry.location {
            entries[cursor] = entry
            return
        }
        entries.append(entry)
        if entries.count > Self.capacity {
            entries.removeFirst(entries.count - Self.capacity)
        }
        cursor = entries.count - 1
    }

    /// Saves the scroll anchor / selection of the current entry before leaving it.
    public mutating func updateCurrent(scrollAnchorID: String?, selectedItemID: String?) {
        guard entries.indices.contains(cursor) else { return }
        entries[cursor].scrollAnchorID = scrollAnchorID
        entries[cursor].selectedItemID = selectedItemID
    }

    /// Moves back to the nearest valid entry, skipping invalid ones (outside root / unresolvable).
    public mutating func back(isValid: (HistoryEntry) -> Bool) -> HistoryEntry? {
        var index = cursor - 1
        while index >= 0 {
            if isValid(entries[index]) {
                cursor = index
                return entries[index]
            }
            index -= 1
        }
        return nil
    }

    public mutating func forward(isValid: (HistoryEntry) -> Bool) -> HistoryEntry? {
        var index = cursor + 1
        while index < entries.count {
            if isValid(entries[index]) {
                cursor = index
                return entries[index]
            }
            index += 1
        }
        return nil
    }
}
