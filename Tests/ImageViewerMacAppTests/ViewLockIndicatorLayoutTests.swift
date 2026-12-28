import AppKit
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("018 Lock indicator and Info HUD layout (T086, FR-008)", .serialized)
@MainActor
struct ViewLockIndicatorLayoutTests {
    private final class Frames {
        var indicator: CGRect?
        var hud: CGRect?
    }

    @Test("The indicator stays visible next to the open Info HUD", arguments: [CGFloat(640), 1280], [AppLocale.ko, .en])
    func noOverlap(width: CGFloat, locale: AppLocale) async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false)
        model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels,
                             slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: locale)
        model.viewMode = .singleImage
        model.toggleRotationLock()
        model.toggleZoomLock()
        let entry = try #require(model.session.currentEntry)
        model.currentInfo = ImageInfoSnapshot(
            url: entry.url,
            metadata: ImageMetadata(format: .png, pixelWidth: 4000, pixelHeight: 3000, frameCount: 1,
                                    fileSizeBytes: 1_000_000, exifOrientation: .up),
            zoomScale: 1
        )
        if !model.session.isInfoHUDVisible { model.toggleInfoHUD() }

        let frames = Frames()
        let host = NSHostingView(rootView: ZStack(alignment: .topTrailing) {
            Color.clear
            CanvasStatusColumn(model: model) { isIndicator, frame in
                if isIndicator { frames.indicator = frame } else { frames.hud = frame }
            }
        }.frame(width: width, height: 420))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 420), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        #expect(await waitUntil { frames.indicator != nil && frames.hud != nil })
        let indicator = try #require(frames.indicator)
        let hud = try #require(frames.hud)
        #expect(indicator.width > 0 && indicator.height > 0 && hud.height > 0)
        #expect(!indicator.intersects(hud), "\(indicator) \(hud)")
        #expect(max(indicator.width, hud.width) <= width)
        #expect(max(indicator.maxY, hud.maxY) <= 420)
    }
}
