import AppKit
import ImageViewerCore
import SwiftUI

/// Persistent `84 pt` horizontal bottom thumbnail strip (`64×64 pt` thumbnails, `FR-001`–`FR-009`).
public struct ThumbnailStripView: View {
    @ObservedObject var model: MacViewerModel
    @ObservedObject var coordinator: ThumbnailCoordinator

    public init(model: MacViewerModel, coordinator: ThumbnailCoordinator) {
        self.model = model
        self.coordinator = coordinator
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: true) {
                LazyHStack(spacing: 8) {
                    ForEach(model.filteredEntries, id: \.entry.id) { idx, entry in
                        let isSelected = (model.session.currentIndex == idx)
                        let safeName = LogRedactor.sanitize(entry.id)
                        Button {
                            model.selectEntry(at: idx)
                        } label: {
                            ZStack {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Color.secondary.opacity(0.15))
                                if let thumb = coordinator.images[entry.id] {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 64, height: 64)
                                        .clipped()
                                        .cornerRadius(6)
                                } else if coordinator.states[entry.id] == .failedPlaceholder {
                                    Image(systemName: "exclamationmark.triangle")
                                        .foregroundColor(.secondary)
                                        .accessibilityLabel(model.localized("thumbnail.placeholder"))
                                } else {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                            }
                            .frame(width: 64, height: 64)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2.5)
                            )
                            .overlay(alignment: .bottomTrailing) {
                                if entry.mediaKind == .video {
                                    Image(systemName: "play.circle.fill")
                                        .font(.caption2)
                                        .foregroundColor(.white)
                                        .shadow(radius: 2)
                                        .padding(3)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .id(idx)
                        .tooltip(safeName)
                        .accessibilityLabel(safeName)
                        .onAppear {
                            coordinator.requestThumbnail(for: entry)
                        }
                        .onDisappear {
                            coordinator.cancelThumbnail(for: entry.id)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
            .frame(height: 84)
            .background(.ultraThinMaterial)
            .onChange(of: model.session.currentIndex) { _, newIndex in
                if let newIndex {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        proxy.scrollTo(newIndex, anchor: .center)
                    }
                }
                coordinator.scheduleIdlePrefetch(entries: model.session.entries, currentIndex: newIndex)
            }
        }
    }
}
