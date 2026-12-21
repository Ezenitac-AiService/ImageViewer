import AppKit
import ImageViewerCore
import SwiftUI

/// Clean-room responsive Grid / multi-column `LazyVStack` Waterfall thumbnail browser (`013`).
/// Never uses eager custom SwiftUI `Layout` (`P1`). Single-click opens immediately (`Q2: A`).
public struct ThumbnailBrowserView: View {
    @ObservedObject var model: MacViewerModel
    @ObservedObject var coordinator: ThumbnailCoordinator

    public init(model: MacViewerModel, coordinator: ThumbnailCoordinator) {
        self.model = model
        self.coordinator = coordinator
    }

    public var body: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 10
            let padding: CGFloat = 12
            let availableWidth = max(120, proxy.size.width - padding * 2)
            let colCount = MasonryColumnDistributor.columnCount(forWidth: Double(availableWidth))
            let totalSpacing = spacing * CGFloat(max(0, colCount - 1))
            let columnWidth = max(60, (availableWidth - totalSpacing) / CGFloat(colCount))

            ScrollView(.vertical, showsIndicators: true) {
                let visibleEntries = model.filteredEntries.map(\.entry)
                if model.settings.browserLayoutStyle == .waterfall {
                    let ratios = aspectRatios()
                    let columns = MasonryColumnDistributor.distribute(
                        entries: visibleEntries,
                        aspectRatios: ratios,
                        columnCount: colCount,
                        columnWidth: Double(columnWidth),
                        spacing: Double(spacing)
                    )
                    HStack(alignment: .top, spacing: spacing) {
                        ForEach(Array(columns.enumerated()), id: \.offset) { _, colEntries in
                            LazyVStack(spacing: spacing) {
                                ForEach(colEntries) { entry in
                                    let ratio = ratios[entry.id] ?? 1.0
                                    let cardHeight = max(60, min(columnWidth * 2.5, columnWidth / CGFloat(max(0.25, ratio))))
                                    cardView(for: entry, width: columnWidth, height: cardHeight)
                                }
                            }
                        }
                    }
                    .padding(padding)
                } else {
                    let gridColumns = Array(repeating: GridItem(.fixed(columnWidth), spacing: spacing), count: colCount)
                    LazyVGrid(columns: gridColumns, spacing: spacing) {
                        ForEach(visibleEntries) { entry in
                            cardView(for: entry, width: columnWidth, height: columnWidth)
                        }
                    }
                    .padding(padding)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func aspectRatios() -> [String: Double] {
        var map: [String: Double] = [:]
        for (key, img) in coordinator.images where img.size.height > 0 {
            map[key] = Double(img.size.width / img.size.height)
        }
        return map
    }

    @ViewBuilder
    private func cardView(for entry: ImageEntry, width: CGFloat, height: CGFloat) -> some View {
        let isSelected = (model.session.currentEntry?.id == entry.id)
        let safeName = LogRedactor.sanitize(entry.id)

        Button {
            if let idx = model.session.entries.firstIndex(where: { $0.id == entry.id }) {
                model.openEntryFromBrowser(at: idx)
            }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.secondary.opacity(0.14))
                if let thumb = coordinator.images[entry.id] {
                    Image(nsImage: thumb)
                        .resizable()
                        .scaledToFill()
                        .frame(width: width, height: height)
                        .clipped()
                        .cornerRadius(8)
                } else if coordinator.states[entry.id] == .failedPlaceholder {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundColor(.secondary)
                        .accessibilityLabel(model.localized("thumbnail.placeholder"))
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(width: width, height: height)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2.5)
            )
            .overlay(alignment: .topTrailing) {
                if let tags = model.entryTags[entry.id], !tags.isEmpty {
                    Text("●")
                        .font(.caption2)
                        .foregroundColor(.accentColor)
                        .padding(4)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if entry.mediaKind == .video {
                    Image(systemName: "play.circle.fill")
                        .font(.callout)
                        .foregroundColor(.white)
                        .shadow(radius: 3)
                        .padding(6)
                }
            }
        }
        .buttonStyle(.plain)
        .help(safeName)
        .accessibilityLabel(safeName)
        .onAppear {
            coordinator.requestThumbnail(for: entry)
        }
        .onDisappear {
            coordinator.cancelThumbnail(for: entry.id)
        }
    }
}
