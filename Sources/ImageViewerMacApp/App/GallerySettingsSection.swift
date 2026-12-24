import ImageViewerCore
import SwiftUI

/// Settings controls for the `017` gallery options (`data-model.md` §6, T052).
struct GallerySettingsSection: View {
    @ObservedObject var hub: AppSettingsHub

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("settings.017.boundary") {
                Picker("", selection: binding(\.containerBoundaryBehavior)) {
                    ForEach(ContainerBoundaryBehavior.allCases, id: \.self) { value in
                        Text(localizedText("settings.017.boundary.\(value.rawValue)")).tag(value)
                    }
                }
            }
            row("settings.017.sideButtons") {
                Picker("", selection: binding(\.mouseSideButtonAction)) {
                    ForEach(MouseSideButtonAction.allCases, id: \.self) { value in
                        Text(localizedText("settings.017.sideButtons.\(value.rawValue)")).tag(value)
                    }
                }
            }
            row("settings.017.folderPreview") {
                Picker("", selection: binding(\.folderPreviewStyle)) {
                    ForEach(FolderPreviewStyle.allCases, id: \.self) { value in
                        Text(localizedText("settings.017.folderPreview.\(value.rawValue)")).tag(value)
                    }
                }
            }
            Toggle(localizedText("settings.017.metadataLine"), isOn: binding(\.showCardMetadataLine))
            Toggle(localizedText("settings.017.keepFilters"), isOn: binding(\.keepFiltersAcrossFolders))
            Toggle(localizedText("settings.017.keepRecursive"), isOn: binding(\.keepRecursiveAcrossFolders))
            Toggle(localizedText("settings.017.autoHideCursor"), isOn: binding(\.autoHideCursorInFullscreen))
        }
    }

    private func row<Content: View>(_ key: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(localizedText(key))
            Spacer()
            content().labelsHidden().frame(width: 220)
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { hub.settings[keyPath: keyPath] },
            set: { value in hub.update { $0[keyPath: keyPath] = value } }
        )
    }
}

/// `019` Windows and tabs (FR-003, FR-008a, T052).
struct TabSettingsSection: View {
    @ObservedObject var hub: AppSettingsHub

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(localizedText("settings.019.finderOpen"))
                Spacer()
                Picker("", selection: binding(\.finderOpenTarget)) {
                    ForEach(FinderOpenTarget.allCases, id: \.self) { value in
                        Text(localizedText("settings.019.finderOpen.\(value.rawValue)")).tag(value)
                    }
                }
                .labelsHidden()
                .frame(width: 220)
            }
            Toggle(localizedText("settings.019.restore"), isOn: binding(\.restoreWindowsAndTabs))
            Text(localizedText("settings.019.restore.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { hub.settings[keyPath: keyPath] },
            set: { value in hub.update { $0[keyPath: keyPath] = value } }
        )
    }
}

/// `018` Mouse settings (FR-009–FR-013, T038). Every option is off or unchanged by default.
struct MouseSettingsSection: View {
    @ObservedObject var hub: AppSettingsHub

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(localizedText("settings.018.mouse")).font(.headline)
            Toggle(localizedText("settings.018.rightDragGestures"), isOn: binding(\.rightDragGesturesEnabled))
            Text(localizedText("settings.018.rightDragGestures.detail"))
                .font(.caption)
                .foregroundStyle(.secondary)
                // The settings window compresses text to one line without this (T078).
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text(localizedText("settings.018.wheelMode"))
                Spacer()
                Picker("", selection: binding(\.wheelMode)) {
                    ForEach(WheelMode.allCases, id: \.self) { mode in
                        Text(localizedText("settings.018.wheelMode.\(mode.rawValue)")).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 220)
            }
            HStack {
                Text(localizedText("settings.018.wheelSensitivity"))
                Spacer()
                Stepper(
                    value: binding(\.wheelSensitivity),
                    in: AppSettings.minWheelSensitivity...AppSettings.maxWheelSensitivity
                ) {
                    Text("\(hub.settings.wheelSensitivity)")
                        .monospacedDigit()
                }
                .accessibilityValue(Text("\(hub.settings.wheelSensitivity)"))
            }
            Toggle(localizedText("settings.018.edgeClick"), isOn: binding(\.edgeClickNavigationEnabled))
            Toggle(localizedText("settings.018.hoverTooltips"), isOn: binding(\.hoverTooltipsEnabled))
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { hub.settings[keyPath: keyPath] },
            set: { value in hub.update { $0[keyPath: keyPath] = value } }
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
