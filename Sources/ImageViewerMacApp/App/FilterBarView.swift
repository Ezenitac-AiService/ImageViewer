import Combine
import ImageViewerCore
import SwiftUI

/// Debounced text holder (`50 ms`, research R6); no `@State` macro on the CLT SDK.
@MainActor
final class FilterTextBox: ObservableObject {
    @Published var text: String = ""
    private var cancellable: AnyCancellable?

    func bind(to model: MacViewerModel) {
        text = model.filterText
        cancellable = $text
            .removeDuplicates()
            .debounce(for: .milliseconds(50), scheduler: RunLoop.main)
            .sink { [weak model] value in
                if model?.filterText != value { model?.filterText = value }
            }
    }
}

/// `⌘F` bar (`017`, FR-008, T059): text, tag chips, and the media kind picker.
public struct FilterBarView: View {
    @ObservedObject var model: MacViewerModel
    @StateObject private var box = FilterTextBox()
    @FocusState private var isFocused: Bool

    public init(model: MacViewerModel) {
        self.model = model
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease.circle").foregroundStyle(.secondary)
            TextField(model.localized("filter.placeholder"), text: $box.text)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .frame(minWidth: 120, maxWidth: 280)
                .onExitCommand { handleEscape() }
                .accessibilityLabel(model.localized("filter.placeholder"))
            ForEach(Array(model.tagFilter.selectedColors).sorted { $0.finderColorIndex < $1.finderColorIndex }, id: \.self) { color in
                Button {
                    model.toggleTagFilter(color)
                } label: {
                    HStack(spacing: 3) {
                        Circle().fill(color.swatch).frame(width: 8, height: 8)
                        Text(model.localized("tag.\(color.rawValue)")).font(.caption)
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.secondary.opacity(0.15)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.localized("filter.removeTag") + " " + model.localized("tag.\(color.rawValue)"))
            }
            Picker("", selection: $model.filterKind) {
                ForEach(MediaKindFilter.allCases, id: \.self) { kind in
                    Text(model.localized("filter.kind.\(kind.rawValue)")).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Spacer(minLength: 4)
            if model.browserFilter.isActive {
                Text(model.summaryText(model.mediaSummary, short: true))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            Button {
                model.closeFilterBar()
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .tooltip(model.localized("filter.close"))
            .accessibilityLabel(model.localized("filter.close"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.bar)
        .onAppear {
            box.bind(to: model)
        }
        .task {
            // Focus set in `onAppear` was lost in the packaged app, so typing and `⌘⌫` went to the
            // browser instead of the field (`018` T098). Wait until the field is in the window.
            try? await Task.sleep(for: .milliseconds(50))
            isFocused = true
        }
        .onChange(of: isFocused) { _, focused in model.isTextInputFocused = focused }
        .onChange(of: model.filterText) { _, value in
            if value != box.text { box.text = value }
        }
    }

    private func handleEscape() {
        if !box.text.isEmpty {
            box.text = ""
        }
        model.escapeFilterBar()
    }
}
