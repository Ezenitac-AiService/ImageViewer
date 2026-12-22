import ImageViewerCore
import SwiftUI

/// Show Info for the browser selection (`018` US4, T058, contract C9). Shows redacted
/// basenames only; missing single-image fields are omitted, not shown empty.
public struct SelectionInfoPopover: View {
    let summary: SelectionInfoSummary
    let localize: (String) -> String

    public init(summary: SelectionInfoSummary, localize: @escaping (String) -> String) {
        self.summary = summary
        self.localize = localize
    }

    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .lineLimit(2)
                .truncationMode(.middle)
            Divider()
            row(localize("info.selection.count"), "\(summary.count)")
            ForEach(SelectionKindBucket.allCases, id: \.self) { kind in
                if let count = summary.kindCounts[kind], count > 0 {
                    row(localize("info.selection.kind.\(kind.rawValue)"), "\(count)")
                }
            }
            row(localize("info.selection.total"), totalText)
                .accessibilityAddTraits(.updatesFrequently)
            if let compressed = summary.archiveCompressedBytes {
                row(localize("info.selection.compressed"), Self.bytes(compressed))
                    .foregroundStyle(.secondary)
            }
            if case .failed = summary.folderBytes {
                Text(localize("info.selection.folderFailed")).font(.caption).foregroundStyle(.secondary)
            }
            if let single = summary.single {
                Divider()
                row(localize("info.selection.dimensions"), "\(single.pixelWidth) × \(single.pixelHeight)")
                row(localize("info.selection.format"), single.format.rawValue.uppercased())
                if let date = summary.singleCaptureDate {
                    row(localize("info.selection.captured"), date.formatted(date: .abbreviated, time: .shortened))
                }
            }
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var title: String {
        if summary.count == 1, let name = summary.sampleNames.first { return name }
        return String(format: localize("selection.count"), summary.count)
    }

    private var totalText: String {
        let base = Self.bytes(summary.totalBytes)
        return summary.isCalculating ? "\(base) · \(localize("info.selection.calculating"))" : base
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).monospacedDigit().multilineTextAlignment(.trailing).lineLimit(2)
        }
        .font(.callout)
    }
}
