import ImageViewerCore
import SwiftUI

/// Show Info for the browser selection (`018` US4, T058, contract C9). Shows redacted
/// basenames only; missing single-image fields are omitted, not shown empty.
public struct SelectionInfoPopover: View {
    let summary: SelectionInfoSummary
    let locale: AppLocale
    let localize: (String) -> String

    public init(summary: SelectionInfoSummary, locale: AppLocale = .system, localize: @escaping (String) -> String) {
        self.summary = summary
        self.locale = locale
        self.localize = localize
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
                row(localize("info.selection.compressed"), AppLanguage.byteCount(compressed, in: locale))
                    .foregroundStyle(.secondary)
            }
            if summary.folderBytes == .failed || summary.isFolderSizePartial {
                Text(localize("info.selection.folderFailed")).font(.caption).foregroundStyle(.secondary)
            }
            if let single = summary.single {
                Divider()
                row(localize("info.selection.dimensions"), "\(single.pixelWidth) × \(single.pixelHeight)")
                row(localize("info.selection.format"), single.format.rawValue.uppercased())
                if let cp = single.colorProfile {
                    let profileValue = (cp.origin == .untaggedFallbackSRGB || cp.origin == .invalidFallbackSRGB)
                        ? localize("info.colorProfile.srgbFallback")
                        : cp.displayName
                    row(localize("info.colorProfile"), profileValue)
                    row(localize("info.bitDepth"), String(format: localize("info.bitDepth.value"), cp.bitsPerComponent))
                    row(localize("info.dynamicRange"), Self.dynamicRangeText(cp.dynamicRange, localize: localize))
                }
                if let date = summary.singleCaptureDate {
                    row(localize("info.selection.captured"), Self.captureText(date, locale: AppLanguage.formatLocale(for: locale)))
                }
                if let camera = summary.singleCamera {
                    ForEach(Self.cameraRows(camera), id: \.key) { row(localize($0.key), $0.value) }
                }
            }
        }
        .padding(14)
        .frame(width: 300, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    /// EXIF has no time zone: show the camera's own clock time, not a conversion to local time.
    static func captureText(_ date: Date, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale)
        style.timeZone = ExifCaptureDate.timeZone
        return date.formatted(style)
    }

    /// Present fields only, in reading order (contract C9).
    static func cameraRows(_ camera: CameraMetadata) -> [(key: String, value: String)] {
        var rows: [(key: String, value: String)] = []
        let body = [camera.make, camera.model].compactMap { $0 }.joined(separator: " ")
        if !body.isEmpty { rows.append(("info.selection.camera", body)) }
        if let lens = camera.lens { rows.append(("info.selection.lens", lens)) }
        if let seconds = camera.exposureSeconds {
            let text = seconds < 0.5 ? "1/\(Int((1 / max(seconds, 1e-6)).rounded())) s" : String(format: "%.1f s", seconds)
            rows.append(("info.selection.exposure", text))
        }
        if let aperture = camera.aperture { rows.append(("info.selection.aperture", String(format: "f/%.1f", aperture))) }
        if let iso = camera.iso { rows.append(("info.selection.iso", "\(iso)")) }
        return rows
    }

    static func dynamicRangeText(_ range: DynamicRangeKind, localize: (String) -> String) -> String {
        switch range {
        case .sdrStandard: return localize("info.dynamicRange.sdr")
        case .sdrWideGamut: return localize("info.dynamicRange.sdrWideGamut")
        case .hdrGainMap: return localize("info.dynamicRange.hdrGainMap")
        case .hdrLinearOrTransfer: return localize("info.dynamicRange.hdr")
        }
    }

    private var title: String {
        if summary.count == 1, let name = summary.sampleNames.first { return name }
        return String(format: localize("selection.count"), summary.count)
    }

    private var totalText: String {
        let base = AppLanguage.byteCount(summary.totalBytes, in: locale)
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
