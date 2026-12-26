import Foundation

/// User-selectable browser sort key (`017`, Q11; data-model §2 `BrowserSortKey`).
public enum BrowserSortKey: String, Codable, CaseIterable, Equatable, Sendable {
    case name
    case dateModified
    case exifDate
    case fileSize
    case finderTag
}

/// Pure browser ordering (`017`, data-model §2 `BrowserSorter.sort`).
/// Containers always lead in natural order; media follow by key; ties break by natural name (FR-011).
public enum BrowserSorter {
    public static func sort(
        _ items: [BrowserItem],
        key: BrowserSortKey,
        ascending: Bool,
        naturalSortMode: NaturalSortMode,
        insideArchive: Bool = false
    ) -> [BrowserItem] {
        let effectiveKey: BrowserSortKey = insideArchive ? .name : key
        let effectiveAscending = insideArchive ? true : ascending
        let containers = items.filter { $0.kind.isContainer }
        let media = items.filter { !$0.kind.isContainer }

        let sortedContainers = NaturalFilenameComparator.sorted(containers, mode: naturalSortMode) { $0.name }
        let keyed = media.map { (item: $0, name: NaturalFilenameComparator.sortKey($0.name, mode: naturalSortMode)) }
        let sortedMedia = keyed.sorted { lhs, rhs in
            isOrderedBefore(lhs.item, lhs.name, rhs.item, rhs.name, key: effectiveKey, ascending: effectiveAscending)
        }.map(\.item)
        return sortedContainers + sortedMedia
    }

    /// Rank of the earliest Finder color in `FinderColorTag` order; `nil` when untagged (Q27).
    public static func tagRank(_ tags: Set<FinderColorTag>) -> Int? {
        FinderColorTag.allCases.firstIndex { tags.contains($0) }
    }

    private static func isOrderedBefore(
        _ lhs: BrowserItem,
        _ lhsName: NaturalSortKey,
        _ rhs: BrowserItem,
        _ rhsName: NaturalSortKey,
        key: BrowserSortKey,
        ascending: Bool
    ) -> Bool {
        let nameOrder = NaturalFilenameComparator.compare(lhsName, rhsName)
        let nameTie = nameOrder == .orderedAscending

        switch key {
        case .name:
            if nameOrder == .orderedSame { return lhs.id < rhs.id }
            return ascending ? nameOrder == .orderedAscending : nameOrder == .orderedDescending
        case .dateModified:
            return compareOptional(lhs.modifiedAt, rhs.modifiedAt, ascending: ascending) ?? nameTie
        case .exifDate:
            return compareOptional(lhs.captureDate ?? lhs.modifiedAt, rhs.captureDate ?? rhs.modifiedAt, ascending: ascending) ?? nameTie
        case .fileSize:
            return compareOptional(lhs.fileSize, rhs.fileSize, ascending: ascending) ?? nameTie
        case .finderTag:
            let l = tagRank(lhs.tags)
            let r = tagRank(rhs.tags)
            switch (l, r) {
            case (nil, nil): return nameTie
            case (nil, _): return false        // untagged always last
            case (_, nil): return true
            case (let lr?, let rr?):
                if lr != rr { return ascending ? lr < rr : lr > rr }
                if lhs.tags.count != rhs.tags.count { return lhs.tags.count > rhs.tags.count }
                return nameTie
            }
        }
    }

    /// `nil` result means "equal → fall through to the tie-break". Missing values sort last.
    private static func compareOptional<T: Comparable>(_ lhs: T?, _ rhs: T?, ascending: Bool) -> Bool? {
        switch (lhs, rhs) {
        case (nil, nil): return nil
        case (nil, _): return false
        case (_, nil): return true
        case (let l?, let r?):
            if l == r { return nil }
            return ascending ? l < r : l > r
        }
    }
}
