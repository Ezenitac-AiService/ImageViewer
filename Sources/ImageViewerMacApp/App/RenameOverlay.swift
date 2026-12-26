import ImageViewerCore
import SwiftUI

/// CLT-compatible in-window `ZStack` modal for base-name file renaming (preserves extension, `Q6: A`).
/// Uses `@Published` fields on `MacViewerModel` (zero `@State` macros for CLT compatibility).
public struct RenameOverlay: View {
    @ObservedObject var model: MacViewerModel
    let originalExtension: String

    @FocusState private var isFieldFocused: Bool

    public init(model: MacViewerModel, originalExtension: String) {
        self.model = model
        self.originalExtension = originalExtension
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}

            VStack(alignment: .leading, spacing: 14) {
                Text(model.localized("rename.title"))
                    .font(.headline)

                HStack(spacing: 6) {
                    TextField(model.localized("rename.placeholder"), text: $model.renameBaseNameInput)
                        .textFieldStyle(.roundedBorder)
                        .focused($isFieldFocused)
                        .accessibilityLabel(model.localized("rename.placeholder"))
                        .onSubmit {
                            model.confirmRename()
                        }
                    if !originalExtension.isEmpty {
                        Text(LogRedactor.sanitize(".\(originalExtension)"))
                            .font(.body.monospaced())
                            .foregroundColor(.secondary)
                    }
                }

                if let errorMessage = model.renameError {
                    Text(LogRedactor.sanitize(errorMessage))
                        .font(.caption)
                        .foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 12) {
                    Spacer()
                    Button(model.localized("rename.cancel")) {
                        model.cancelRename()
                    }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)

                    Button(model.localized("rename.confirm")) {
                        model.confirmRename()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(maxWidth: 420)
            .background(.regularMaterial)
            .cornerRadius(12)
            .shadow(radius: 16)
            .padding(20)
            .promptFocus($isFieldFocused)
            .onKeyPress(.escape, phases: .down) { _ in
                model.cancelRename()
                return .handled
            }
        }
    }
}
