import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// The Settings window used to be about 1,028 pt high and could not scroll.
@Suite("Settings window height", .serialized)
@MainActor
struct SettingsWindowHeightTests {
    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    @Test("Settings scrolls to its end in a small window, in both languages", arguments: [AppLocale.ko, .en])
    func scrollsToEnd(locale: AppLocale) async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        model.updateGallerySettings { $0.locale = locale }
        let hosted = Hosted(SettingsView(hub: model.context.settings, maxHeight: 500), size: CGSize(width: 480, height: 500))
        await hosted.layout()
        let scroll = try #require(scrollView(in: hosted.host))
        let document = try #require(scroll.documentView)
        #expect(hosted.host.fittingSize == CGSize(width: 480, height: 500))
        #expect(scroll.frame.height <= hosted.host.bounds.height + 0.5)
        #expect(document.frame.height > 900)  // the whole form is inside
        let end = document.frame.height - scroll.contentView.bounds.height
        scroll.contentView.scroll(to: CGPoint(x: 0, y: end))
        #expect(abs(scroll.contentView.bounds.maxY - document.frame.height) < 1)
        #expect(document.frame.width <= scroll.contentView.bounds.width + 0.5)
    }

    @Test("The window never asks for more than the smallest screen has", arguments: [[CGFloat(877)], [877, 1055], [600], []])
    func availableHeight(screens: [CGFloat]) {
        let height = FittedScrollSize.availableHeight(visibleHeights: screens)
        let frame = NSWindow.frameRect(forContentRect: CGRect(x: 0, y: 0, width: 480, height: height), styleMask: [.titled, .closable])
        #expect(frame.height <= (screens.min() ?? 600) && height > 400)
    }

    @Test("Content that fits keeps its own height, without empty space")
    func shortContent() async throws {
        let hosted = Hosted(ScreenFittedScroll { Color.red.frame(width: 100, height: 300) }, size: CGSize(width: 480, height: 500))
        await hosted.layout()
        #expect(hosted.host.fittingSize.height == 300)
    }
}
