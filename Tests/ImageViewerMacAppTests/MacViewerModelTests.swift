import AppKit
import CoreVideo
import Foundation
import IOSurface
import MetalKit
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("MacViewerModel Tests")
struct MacViewerModelTests {
    private func makeTempSettings() -> (URL, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-macmodel-\(UUID().uuidString)")
        return (dir, dir.appendingPathComponent("settings.json"))
    }

    @Test("Single-file launch disables sibling navigation")
    @MainActor
    func singleFileDisablesNavigation() {
        let (dir, settingsURL) = makeTempSettings()
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: settingsURL))
        model.openSingleFile(url: dir.appendingPathComponent("missing.png"))
        #expect(!model.session.canNavigateSiblings)
    }

    @Test("HUD and sidebar always start hidden on launch")
    @MainActor
    func hudAndSidebarHiddenByDefault() {
        let (dir, settingsURL) = makeTempSettings()
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: settingsURL))
        #expect(!model.session.isInfoHUDVisible)
        #expect(!model.session.isSidebarVisible)
        model.toggleInfoHUD()
        model.toggleSidebar()
        #expect(model.session.isInfoHUDVisible)
        #expect(model.session.isSidebarVisible)
    }

    @Test("Rotation and zoom reset to defaults on image switch")
    @MainActor
    func rotationAndZoomResetOnSwitch() async throws {
        let (dir, settingsURL) = makeTempSettings()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try pngHeader.write(to: dir.appendingPathComponent("a.png"))
        try pngHeader.write(to: dir.appendingPathComponent("b.png"))

        let model = MacViewerModel(context: ViewerAppContext(settingsStore: SettingsStore(fileURL: settingsURL), locationAccess: .direct))
        await model.openFolderAndWait(url: dir, persistBookmark: false)
        model.zoomBy(factor: 2.5)
        model.rotateClockwise()
        #expect(model.session.zoomScale > 1.0)
        #expect(model.session.transform.quarterTurns == 1)

        model.nextImage(isSlideshowAdvance: false)
        #expect(model.session.zoomScale == 1.0)
        #expect(model.session.transform.quarterTurns == 0)
        #expect(model.session.transform.fitMode == .fitToWindow)
        #expect(model.activeTransitionEffect == .none)
    }

    @Test("Drop rejects non-file URLs and filters -psn_* launch arguments")
    @MainActor
    func dropRejectsNonFileURLsAndFiltersPSN() {
        let (dir, settingsURL) = makeTempSettings()
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: settingsURL))
        let accepted = model.handleDroppedURLs([URL(string: "https://example.com/a.png")!])
        #expect(!accepted)
        #expect(model.diagnosticMessage != nil)

        let filtered = MacViewerModel.filterLaunchArguments(["/app", "-psn_0_12345", "a.png"])
        #expect(filtered == ["/app", "a.png"])
    }

    @Test("Settings updates clamp transition fields and persist atomically")
    @MainActor
    func settingsUpdatePersistsAndClamps() {
        let (dir, settingsURL) = makeTempSettings()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SettingsStore(fileURL: settingsURL)
        let model = MacViewerModel(settingsStore: store)
        model.updateSettings(
            maxPixelMegapixels: 5000,
            slideshowIntervalSeconds: 0.1,
            locale: .en,
            slideshowTransitionEffect: .push,
            slideshowTransitionDurationSeconds: 5.0
        )

        let reloaded = store.load().settings
        #expect(reloaded.maxPixelMegapixels == 1000)
        #expect(reloaded.slideshowIntervalSeconds == 0.5)
        #expect(reloaded.locale == .en)
        #expect(reloaded.slideshowTransitionEffect == .push)
        #expect(reloaded.slideshowTransitionDurationSeconds == 2.0)
    }

    @Test("Slideshow toggle flips active state safely")
    @MainActor
    func slideshowToggle() {
        let (dir, settingsURL) = makeTempSettings()
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: settingsURL))
        #expect(!model.session.isSlideshowActive)
        model.toggleSlideshow()
        #expect(model.session.isSlideshowActive)
        model.toggleSlideshow()
        #expect(!model.session.isSlideshowActive)
    }

    @Test("System locale resolves cleanly to ko or en")
    func systemLocaleResolution() {
        let locale = MacSystemLocale.current()
        #expect(locale == .ko || locale == .en)
    }

    @Test("Fullscreen top-hover state updates cleanly for chrome reveal (T036)")
    @MainActor
    func fullscreenTopHoverState() {
        let (dir, settingsURL) = makeTempSettings()
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: settingsURL))
        #expect(!model.isFullscreen)
        #expect(!model.isTopHovering)
        model.isFullscreen = true
        model.isTopHovering = true
        #expect(model.isTopHovering)
        model.isTopHovering = false
        #expect(!model.isTopHovering)
    }

    @Test("Multi-item drop opens the first valid local file and ignores earlier invalid URLs (T037)")
    @MainActor
    func multiItemDropFirstValidLocalFile() async throws {
        let (dir, settingsURL) = makeTempSettings()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let validFile = dir.appendingPathComponent("valid.png")
        let pngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try pngHeader.write(to: validFile)

        let model = MacViewerModel(context: ViewerAppContext(settingsStore: SettingsStore(fileURL: settingsURL), locationAccess: .direct))
        let accepted = model.handleDroppedURLs([
            URL(string: "https://example.com/blocked.png")!,
            dir.appendingPathComponent("nonexistent.png"),
            validFile,
        ])
        #expect(accepted)
        #expect(await waitUntil { model.session.currentEntry?.id == "valid.png" })
        if case .singleFile = model.session.accessMode {
            // Expected single-file mode.
        } else {
            Issue.record("Expected singleFile access mode on multi-file drop")
        }
    }

    @Test("Metal MTKView configures on-demand paused rendering and writable framebuffer (T038 / SC-007)")
    @MainActor
    func metalViewOnDemandConfiguration() {
        guard let renderer = MetalImageRenderer.makeSystemDefault() else {
            // Headless CI VM without Metal/MPS safely falls back to CALayer.
            return
        }
        let mtkView = MTKView()
        MetalImageRenderer.configure(mtkView: mtkView, device: renderer.device)
        #expect(mtkView.isPaused)
        #expect(mtkView.enableSetNeedsDisplay)
        #expect(!mtkView.framebufferOnly)
        #expect(renderer.samplerState != nil)
    }

    @Test("SettingsView, InfoHUDView, and SidebarView fit within container bounds with localized transition labels (T041)")
    @MainActor
    func swiftUIViewsFitWithoutHorizontalClipping() {
        let (dir, settingsURL) = makeTempSettings()
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: settingsURL))
        let settingsHost = NSHostingView(rootView: SettingsView(hub: model.context.settings))
        settingsHost.layoutSubtreeIfNeeded()
        let settingsSize = settingsHost.fittingSize
        #expect(settingsSize.width > 0)
        #expect(settingsSize.width <= 500)
        #expect(settingsSize.height > 0 && settingsSize.height.isFinite)

        let info = ImageInfoSnapshot(
            url: URL(fileURLWithPath: "/Users/alice/sample.png"),
            metadata: ImageMetadata(format: .png, pixelWidth: 1920, pixelHeight: 1080, frameCount: 1, fileSizeBytes: 4096, exifOrientation: .up),
            zoomScale: 1.0
        )
        let hudHost = NSHostingView(rootView: InfoHUDView(model: model, info: info))
        hudHost.layoutSubtreeIfNeeded()
        let hudSize = hudHost.fittingSize
        #expect(hudSize.width > 0 && hudSize.width.isFinite)
        #expect(hudSize.height > 0 && hudSize.height.isFinite)

        let sidebarHost = NSHostingView(rootView: SidebarView(model: model).frame(width: 220))
        sidebarHost.layoutSubtreeIfNeeded()
        let sidebarSize = sidebarHost.fittingSize
        #expect(sidebarSize.width <= 240)
        #expect(sidebarSize.height > 0 && sidebarSize.height.isFinite)

        for effect in SlideshowTransitionEffect.allCases {
            let key = "transition.\(effect.rawValue)"
            let localized = model.localized(key)
            #expect(localized != key)
        }
        #expect(model.localized("settings.localeSystem") != "settings.localeSystem")
    }

    @Test("MetalImageRenderer handles odd-width unaligned IOSurface stride without aborting")
    @MainActor
    func metalRendererHandlesOddWidthIOSurface() {
        guard let renderer = MetalImageRenderer.makeSystemDefault() else {
            return
        }
        let mtkView = MTKView(frame: NSRect(x: 0, y: 0, width: 320, height: 240), device: renderer.device)
        MetalImageRenderer.configure(mtkView: mtkView, device: renderer.device)
        let props: [IOSurfacePropertyKey: Any] = [
            .width: 123,
            .height: 77,
            .pixelFormat: kCVPixelFormatType_32BGRA,
            .bytesPerElement: 4,
            .bytesPerRow: 123 * 4,
        ]
        guard let surface = IOSurface(properties: props) else {
            Issue.record("Failed to allocate odd-width IOSurface")
            return
        }
        let ok = renderer.update(
            surface: surface,
            colorSpace: ColorSpacePayload(canonicalName: "kCGColorSpaceSRGB", iccProfileData: nil),
            pixelFormat: .bgra8,
            transform: ViewTransform(),
            in: mtkView
        )
        #expect(ok)
    }

    @Test("ThumbnailStripView fits cleanly on landscape and narrow portrait widths and ⌥⌘T cycles mode (010)")
    @MainActor
    func thumbnailStripLayoutAndModeCycle() {
        let (dir, settingsURL) = makeTempSettings()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SettingsStore(fileURL: settingsURL)
        let model = MacViewerModel(settingsStore: store)
        #expect(model.settings.thumbnailStripMode == .alwaysShow)
        model.cycleThumbnailStripMode()
        #expect(model.settings.thumbnailStripMode == .autoHide)
        #expect(store.load().settings.thumbnailStripMode == .autoHide)
        model.cycleThumbnailStripMode()
        #expect(model.settings.thumbnailStripMode == .hidden)
        model.cycleThumbnailStripMode()
        #expect(model.settings.thumbnailStripMode == .alwaysShow)

        let landscapeHost = NSHostingView(
            rootView: ThumbnailStripView(model: model, coordinator: model.thumbnailCoordinator)
                .frame(width: 1280)
        )
        landscapeHost.layoutSubtreeIfNeeded()
        #expect(landscapeHost.fittingSize.width <= 1280)
        #expect(landscapeHost.fittingSize.height <= 90)

        let portraitHost = NSHostingView(
            rootView: ThumbnailStripView(model: model, coordinator: model.thumbnailCoordinator)
                .frame(width: 640)
        )
        portraitHost.layoutSubtreeIfNeeded()
        #expect(portraitHost.fittingSize.width <= 640)
        #expect(portraitHost.fittingSize.height <= 90)

        for mode in ThumbnailStripMode.allCases {
            let key = "thumbnail.\(mode.rawValue)"
            #expect(model.localized(key) != key)
        }
        #expect(model.localized("settings.thumbnailStripMode") != "settings.thumbnailStripMode")
        #expect(model.localized("menu.thumbnailStrip") != "menu.thumbnailStrip")
        #expect(model.localized("thumbnail.placeholder") != "thumbnail.placeholder")
    }

    @Test("Fullscreen top-edge and toolbar hover keep top chrome visible and reset on exit (O4)")
    @MainActor
    func fullscreenTopChromeHoverStateTransitions() {
        let (dir, settingsURL) = makeTempSettings()
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: settingsURL))
        #expect(model.shouldShowTopChrome)

        model.isFullscreen = true
        #expect(!model.shouldShowTopChrome)

        model.isTopHovering = true
        #expect(model.shouldShowTopChrome)

        // Moving pointer from top edge onto the revealed toolbar keeps chrome visible.
        model.isTopToolbarHovering = true
        model.isTopHovering = false
        #expect(model.shouldShowTopChrome)

        // Leaving toolbar hides chrome again in fullscreen.
        model.isTopToolbarHovering = false
        #expect(!model.shouldShowTopChrome)

        // Exiting fullscreen resets both hover flags.
        model.isTopHovering = true
        model.isTopToolbarHovering = true
        model.isFullscreen = false
        #expect(!model.isTopHovering)
        #expect(!model.isTopToolbarHovering)
        #expect(model.shouldShowTopChrome)
    }
}
