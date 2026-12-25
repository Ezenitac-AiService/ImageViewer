import AppKit
import Foundation
import ImageViewerCore
@testable import ImageViewerMacApp
import SwiftUI
import Testing

@Suite("SpreadSettingsSection Layout Bounds")
@MainActor
struct SpreadSettingsLayoutTests {
    @Test("SpreadSettingsSection fits without horizontal or vertical clipping in Korean and English")
    func noClippingInBothLocales() {
        for locale in [AppLocale.ko, AppLocale.en] {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("spread-layout-\(locale.rawValue)-\(UUID().uuidString)", isDirectory: true)
            let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
            let hub = AppSettingsHub(store: store)
            hub.update { $0.locale = locale }

            let hosting = NSHostingView(rootView: SpreadSettingsSection(hub: hub).frame(width: 520).padding())
            hosting.layoutSubtreeIfNeeded()
            let size = hosting.fittingSize

            #expect(size.width > 0)
            #expect(size.width <= 560)
            #expect(size.height > 80)
            #expect(size.height < 420)
        }
    }
}
