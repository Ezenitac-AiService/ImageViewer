import AppKit
import Combine
import ImageViewerCore
import SwiftUI

/// Clean-room Grid / Waterfall / Justified gallery browser (`013`, `017` US2).
/// Rows and columns are virtualized `LazyVStack`s; no eager custom `Layout` (`P1`).
/// Frames come from `BrowserLayoutFrames`, the same source `↑`/`↓` navigation uses.
public struct ThumbnailBrowserView: View {
    @ObservedObject var model: MacViewerModel
    @ObservedObject var coordinator: ThumbnailCoordinator
    @ObservedObject var scan: ContainerScanCoordinator
    /// Aspect ratios coalesced to at most one relayout per 100 ms (research R3).
    @StateObject private var ratios = AspectRatioSnapshot()

    private let padding: CGFloat = 12

    public init(model: MacViewerModel, coordinator: ThumbnailCoordinator) {
        self.model = model
        self.coordinator = coordinator
        self.scan = model.scanCoordinator
    }

    public var body: some View {
        VStack(spacing: 0) {
            sizeBar
            Divider()
            GeometryReader { proxy in
                let width = max(120, proxy.size.width - padding * 2)
                let items = itemsWithSnapshotRatios()
                let frames = model.browserFrames(for: items, width: width)
                ScrollViewReader { reader in
                    ScrollView(.vertical, showsIndicators: true) {
                        content(items: items, frames: frames, width: width)
                            .padding(padding)
                            .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .topLeading)
                            .contentShape(Rectangle())
                            // C6: a click on empty space clears the selection.
                            .onTapGesture { model.clearBrowserSelection() }
                    }
                    .onChange(of: model.browserSelectedID) { _, id in
                        if let id { withAnimation(.easeOut(duration: 0.12)) { reader.scrollTo(id, anchor: .center) } }
                    }
                    // Q22: the one-time capture-date re-sort keeps the selection visible.
                    .onChange(of: model.captureDateResortCount) { _, _ in
                        if let id = model.browserHighlightedID { reader.scrollTo(id, anchor: .center) }
                    }
                }
                .onAppear { model.browserContentWidth = width }
                .onChange(of: width) { _, newWidth in model.browserContentWidth = newWidth }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(coordinator.$images.throttle(for: .milliseconds(100), scheduler: RunLoop.main, latest: true)) { images in
            var ratios: [String: Double] = [:]
            for (id, image) in images where image.size.height > 0 {
                ratios[id] = Double(image.size.width / image.size.height)
            }
            if ratios != self.ratios.values { self.ratios.values = ratios }
        }
    }

    private var sizeBar: some View {
        HStack(spacing: 8) {
            Spacer()
            Image(systemName: "photo").imageScale(.small).foregroundStyle(.secondary)
            Slider(
                value: Binding(
                    get: { model.settings.thumbnailCardSize },
                    set: { value in model.updateGallerySettings { $0.thumbnailCardSize = value.rounded() } }
                ),
                in: AppSettings.minThumbnailCardSize...AppSettings.maxThumbnailCardSize
            )
            .frame(width: 140)
            .controlSize(.small)
            .accessibilityLabel(model.localized("browser.cardSize"))
            Image(systemName: "photo").imageScale(.large).foregroundStyle(.secondary)
        }
        .padding(.horizontal, padding)
        .padding(.vertical, 5)
    }

    private func itemsWithSnapshotRatios() -> [BrowserItem] {
        model.browserItems.map { item in
            guard !item.kind.isContainer else { return item }
            var copy = item
            copy.aspectRatio = ratios.values[item.id]
            return copy
        }
    }

    @ViewBuilder
    private func content(items: [BrowserItem], frames: [CGRect], width: CGFloat) -> some View {
        let spacing = MacViewerModel.browserSpacing
        switch model.settings.browserLayoutStyle {
        case .waterfall:
            let columnCount = BrowserLayoutFrames.columnCount(containerWidth: width, cardSize: CGFloat(model.settings.thumbnailCardSize), spacing: spacing)
            let columns = BrowserLayoutFrames.waterfallColumns(frames: frames, columnCount: columnCount, spacing: spacing)
                .enumerated()
                .map { CardGroup(id: $0.offset, cards: Self.placed($0.element, items: items, frames: frames)) }
                .filter { !$0.cards.isEmpty }
            HStack(alignment: .top, spacing: spacing) {
                ForEach(columns) { column in
                    LazyVStack(spacing: spacing) {
                        ForEach(column.cards) { card($0.item, frame: $0.frame) }
                    }
                    .frame(width: column.cards[0].frame.width)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .grid, .justified:
            let rows = Self.rowRanges(frames: frames)
                .map { CardGroup(id: $0.lowerBound, cards: Self.placed(Array($0), items: items, frames: frames)) }
            LazyVStack(alignment: .leading, spacing: spacing) {
                ForEach(rows) { row in
                    HStack(alignment: .top, spacing: spacing) {
                        ForEach(row.cards) { card($0.item, frame: $0.frame) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Rows and columns carry their cards by value. SwiftUI may re-evaluate an old row after the
    /// list has shrunk, so looking cards up by index there would read out of range.
    private struct PlacedCard: Identifiable {
        let item: BrowserItem
        let frame: CGRect
        var id: String { item.id }
    }

    private struct CardGroup: Identifiable {
        let id: Int
        let cards: [PlacedCard]
    }

    private static func placed(_ indexes: [Int], items: [BrowserItem], frames: [CGRect]) -> [PlacedCard] {
        indexes.map { PlacedCard(item: items[$0], frame: frames[$0]) }
    }

    /// Consecutive frames sharing a top edge form one rendered row.
    static func rowRanges(frames: [CGRect]) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start = 0
        for i in frames.indices where i > 0 && abs(frames[i].minY - frames[start].minY) > 0.5 {
            ranges.append(start..<i)
            start = i
        }
        if !frames.isEmpty { ranges.append(start..<frames.count) }
        return ranges
    }

    private func card(_ item: BrowserItem, frame: CGRect) -> some View {
        let content = BrowserCardContent(
            item: item,
            thumbnail: item.kind.isContainer ? scan.archiveCovers[item.id] : coordinator.images[item.id],
            isFailed: coordinator.states[item.id] == .failedPlaceholder,
            folderPreviews: scan.folderPreviews[item.id] ?? [],
            archiveState: scan.archiveStates[item.id],
            durationSeconds: scan.videoDurations[item.id],
            isSelected: model.browserHighlightedID == item.id,
            isMultiSelected: model.browserSelection.contains(item.id)
        )
        let scale = Double(NSScreen.main?.backingScaleFactor ?? 2)
        let pixels = ThumbnailSizeBucket.pixelSize(forCardSize: Double(max(frame.width, frame.height)), scale: scale)
        return Button {
            // C6: `⌘` toggles, `Shift` extends, a plain click clears and opens (`017` Q4).
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if flags.isSuperset(of: [.command, .option]) { return model.openInNewTab([item]) }  // `019` FR-006
            Task {
                await model.browserClick(item, command: flags.contains(.command), shift: flags.contains(.shift))
            }
        } label: {
            BrowserCardView(
                content: content,
                width: frame.width,
                imageHeight: frame.height,
                showMetadataLine: model.settings.showCardMetadataLine,
                folderPreviewStyle: model.settings.folderPreviewStyle,
                locale: model.settings.locale,
                localize: model.localized
            )
        }
        .buttonStyle(.plain)
        .overlay(WheelClickArea { model.openInNewTab([item]) })
        .tooltip(LogRedactor.sanitize(item.name))
        .contextMenu { BrowserCardContextMenu(model: model, item: item) }
        .popover(
            isPresented: Binding(
                get: { model.selectionInfo != nil && model.selectionInfoAnchorID == item.id },
                set: { if !$0 { model.closeSelectionInfo() } }
            ),
            arrowEdge: .bottom
        ) {
            if let info = model.selectionInfo {
                SelectionInfoPopover(summary: info, locale: model.settings.locale, localize: model.localized)
            }
        }
        .id(item.id)
        .requestsThumbnail(for: item.entry, pixelSize: pixels, profile: .browser, from: coordinator)
        .onAppear {
            if let entry = item.entry { scan.requestDuration(for: entry) }
        }
        .onChange(of: scan.durationEpoch) { _, _ in
            if let entry = item.entry { scan.requestDuration(for: entry) }
        }
    }
}

/// Coalesced aspect ratios driving relayout (`ObservableObject`, no `@State` macro needed).
final class AspectRatioSnapshot: ObservableObject {
    @Published var values: [String: Double] = [:]
}
