import ImageViewerCore
import SwiftUI

extension View {
    /// Gives the name field of a prompt the keyboard. A context menu that opened the prompt can take the
    /// focus back while it closes, so the field asks again for a short time (`019` T094).
    func promptFocus(_ focus: FocusState<Bool>.Binding) -> some View {
        task {
            focus.wrappedValue = true
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                if !focus.wrappedValue { focus.wrappedValue = true }
            }
        }
    }
}

/// New Folder from Selection name prompt (`018` US4, T057, contract C8). While it is open,
/// `ShortcutContext.isNewFolderPromptOverlay` blocks navigation keys.
public struct NewFolderPromptOverlay: View {
    @ObservedObject var model: MacViewerModel
    @FocusState private var isFieldFocused: Bool

    public init(model: MacViewerModel) {
        self.model = model
    }

    private var nameBinding: Binding<String> {
        Binding(
            get: { model.newFolderPrompt?.name ?? "" },
            set: { value in
                guard var prompt = model.newFolderPrompt else { return }
                prompt.name = value
                prompt.error = nil
                model.newFolderPrompt = prompt
            }
        )
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}

            VStack(alignment: .leading, spacing: 14) {
                Text(model.localized("group.prompt.title"))
                    .font(.headline)
                Text(String(format: model.localized("group.prompt.detail"), model.newFolderPrompt?.itemIDs.count ?? 0))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField(model.localized("group.prompt.placeholder"), text: nameBinding)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFieldFocused)
                    .onSubmit { Task { await model.confirmNewFolder() } }
                    .accessibilityLabel(model.localized("group.prompt.placeholder"))
                if let error = model.newFolderPrompt?.error {
                    Text(LogRedactor.sanitize(error))
                        .font(.caption)
                        .foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 12) {
                    Spacer()
                    Button(model.localized("rename.cancel")) { model.cancelNewFolderPrompt() }
                        .buttonStyle(.bordered)
                        .keyboardShortcut(.cancelAction)
                    Button(model.localized("group.prompt.create")) { Task { await model.confirmNewFolder() } }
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
                model.cancelNewFolderPrompt()
                return .handled
            }
        }
    }
}

/// Batch Trash confirmation: the count and the first three names (`018` contract C7).
public struct BatchTrashConfirmationOverlay: View {
    @ObservedObject var model: MacViewerModel
    let state: BatchTrashConfirmation

    public init(model: MacViewerModel, state: BatchTrashConfirmation) {
        self.model = model
        self.state = state
    }

    public var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}
            VStack(alignment: .leading, spacing: 12) {
                Text(String(format: model.localized("batch.trash.title"), state.count))
                    .font(.headline)
                Text(state.sampleNames.joined(separator: ", ") + (state.count > 3 ? " …" : ""))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Text(model.localized("batch.trash.detail"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Spacer()
                    Button(model.localized("rename.cancel")) { model.cancelBatchTrash() }
                        .buttonStyle(.bordered)
                        .keyboardShortcut(.cancelAction)
                    Button(model.localized("batch.trash.confirm")) { Task { await model.confirmBatchTrash() } }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
            .frame(maxWidth: 420)
            .background(.regularMaterial)
            .cornerRadius(12)
            .shadow(radius: 16)
            .padding(20)
            .onKeyPress(.escape, phases: .down) { _ in
                model.cancelBatchTrash()
                return .handled
            }
        }
    }
}
