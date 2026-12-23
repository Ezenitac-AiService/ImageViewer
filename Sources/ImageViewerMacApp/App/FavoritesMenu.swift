import ImageViewerCore
import SwiftUI

/// Toolbar Favorites menu (`017`, FR-007): Add Current Folder plus the favorites list.
struct FavoritesToolbarMenu: View {
    @ObservedObject var model: MacViewerModel

    var body: some View {
        Menu {
            Button(model.localized("favorites.addCurrent")) { model.addCurrentFolderToFavorites() }
                .disabled(model.currentFolderURL == nil || model.isFavoritesLimitReached)
            if let notice = model.favoritesLimitNotice {
                Text(notice)
            }
            if !model.settings.favoriteFolders.isEmpty { Divider() }
            ForEach(model.settings.favoriteFolders) { favorite in
                if favorite.state == .unresolvable {
                    Button("\(LogRedactor.sanitize(favorite.displayName)) — \(model.localized("favorites.reauthorize"))") {
                        model.reauthorizeFavorite(id: favorite.id)
                    }
                } else {
                    Button(LogRedactor.sanitize(favorite.displayName)) { model.openFavorite(id: favorite.id) }
                }
            }
        } label: {
            Image(systemName: "star")
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .tooltip(model.localized("favorites.title"))
        .accessibilityLabel(model.localized("favorites.title"))
    }
}
