import AppKit
import ImageViewerCore
import SwiftUI

/// Progress for a batch still running after `1 s`: `n` of total and Cancel (`018` FR-015a, T068).
/// Undo, tagging, and a rollback have no Cancel (FR-015a, FR-015b).
/// While a batch runs, `ShortcutContext.isBatchProgressOverlay` blocks navigation keys.
public struct BatchProgressOverlay: View {
    @ObservedObject var runner: BatchOperationRunner
    let localize: (String) -> String

    public init(runner: BatchOperationRunner, localize: @escaping (String) -> String) {
        self.runner = runner
        self.localize = localize
    }

    private var shownProgress: BatchOperationRunner.Progress? {
        runner.rollbackProgress ?? runner.progress.map { .init(done: $0.done, total: $0.total) }
    }

    private var titleKey: String {
        runner.rollbackProgress == nil ? (runner.kind?.rawValue ?? "move") : "rollback"
    }

    public var body: some View {
        if runner.isProgressVisible, let progress = shownProgress {
            let text = String(format: localize("batch.progress"), progress.done, progress.total)
            VStack(alignment: .leading, spacing: 10) {
                Text(localize("batch.progress.title.\(titleKey)"))
                    .font(.headline)
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                    .id(titleKey)  // a rollback starts its own bar instead of sliding back from the old value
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
            .onAppear {
                Self.announce("\(localize("batch.progress.title.\(titleKey)")). \(text)")
            }
        } else if case .cancelling = runner.state {
            Text(localize("batch.rollingBack"))
                .padding(14)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    /// Posts an explicit VoiceOver announcement when the `1 s` waiting/progress notice appears (`028` FR-006).
    @MainActor
    static func announce(_ message: String) {
        guard let app = NSApp else { return }
        NSAccessibility.post(
            element: app,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )
    }
}
