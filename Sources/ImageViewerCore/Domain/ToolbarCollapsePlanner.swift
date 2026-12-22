import CoreGraphics
import Foundation

/// Narrow-width collapse levels of the unified toolbar, applied in this order (`017`, Q23).
public enum ToolbarCollapseLevel: Int, CaseIterable, Comparable, Sendable {
    case full
    case shortSummary
    case noSummary
    case truncatedBreadcrumbs
    case overflowRightControls

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

public enum ToolbarControl: Hashable, Sendable {
    case backForward
    case browserToggle
    case sidebarToggle
    case favorites
    case more
    case breadcrumbs
    case fullSummary
    case shortSummary
    /// Sort, Layout, Tag and Strip.
    case rightControls
}

/// Measured widths of the toolbar groups (points).
public struct ToolbarMeasurements: Equatable, Sendable {
    /// Back/Forward, Browser/Single, Sidebar, Favorites, More, and padding.
    public var alwaysVisible: CGFloat
    public var summaryFull: CGFloat
    public var summaryShort: CGFloat
    public var breadcrumbsFull: CGFloat
    public var breadcrumbsMinimum: CGFloat
    public var rightControls: CGFloat

    public init(alwaysVisible: CGFloat, summaryFull: CGFloat, summaryShort: CGFloat, breadcrumbsFull: CGFloat, breadcrumbsMinimum: CGFloat, rightControls: CGFloat) {
        self.alwaysVisible = alwaysVisible
        self.summaryFull = summaryFull
        self.summaryShort = summaryShort
        self.breadcrumbsFull = breadcrumbsFull
        self.breadcrumbsMinimum = breadcrumbsMinimum
        self.rightControls = rightControls
    }
}

/// Deterministic collapse planner (`017`, data-model §3, research R8).
public enum ToolbarCollapsePlanner {
    public static func level(forWidth width: CGFloat, measured m: ToolbarMeasurements) -> ToolbarCollapseLevel {
        let w = width.isFinite ? width : 0
        if w >= m.alwaysVisible + m.summaryFull + m.breadcrumbsFull + m.rightControls { return .full }
        if w >= m.alwaysVisible + m.summaryShort + m.breadcrumbsFull + m.rightControls { return .shortSummary }
        if w >= m.alwaysVisible + m.breadcrumbsFull + m.rightControls { return .noSummary }
        if w >= m.alwaysVisible + m.breadcrumbsMinimum + m.rightControls { return .truncatedBreadcrumbs }
        return .overflowRightControls
    }

    public static func visibleControls(at level: ToolbarCollapseLevel) -> Set<ToolbarControl> {
        var controls: Set<ToolbarControl> = [.backForward, .browserToggle, .sidebarToggle, .favorites, .more, .breadcrumbs]
        switch level {
        case .full: controls.formUnion([.fullSummary, .rightControls])
        case .shortSummary: controls.formUnion([.shortSummary, .rightControls])
        case .noSummary, .truncatedBreadcrumbs: controls.insert(.rightControls)
        case .overflowRightControls: break
        }
        return controls
    }
}
