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

    /// Truncates on a valid character boundary so multi-byte UTF-8 input never yields `""`.
    static func truncatedPassword(_ input: String, maxUTF8Bytes: Int = ZipArchiveReader.maxPasswordBytes) -> String {
        guard input.utf8.count > maxUTF8Bytes else { return input }
        var result = ""
        var byteCount = 0
        for character in input {
            let charBytes = character.utf8.count
            guard byteCount + charBytes <= maxUTF8Bytes else { break }
            result.append(character)
            byteCount += charBytes
        }
        return result
    }

    private func submit() {
        let trimmed = Self.truncatedPassword(model.archivePasswordInput)
        model.archivePasswordInput = ""
        model.submitArchivePassword(trimmed)
    }
}
