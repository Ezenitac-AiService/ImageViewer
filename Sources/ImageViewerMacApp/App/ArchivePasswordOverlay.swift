import ImageViewerCore
import SwiftUI

/// In-window modal (`ZStack`) prompting for an encrypted `.zip` / `.cbz` archive password (`012-archive-viewer`, `FR-010`).
///
/// Security invariants:
/// - Uses `SecureField` so password characters are never echoed.
/// - Password stays strictly in memory for the active archive session only (never persisted or logged).
/// - `Enter` unlocks; `Esc` cancels cleanly.
public struct ArchivePasswordOverlay: View {
    @ObservedObject var model: MacViewerModel
    let archiveDisplayName: String
    let errorMessage: String?

    @FocusState private var isFieldFocused: Bool
    @AccessibilityFocusState private var isAccessibilityFocused: Bool

    public init(model: MacViewerModel, archiveDisplayName: String, errorMessage: String?) {
        self.model = model
        self.archiveDisplayName = archiveDisplayName
        self.errorMessage = errorMessage
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}

            VStack(alignment: .leading, spacing: 14) {
                Text(model.localized("archive.password.title"))
                    .font(.headline)

                Text(String(format: model.localized("archive.password.message"), LogRedactor.sanitize(archiveDisplayName)))
                    .font(.body)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                SecureField(model.localized("archive.password.placeholder"), text: $model.archivePasswordInput)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFieldFocused)
                    .accessibilityLabel(model.localized("archive.password.placeholder"))
                    .accessibilityFocused($isAccessibilityFocused)
                    .onSubmit {
                        submit()
                    }

                if let errorMessage {
                    Text(LogRedactor.sanitize(errorMessage))
                        .font(.caption)
                        .foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 12) {
                    Spacer()
                    Button(model.localized("archive.password.cancel")) {
                        model.cancelArchivePasswordPrompt()
                    }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)

                    Button(model.localized("archive.password.unlock")) {
                        submit()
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
            .onAppear {
                isFieldFocused = true
                isAccessibilityFocused = true
            }
            .onKeyPress(.escape, phases: .down) { _ in
                model.cancelArchivePasswordPrompt()
                return .handled
            }
        }
    }

    private func submit() {
        let trimmed = String(model.archivePasswordInput.utf8.prefix(ZipArchiveReader.maxPasswordBytes)) ?? ""
        model.archivePasswordInput = ""
        model.submitArchivePassword(trimmed)
    }
}
