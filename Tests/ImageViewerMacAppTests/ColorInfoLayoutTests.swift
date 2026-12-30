import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("029 Color Info HUD & Show Info Layout Tests (US4)")
struct ColorInfoLayoutTests {
    @MainActor
    private func fits<V: View>(_ view: V, maxWidth: CGFloat, maxHeight: CGFloat = 600) -> Bool {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: maxWidth, height: maxHeight)
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        return size.width <= maxWidth + 1 && size.height <= maxHeight
    }

    @MainActor
    @Test("InfoHUDView fits cleanly in ko and en across nil, P3 SDR, gain-map HDR, fallback, and 128-scalar profile names")
    func infoHUDLayoutBounds() {
        let longName = String(repeating: "W", count: 128)
        let profiles: [ColorProfileMetadata?] = [
            nil,
            ColorProfileMetadata(displayName: "Display P3", origin: .embedded, dynamicRange: .sdrWideGamut, bitsPerComponent: 16),
            ColorProfileMetadata(displayName: "Display P3", origin: .embedded, dynamicRange: .hdrGainMap, bitsPerComponent: 10, contentHeadroom: 2.5),
            ColorProfileMetadata(displayName: "sRGB", origin: .untaggedFallbackSRGB, dynamicRange: .sdrStandard, bitsPerComponent: 8),
            ColorProfileMetadata(displayName: longName, origin: .embedded, dynamicRange: .sdrWideGamut, bitsPerComponent: 16),
        ]
        let meta = ImageMetadata(format: .png, pixelWidth: 4000, pixelHeight: 3000, frameCount: 1, fileSizeBytes: 1_234_567)

        for locale in [AppLocale.ko, AppLocale.en] {
            let model = MacViewerModel()
            model.settings = AppSettings(locale: locale)
            for cp in profiles {
                let info = ImageInfoSnapshot(url: URL(fileURLWithPath: "/tmp/sample.png"), metadata: meta, zoomScale: 1.0, colorProfile: cp)
                #expect(fits(InfoHUDView(model: model, info: info), maxWidth: 420), "InfoHUD clipped for \(locale) / \(String(describing: cp?.displayName))")
            }
        }
    }

    @MainActor
    @Test("SelectionInfoPopover fits cleanly in ko and en across nil, P3 SDR, gain-map HDR, fallback, and 128-scalar profile names")
    func selectionInfoPopoverLayoutBounds() {
        let longName = String(repeating: "P", count: 128)
        let profiles: [ColorProfileMetadata?] = [
            nil,
            ColorProfileMetadata(displayName: "Display P3", origin: .embedded, dynamicRange: .sdrWideGamut, bitsPerComponent: 16),
            ColorProfileMetadata(displayName: "Display P3", origin: .embedded, dynamicRange: .hdrGainMap, bitsPerComponent: 10, contentHeadroom: 2.5),
            ColorProfileMetadata(displayName: "sRGB", origin: .invalidFallbackSRGB, dynamicRange: .sdrStandard, bitsPerComponent: 8),
            ColorProfileMetadata(displayName: longName, origin: .embedded, dynamicRange: .sdrWideGamut, bitsPerComponent: 16),
        ]
        let meta = ImageMetadata(format: .jpeg, pixelWidth: 4032, pixelHeight: 3024, frameCount: 1, fileSizeBytes: 2_345_678)

        for locale in [AppLocale.ko, AppLocale.en] {
            let model = MacViewerModel()
            model.settings = AppSettings(locale: locale)
            for cp in profiles {
                var summary = SelectionInfoSummary(items: [.init(name: "photo.jpg", kind: .image, fileSize: 2_345_678)], isInsideArchive: false)
                summary.attachSingle(ImageInfoSnapshot(url: URL(fileURLWithPath: "/tmp/photo.jpg"), metadata: meta, zoomScale: 1.0, colorProfile: cp))
                #expect(fits(SelectionInfoPopover(summary: summary, locale: locale, localize: model.localized), maxWidth: 320))
            }
        }
    }
}
