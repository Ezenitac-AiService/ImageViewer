import ImageViewerCore
import SwiftUI

/// Custom in-window modal overlay (`ZStack`) for Trash confirmation (`011-trash-deletion`, `U1`, `U2`).
///
/// Design invariants:
/// - Works identically in windowed mode, immersive fullscreen (`⌃⌘F`), and headless `NSHostingView` tests.
/// - `←`/`→` strictly toggle between **Cancel** and **Move to Trash** (`Q4: A`).
/// - `Tab` moves focus to/from the **"Remember my choice"** checkbox (`Space` toggles checkbox).
/// - `.onKeyPress` filters strictly on `phases: .down` and returns `.handled` to prevent double triggers (`U2`).
/// - `@FocusState` + `@AccessibilityFocusState` keep VoiceOver synchronized.
public struct TrashConfirmationOverlay: View {
    private enum ModalFocusField: Hashable {
        case actions
        case rememberCheckbox
    }

    @ObservedObject var model: MacViewerModel
    let state: TrashConfirmationState

    @FocusState private var focusedField: ModalFocusField?
    @AccessibilityFocusState private var accessibilityFocus: ModalFocusField?

    public init(model: MacViewerModel, state: TrashConfirmationState) {
        self.model = model
        self.state = state
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    // Block background clicks while modal is presented.
                }

            VStack(alignment: .leading, spacing: 14) {
                Text(model.localized("trash.confirm.title"))
                    .font(.headline)

                Text(String(format: model.localized("trash.confirm.message"), state.sanitizedDisplayName))
                    .font(.body)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle(
                    model.localized("trash.confirm.remember"),
                    isOn: Binding(
                        get: { model.trashConfirmation?.rememberChoice ?? false },
                        set: { model.setTrashRememberChoice($0) }
                    )
                )
                .toggleStyle(.checkbox)
                .focused($focusedField, equals: .rememberCheckbox)
                .accessibilityFocused($accessibilityFocus, equals: .rememberCheckbox)
                .onKeyPress(.space, phases: .down) { _ in
                    model.setTrashRememberChoice(!(model.trashConfirmation?.rememberChoice ?? false))
                    return .handled
                }

                HStack(spacing: 12) {
                    Spacer()

                    Button(model.localized("trash.confirm.cancel")) {
                        model.cancelTrashConfirmation()
                    }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)  // also when the question has lost the focus
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                state.focusedButton == .cancel && focusedField != .rememberCheckbox
                                    ? Color.accentColor
                                    : Color.clear,
                                lineWidth: 2
                            )
                    )

                    Button(role: .destructive) {
                        model.confirmMoveToTrash()
                    } label: {
                        Text(model.localized("trash.confirm.move"))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                state.focusedButton == .moveToTrash && focusedField != .rememberCheckbox
                                    ? Color.primary
                                    : Color.clear,
                                lineWidth: 2
                            )
                    )
                }
            }
            .padding(20)
            .frame(maxWidth: 420)
            .background(.regularMaterial)
            .cornerRadius(12)
            .shadow(radius: 16)
            .padding(20)
            .focusable()
            .focused($focusedField, equals: .actions)
            .accessibilityFocused($accessibilityFocus, equals: .actions)
            .onAppear {
                focusedField = .actions
                accessibilityFocus = .actions
            }
            .onKeyPress(.leftArrow, phases: .down) { _ in
                focusedField = .actions
                model.toggleTrashFocusedButton()
                return .handled
            }
            .onKeyPress(.rightArrow, phases: .down) { _ in
                focusedField = .actions
                model.toggleTrashFocusedButton()
                return .handled
            }
            .onKeyPress(.tab, phases: .down) { _ in
                let next: ModalFocusField = (focusedField == .rememberCheckbox) ? .actions : .rememberCheckbox
                focusedField = next
                accessibilityFocus = next
                return .handled
            }
            .onKeyPress(.escape, phases: .down) { _ in
                model.cancelTrashConfirmation()
                return .handled
            }
            .onKeyPress(.return, phases: .down) { _ in
                model.activateFocusedTrashAction()
                return .handled
            }
            .onKeyPress(.space, phases: .down) { _ in
                if focusedField == .rememberCheckbox {
                    model.setTrashRememberChoice(!(model.trashConfirmation?.rememberChoice ?? false))
                } else {
                    model.activateFocusedTrashAction()
                }
                return .handled
            }
        }
    }
}
