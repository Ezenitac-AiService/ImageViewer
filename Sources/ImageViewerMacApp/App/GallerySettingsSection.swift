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

/// `018` Mouse settings (FR-009–FR-013, T038). Every option is off or unchanged by default.
struct MouseSettingsSection: View {
    @ObservedObject var model: MacViewerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.localized("settings.018.mouse")).font(.headline)
            Toggle(model.localized("settings.018.rightDragGestures"), isOn: binding(\.rightDragGesturesEnabled))
            Text(model.localized("settings.018.rightDragGestures.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
                // The settings window compresses text to one line without this (T078).
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(model.localized("settings.018.wheelMode"))
                Spacer()
                Picker("", selection: binding(\.wheelMode)) {
                    ForEach(WheelMode.allCases, id: \.self) { mode in
                        Text(model.localized("settings.018.wheelMode.\(mode.rawValue)")).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 220)
            }
            HStack {
                Text(model.localized("settings.018.wheelSensitivity"))
                Spacer()
                Stepper(
                    value: binding(\.wheelSensitivity),
                    in: AppSettings.minWheelSensitivity...AppSettings.maxWheelSensitivity
                ) {
                    Text("\(model.settings.wheelSensitivity)")
                        .monospacedDigit()
                }
                .accessibilityValue(Text("\(model.settings.wheelSensitivity)"))
            }
            Toggle(model.localized("settings.018.edgeClick"), isOn: binding(\.edgeClickNavigationEnabled))
            Toggle(model.localized("settings.018.hoverTooltips"), isOn: binding(\.hoverTooltipsEnabled))
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { model.settings[keyPath: keyPath] },
            set: { value in model.updateGallerySettings { $0[keyPath: keyPath] = value } }
        )
    }
}

/// `018` FR-013: hover tooltips can be turned off; accessibility keeps the text as a hint.
private struct HoverTooltipsEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var hoverTooltipsEnabled: Bool {
        get { self[HoverTooltipsEnabledKey.self] }
        set { self[HoverTooltipsEnabledKey.self] = newValue }
    }
}

private struct TooltipModifier: ViewModifier {
    @Environment(\.hoverTooltipsEnabled) private var enabled
    let text: String

    func body(content: Content) -> some View {
        if enabled {
            content.help(text)
        } else {
            content.accessibilityHint(Text(text))
        }
    }
}

extension View {
    /// `.help` that respects the Hover Tooltips setting (FR-013).
    func tooltip(_ text: String) -> some View {
        modifier(TooltipModifier(text: text))
    }
}
