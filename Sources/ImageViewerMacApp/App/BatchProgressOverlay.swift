import ImageViewerCore
import SwiftUI

/// Progress for a batch still running after `1 s`: `n` of total and Cancel (`018` FR-015a, T068).
/// Undo and tagging have no Cancel (FR-015b).
/// While a batch runs, `ShortcutContext.isBatchProgressOverlay` blocks navigation keys.
public struct BatchProgressOverlay: View {
    @ObservedObject var runner: BatchOperationRunner
    let localize: (String) -> String

    public init(runner: BatchOperationRunner, localize: @escaping (String) -> String) {
        self.runner = runner
        self.localize = localize
    }

    public var body: some View {
        if runner.isProgressVisible, let progress = runner.progress {
            let text = String(format: localize("batch.progress"), progress.done, progress.total)
            VStack(alignment: .leading, spacing: 10) {
                Text(localize("batch.progress.title.\(runner.kind?.rawValue ?? "move")"))
                    .font(.headline)
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                    .accessibilityLabel(text)
                    .accessibilityValue(text)
                HStack {
                    Text(text).monospacedDigit().font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    if runner.canCancel {
                        Button(localize("batch.cancel")) { runner.cancel() }
                            .keyboardShortcut(.cancelAction)
                    }
                }
            }
            .padding(18)
            .frame(width: 340)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .shadow(radius: 12)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.updatesFrequently)
        } else if case .cancelling = runner.state {
            Text(localize("batch.rollingBack"))
                .padding(14)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}
