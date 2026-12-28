import AppKit
import ImageViewerCore
import SwiftUI

/// Toolbar width holder (no `@State` macro on the CLT SDK).
final class ToolbarWidthBox: ObservableObject {
    @Published var width: CGFloat = 1280
}

/// One custom top bar (`017`, FR-002, research R8): left controls, Back/Forward, breadcrumbs,
/// media summary, then Sort / Layout / Tag / Strip, collapsing in the Q23 order via
/// `ToolbarCollapsePlanner`. Back/Forward, Browser/Single and More never collapse.
public struct UnifiedToolbarView: View {
    @ObservedObject var model: MacViewerModel
    @ObservedObject var gallery: GalleryNavigationModel
    @ObservedObject var scan: ContainerScanCoordinator
    @StateObject private var box = ToolbarWidthBox()

    public static let height: CGFloat = 34

    public init(model: MacViewerModel) {
        self.model = model
        self.gallery = model.gallery
        self.scan = model.scanCoordinator
    }

    public var level: ToolbarCollapseLevel {
        ToolbarCollapsePlanner.level(forWidth: box.width, measured: model.toolbarMeasurements())
    }

    public var body: some View {
        let controls = ToolbarCollapsePlanner.visibleControls(at: level)
        HStack(spacing: 6) {
            leftControls
            Divider().frame(height: 18)
            breadcrumbs
                .layoutPriority(1)
            Spacer(minLength: 4)
            if controls.contains(.fullSummary) || controls.contains(.shortSummary) {
                Text(model.browserSelectionLabel ?? model.summaryText(model.mediaSummary, short: controls.contains(.shortSummary)))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityIdentifier("toolbar.summary")
                if scan.isReadingCaptureDates {
                    ProgressView().controlSize(.mini)
                        .tooltip(model.localized("sort.readingDates"))
                }
            }
            if controls.contains(.rightControls) {
                sortMenu
                layoutMenu
                tagMenu
                stripButton
            }
            moreMenu(controls: controls)
        }
        .padding(.horizontal, 8)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { box.width = $0 }
    }

    // MARK: Left

    private var leftControls: some View {
        HStack(spacing: 2) {
            iconButton("sidebar.left", key: "toolbar.sidebar") { model.toggleSidebar() }
            iconButton(model.viewMode == .browser ? "photo" : "square.grid.2x2", key: "toolbar.browserToggle") { model.toggleBrowserMode() }
            FavoritesToolbarMenu(model: model)
            iconButton("chevron.left", key: "toolbar.back") { Task { await model.navigateBack() } }
                .disabled(!gallery.history.canGoBack)
            iconButton("chevron.right", key: "toolbar.forward") { Task { await model.navigateForward() } }
                .disabled(!gallery.history.canGoForward)
        }
    }

    private func iconButton(_ symbol: String, key: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .tooltip(model.localized(key))
        .accessibilityLabel(model.localized(key))
    }

    // MARK: Breadcrumbs

    private var breadcrumbs: some View {
        HStack(spacing: 2) {
            let segments = model.breadcrumbSegments
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                if index > 0 {
                    Image(systemName: "chevron.compact.right").font(.caption2).foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                if segment.isLocked {
                    Label(LogRedactor.sanitize(segment.name), systemImage: "lock.fill")
                        .labelStyle(.titleOnly)
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .tooltip(model.localized("breadcrumb.locked"))
                } else {
                    Button(LogRedactor.sanitize(segment.name)) {
                        Task { await model.openBreadcrumb(segment) }
                    }
                    .buttonStyle(.borderless)
                    .font(segment.isCurrent ? .callout.weight(.semibold) : .callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .disabled(segment.isCurrent)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.localized("breadcrumb.label"))
    }

    // MARK: Right

    private var sortMenu: some View {
        Menu {
            ForEach(BrowserSortKey.allCases, id: \.self) { key in
                Button {
                    model.setBrowserSort(key: key, ascending: model.settings.browserSortAscending)
                } label: {
                    checkLabel(model.localized("sort.\(key.rawValue)"), model.settings.browserSortKey == key)
                }
            }
            Divider()
            Button { model.setBrowserSort(key: model.settings.browserSortKey, ascending: true) } label: {
                checkLabel(model.localized("sort.ascending"), model.settings.browserSortAscending)
            }
            Button { model.setBrowserSort(key: model.settings.browserSortKey, ascending: false) } label: {
                checkLabel(model.localized("sort.descending"), !model.settings.browserSortAscending)
            }
            Divider()
            Section(model.localized("sort.nameOrder")) {
                ForEach(NaturalSortMode.allCases, id: \.self) { mode in
                    Button { model.setNameSortMode(mode) } label: {
                        checkLabel(model.localized("sort.\(mode.rawValue)"), model.settings.naturalSortMode == mode)
                    }
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .tooltip(model.localized("toolbar.sort"))
        .accessibilityLabel(model.localized("toolbar.sort"))
    }

    private var layoutMenu: some View {
        Menu {
            ForEach(BrowserLayoutStyle.allCases, id: \.self) { style in
                Button { model.updateGallerySettings { $0.browserLayoutStyle = style } } label: {
                    checkLabel(model.localized("browser.\(style.rawValue)"), model.settings.browserLayoutStyle == style)
                }
            }
        } label: {
            Image(systemName: "rectangle.3.group")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .tooltip(model.localized("toolbar.layout"))
        .accessibilityLabel(model.localized("toolbar.layout"))
    }

    private var tagMenu: some View {
        Menu {
            ForEach(FinderColorTag.allCases, id: \.self) { color in
                Button { model.toggleTagFilter(color) } label: {
                    checkLabel(model.localized("tag.\(color.rawValue)"), model.tagFilter.selectedColors.contains(color))
                }
            }
            Divider()
            Button(model.localized("toolbar.clearTags")) { model.clearTagFilter() }
                .disabled(!model.tagFilter.isActive)
        } label: {
            Image(systemName: model.tagFilter.isActive ? "tag.fill" : "tag")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .tooltip(model.localized("toolbar.tags"))
        .accessibilityLabel(model.localized("toolbar.tags"))
    }

    private var stripButton: some View {
        iconButton("rectangle.bottomthird.inset.filled", key: "toolbar.strip") { model.cycleThumbnailStripMode() }
    }

    /// Always visible; holds whatever the current level hid (Q23).
    private func moreMenu(controls: Set<ToolbarControl>) -> some View {
        Menu {
            if !controls.contains(.fullSummary) {
                Text(model.summaryText(model.mediaSummary, short: false))
            }
            if !controls.contains(.rightControls) {
                Menu(model.localized("toolbar.sort")) {
                    ForEach(BrowserSortKey.allCases, id: \.self) { key in
                        Button(model.localized("sort.\(key.rawValue)")) { model.setBrowserSort(key: key, ascending: model.settings.browserSortAscending) }
                    }
                }
                Menu(model.localized("toolbar.layout")) {
                    ForEach(BrowserLayoutStyle.allCases, id: \.self) { style in
                        Button(model.localized("browser.\(style.rawValue)")) { model.updateGallerySettings { $0.browserLayoutStyle = style } }
                    }
                }
                Menu(model.localized("toolbar.tags")) {
                    ForEach(FinderColorTag.allCases, id: \.self) { color in
                        Button(model.localized("tag.\(color.rawValue)")) { model.toggleTagFilter(color) }
                    }
                }
                Button(model.localized("toolbar.strip")) { model.cycleThumbnailStripMode() }
            }
            Button(model.localized("menu.goUp")) { Task { await model.goUp() } }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .tooltip(model.localized("toolbar.more"))
        .accessibilityLabel(model.localized("toolbar.more"))
    }

    @ViewBuilder
    private func checkLabel(_ title: String, _ checked: Bool) -> some View {
        if checked {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }
}

extension MacViewerModel {
    /// Breadcrumbs capped at the authorized root (locked above it); a single file shows its name.
    public var breadcrumbSegments: [BreadcrumbSegment] {
        if let location = currentContainer {
            if let shown = shownPlace {
                return location.canonicalBreadcrumb(canonicalRoot: shown.root)
            }
            if let root = authorizedParentRootURL {
                return location.breadcrumb(authorizedRoot: root)
            }
        }
        guard let entry = session.currentEntry else { return [] }
        return [BreadcrumbSegment(name: (entry.id as NSString).lastPathComponent, location: nil, isLocked: false, isCurrent: true)]
    }

    public func openBreadcrumb(_ segment: BreadcrumbSegment) async {
        guard !segment.isLocked, !segment.isCurrent, let location = segment.location else { return }
        await openContainer(location, origin: .user)
    }

    /// Estimated group widths for `ToolbarCollapsePlanner` (deterministic, testable).
    public func toolbarMeasurements() -> ToolbarMeasurements {
        let crumbs = breadcrumbSegments
        let crumbWidth = crumbs.reduce(CGFloat(0)) { $0 + CGFloat(min($1.name.count, 40)) * 7 + 16 }
        return ToolbarMeasurements(
            alwaysVisible: 5 * 26 + 40 + 16,
            summaryFull: CGFloat(summaryText(mediaSummary, short: false).count) * 6.5 + 12,
            summaryShort: CGFloat(summaryText(mediaSummary, short: true).count) * 6.5 + 12,
            breadcrumbsFull: crumbWidth,
            breadcrumbsMinimum: min(crumbWidth, 120),
            rightControls: 4 * 30
        )
    }
}

/// Brief localized notice (boundary hint, "No more images", opened target) over the content.
struct GalleryNoticeOverlay: View {
    @ObservedObject var gallery: GalleryNavigationModel

    var body: some View {
        VStack {
            Spacer()
            if let notice = gallery.notice {
                Text(notice.text)
                    .font(.callout)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 28)
                    .transition(.opacity)
                    .accessibilityHidden(true)  // announced via AccessibilityAnnouncer
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.15), value: gallery.notice)
    }
}
