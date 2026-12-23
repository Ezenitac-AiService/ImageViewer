import Foundation
import ImageViewerCore
import SwiftUI

/// Identity and visibility of one on-screen card (`ObservableObject`, no `@State` macro needed).
@MainActor
private final class ThumbnailCardOwner: ObservableObject {
    let id = UUID()
    var isVisible = false
}

/// Requests a card's thumbnail while it is on screen, and again after a session reset: SwiftUI
/// keeps a card whose entry ID exists in both sessions, so `onAppear` alone would not run again.
private struct ThumbnailRequestModifier: ViewModifier {
    @ObservedObject var coordinator: ThumbnailCoordinator
    let entry: ImageEntry?
    let pixelSize: Int
    let profile: ThumbnailCacheProfile
    @StateObject private var owner = ThumbnailCardOwner()

    func body(content: Content) -> some View {
        content
            .onAppear {
                owner.isVisible = true
                request()
            }
            .onChange(of: coordinator.sessionEpoch) { _, _ in
                if owner.isVisible { request() }
            }
            .onDisappear {
                owner.isVisible = false
                if let entry { coordinator.cancelThumbnail(for: entry.id, owner: owner.id) }
            }
    }

    private func request() {
        guard let entry else { return }
        coordinator.requestThumbnail(for: entry, pixelSize: pixelSize, profile: profile, owner: owner.id)
    }
}

extension View {
    /// `entry == nil` (folder and archive cards) requests nothing.
    func requestsThumbnail(
        for entry: ImageEntry?,
        pixelSize: Int = ThumbnailCacheKey.defaultPixelSize,
        profile: ThumbnailCacheProfile,
        from coordinator: ThumbnailCoordinator
    ) -> some View {
        modifier(ThumbnailRequestModifier(coordinator: coordinator, entry: entry, pixelSize: pixelSize, profile: profile))
    }
}
