import ImageViewerCore
import SwiftUI

/// Settings controls for the `017` gallery options (`data-model.md` §6, T052).
struct GallerySettingsSection: View {
    @ObservedObject var model: MacViewerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("settings.017.boundary") {
                Picker("", selection: binding(\.containerBoundaryBehavior)) {
                    ForEach(ContainerBoundaryBehavior.allCases, id: \.self) { value in
                        Text(model.localized("settings.017.boundary.\(value.rawValue)")).tag(value)
                    }
                }
            }
            row("settings.017.sideButtons") {
                Picker("", selection: binding(\.mouseSideButtonAction)) {
                    ForEach(MouseSideButtonAction.allCases, id: \.self) { value in
                        Text(model.localized("settings.017.sideButtons.\(value.rawValue)")).tag(value)
                    }
                }
            }
            row("settings.017.folderPreview") {
                Picker("", selection: binding(\.folderPreviewStyle)) {
                    ForEach(FolderPreviewStyle.allCases, id: \.self) { value in
                        Text(model.localized("settings.017.folderPreview.\(value.rawValue)")).tag(value)
                    }
                }
            }
            Toggle(model.localized("settings.017.metadataLine"), isOn: binding(\.showCardMetadataLine))
            Toggle(model.localized("settings.017.keepFilters"), isOn: binding(\.keepFiltersAcrossFolders))
            Toggle(model.localized("settings.017.keepRecursive"), isOn: binding(\.keepRecursiveAcrossFolders))
            Toggle(model.localized("settings.017.autoHideCursor"), isOn: binding(\.autoHideCursorInFullscreen))
        }
    }

    private func row<Content: View>(_ key: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(model.localized(key))
            Spacer()
            content().labelsHidden().frame(width: 220)
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { value in model.updateGallerySettings { $0[keyPath: keyPath] = value } }
        )
    }
}
