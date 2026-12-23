import Foundation

/// Multi-selection in the gallery browser (`018` US4, data-model.md §5, contract C6).
///
/// Invariants: `ids` is ordered and unique; `anchor` is `nil` or a member of `ids`.
public struct BrowserSelection: Equatable, Sendable {
    public private(set) var ids: [String] = []
    public private(set) var anchor: String?

    public init() {}

    public var isEmpty: Bool { ids.isEmpty }
    public var count: Int { ids.count }

    public func contains(_ id: String) -> Bool { ids.contains(id) }

    /// `⌘`-click: adds or removes `id`; the anchor moves to it (or drops when it leaves).
    public mutating func toggle(_ id: String) {
        if let index = ids.firstIndex(of: id) {
            ids.remove(at: index)
            anchor = ids.last
        } else {
            ids.append(id)
            anchor = id
        }
    }

    /// `Shift`-click: selects the anchor…`id` range, inclusive, in visible order. Without an
    /// anchor (or with one no longer visible) it behaves like `toggle`.
    public mutating func extend(to id: String, in visibleOrder: [String]) {
        guard let anchor, let from = visibleOrder.firstIndex(of: anchor),
              let to = visibleOrder.firstIndex(of: id) else {
            toggle(id)
            return
        }
        let range = from <= to ? from...to : to...from
        let members = Set(visibleOrder[range])
        var result = ids.filter { !members.contains($0) }
        result.append(contentsOf: visibleOrder[range])
        ids = Self.unique(result)
        self.anchor = anchor
    }

    /// `⌘A`: every visible item; the anchor stays when it is still a member.
    public mutating func selectAll(_ visibleOrder: [String]) {
        ids = Self.unique(visibleOrder)
        if let anchor, !ids.contains(anchor) { self.anchor = nil }
    }

    public mutating func clear() {
        ids = []
        anchor = nil
    }

    /// Drops IDs no longer visible (after filtering), keeping the invariants.
    public mutating func retain(only visibleIDs: [String]) {
        let visible = Set(visibleIDs)
        ids = ids.filter { visible.contains($0) }
        if let anchor, !visible.contains(anchor) { self.anchor = nil }
    }

    /// Follows items that were renamed (their new ID) or are gone (`nil`), in place (`019` T103).
    public mutating func update(_ newID: (String) -> String?) {
        ids = Self.unique(ids.compactMap(newID))
        anchor = anchor.flatMap(newID)
    }

    /// The selected IDs in the given visible order.
    public func ordered(by visibleOrder: [String]) -> [String] {
        let set = Set(ids)
        return visibleOrder.filter { set.contains($0) }
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }
}
