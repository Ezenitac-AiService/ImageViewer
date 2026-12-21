import AppKit
import CoreGraphics
import Foundation
import ImageIO
import ImageViewerCore
import SwiftUI

/// Main actor view model coordinating viewer session, settings, bookmarks,
/// cancellable background decoding (`GenerationCoordinator`), and animation playback.
@MainActor
public final class MacViewerModel: ObservableObject {
    @Published public var session: ViewerSession
    @Published public var settings: AppSettings
    @Published public var currentImage: CGImage?
    @Published public var diagnosticMessage: String?

    private let settingsStore: SettingsPersisting
    private let bookmarkStore: FolderBookmarkStoring
    private let enumerator: DirectoryEnumerating
    private let decoder: ImageDecoding
    private let filePanel: FilePanelPresenting?
    private let generationCoordinator = GenerationCoordinator()
    private let animationPlayer = AnimationPlayer()
    private var decodeTask: Task<Void, Never>?
    private var slideshowTask: Task<Void, Never>?
    private var activeSecurityScopedFolder: URL?

    public init(
        settingsStore: SettingsPersisting = SettingsStore(fileURL: SettingsStore.defaultContainerURL()),
        bookmarkStore: FolderBookmarkStoring = MacBookmarkStore(),
        enumerator: DirectoryEnumerating = DirectoryEnumerator(),
        decoder: ImageDecoding = ImageIODecoder(),
        filePanel: FilePanelPresenting? = nil
    ) {
        self.settingsStore = settingsStore
        self.bookmarkStore = bookmarkStore
        self.enumerator = enumerator
        self.decoder = decoder
        self.filePanel = filePanel
        let loadResult = settingsStore.load()
        self.settings = loadResult.settings
        self.session = ViewerSession(
            accessMode: .folder(rootURL: URL(fileURLWithPath: "/"), bookmarkState: .none),
            slideshowIntervalSeconds: loadResult.settings.slideshowIntervalSeconds,
            localePreference: loadResult.settings.locale
        )
        if let err = loadResult.recoveredFromError {
            self.diagnosticMessage = LocalizedStrings.message(for: err, locale: loadResult.settings.locale)
        }
    }

    public func openSingleFile(url: URL) {
        stopSlideshow()
        releaseActiveFolderScope()
        session = ViewerSession(
            accessMode: .singleFile(url: url),
            entries: [ImageEntry(id: url.lastPathComponent, url: url, detectedFormat: nil, fileSizeBytes: 0)],
            currentIndex: 0,
            slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
            localePreference: settings.locale
        )
        scheduleDecode(url: url)
    }

    public func openFolder(url: URL, persistBookmark: Bool = true) {
        stopSlideshow()
        releaseActiveFolderScope()
        do {
            let entries = try enumerator.enumerateImages(in: url)
            var bookmarkState: BookmarkState = .none
            if persistBookmark, let bookmark = try? bookmarkStore.createBookmark(for: url) {
                settings.lastFolderBookmarkData = bookmark
                try? settingsStore.save(settings)
                bookmarkState = .active
            }
            session = ViewerSession(
                accessMode: .folder(rootURL: url, bookmarkState: bookmarkState),
                entries: entries,
                currentIndex: entries.isEmpty ? nil : 0,
                slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
                localePreference: settings.locale
            )
            if let first = session.currentEntry {
                scheduleDecode(url: first.url)
            } else {
                currentImage = nil
            }
        } catch {
            diagnosticMessage = LocalizedStrings.message(for: .sandboxAccessDenied, locale: settings.locale)
        }
    }

    public func grantParentFolderFromPanel() {
        let suggested: URL?
        if case .singleFile(let fileURL) = session.accessMode {
            suggested = fileURL.deletingLastPathComponent()
        } else {
            suggested = nil
        }
        guard let folderURL = filePanel?.chooseParentFolder(suggestedURL: suggested) else { return }
        if folderURL.startAccessingSecurityScopedResource() {
            activeSecurityScopedFolder = folderURL
        }
        openFolder(url: folderURL, persistBookmark: true)
    }

    public func nextImage() {
        guard session.nextImage(), let entry = session.currentEntry else { return }
        scheduleDecode(url: entry.url)
    }

    public func previousImage() {
        guard session.previousImage(), let entry = session.currentEntry else { return }
        scheduleDecode(url: entry.url)
    }

    public func toggleSlideshow() {
        if session.isSlideshowActive {
            stopSlideshow()
            return
        }
        session.isSlideshowActive = true
        let interval = session.slideshowIntervalSeconds
        slideshowTask = Task { [weak self] in
            while !Task.isCancelled {
                let nanos = UInt64(max(interval, 0.5) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled else { break }
                await MainActor.run {
                    self?.nextImage()
                }
            }
        }
    }

    public func stopSlideshow() {
        slideshowTask?.cancel()
        slideshowTask = nil
        session.isSlideshowActive = false
    }

    public func updateSettings(maxPixelMegapixels: Int, slideshowIntervalSeconds: Double, locale: AppLocale) {
        let updated = AppSettings(
            schemaVersion: AppSettings.currentSchemaVersion,
            locale: locale,
            maxPixelMegapixels: maxPixelMegapixels,
            slideshowIntervalSeconds: slideshowIntervalSeconds,
            lastFolderBookmarkData: settings.lastFolderBookmarkData
        )
        settings = updated
        session.setSlideshowInterval(updated.slideshowIntervalSeconds)
        session.localePreference = updated.locale
        do {
            try settingsStore.save(updated)
        } catch let err as ViewerError {
            diagnosticMessage = LocalizedStrings.message(for: err, locale: updated.locale)
        } catch {
            diagnosticMessage = LocalizedStrings.message(for: .settingsCorruptedOrOversized, locale: updated.locale)
        }
    }

    public func localized(_ key: String) -> String {
        let bundle: Bundle
        if Bundle.main.bundleURL.pathExtension == "app",
           Bundle.main.path(forResource: "Localizable", ofType: "strings") != nil {
            bundle = .main
        } else {
            bundle = .module
        }
        return NSLocalizedString(key, bundle: bundle, comment: "")
    }

    private func scheduleDecode(url: URL) {
        decodeTask?.cancel()
        let limits = ResourceLimits(maxPixelCount: Int64(settings.maxPixelMegapixels) * 1_000_000)
        let locale = settings.locale
        let decoder = self.decoder
        let coordinator = self.generationCoordinator
        let player = self.animationPlayer

        decodeTask = Task { [weak self] in
            await player.stop()
            let token = await coordinator.advance()
            do {
                let meta = try await Task.detached(priority: .userInitiated) {
                    try decoder.inspectMetadata(url: url, limits: limits)
                }.value

                guard await coordinator.isCurrent(token), !Task.isCancelled else { return }

                let decodedCG: CGImage? = await Task.detached(priority: .userInitiated) {
                    autoreleasepool {
                        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
                        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
                            return nil
                        }
                        return CGImageSourceCreateImageAtIndex(source, 0, sourceOptions as CFDictionary)
                    }
                }.value

                guard await coordinator.isCurrent(token), !Task.isCancelled else { return }

                guard let image = decodedCG else {
                    self?.currentImage = nil
                    self?.diagnosticMessage = LocalizedStrings.message(for: .decodeFailed, locale: locale)
                    return
                }
                self?.diagnosticMessage = nil
                self?.currentImage = image

                if meta.frameCount > 1 {
                    await player.start(url: url, format: meta.format, limits: limits) { [weak self] frameImage in
                        self?.currentImage = frameImage
                    }
                }
            } catch let err as ViewerError {
                guard await coordinator.isCurrent(token), !Task.isCancelled else { return }
                self?.currentImage = nil
                self?.diagnosticMessage = LocalizedStrings.message(for: err, locale: locale)
            } catch {
                guard await coordinator.isCurrent(token), !Task.isCancelled else { return }
                self?.currentImage = nil
                self?.diagnosticMessage = LocalizedStrings.message(for: .decodeFailed, locale: locale)
            }
        }
    }

    private func releaseActiveFolderScope() {
        activeSecurityScopedFolder?.stopAccessingSecurityScopedResource()
        activeSecurityScopedFolder = nil
    }
}

/// Application delegate receiving Finder "Open With" and Dock drag-and-drop file URLs.
@MainActor
public final class ImageViewerAppDelegate: NSObject, NSApplicationDelegate {
    public weak var model: MacViewerModel?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        guard let first = urls.first else { return }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: first.path, isDirectory: &isDir), isDir.boolValue {
            model?.openFolder(url: first, persistBookmark: true)
        } else {
            model?.openSingleFile(url: first)
        }
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

/// Native macOS SwiftUI application entry point.
@main
public struct ImageViewerApp: App {
    @NSApplicationDelegateAdaptor(ImageViewerAppDelegate.self) private var appDelegate
    @StateObject private var model = MacViewerModel(filePanel: MacFilePanel())

    public init() {
        // Lock concrete leaf-UTI allowlist once before any ImageIO call executes.
        _ = MacStartupAllowlist.enforce()
    }

    public var body: some Scene {
        WindowGroup {
            MainViewerView(model: model)
                .frame(minWidth: 640, minHeight: 420)
                .onAppear {
                    appDelegate.model = model
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(model.localized("menu.open")) {
                    if let url = MacFilePanel().chooseImageOrFolder() {
                        var isDir: ObjCBool = false
                        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                            model.openFolder(url: url)
                        } else {
                            model.openSingleFile(url: url)
                        }
                    }
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            CommandMenu("Navigation") {
                Button(model.localized("menu.previous")) {
                    model.previousImage()
                }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .disabled(!model.session.canNavigateSiblings)

                Button(model.localized("menu.next")) {
                    model.nextImage()
                }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .disabled(!model.session.canNavigateSiblings)

                Divider()

                Button(model.localized("menu.slideshow")) {
                    model.toggleSlideshow()
                }
                .keyboardShortcut(" ", modifiers: [])
                .disabled(!model.session.canNavigateSiblings)
            }
        }

        Settings {
            SettingsView(model: model)
                .frame(width: 440, height: 280)
        }
    }
}

/// Main viewer shell displaying the AppKit/CoreAnimation canvas and sandbox status banner.
public struct MainViewerView: View {
    @ObservedObject var model: MacViewerModel

    public var body: some View {
        VStack(spacing: 0) {
            if case .singleFile = model.session.accessMode {
                HStack {
                    Text(model.localized("banner.singleFile"))
                        .font(.callout)
                    Spacer()
                    Button(model.localized("menu.grantFolder")) {
                        model.grantParentFolderFromPanel()
                    }
                }
                .padding(8)
                .background(Color.accentColor.opacity(0.12))
            }

            if let diagnostic = model.diagnosticMessage {
                Text(LogRedactor.sanitize(diagnostic))
                    .foregroundColor(.red)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08))
            }

            ZStack {
                ImageCanvasView(
                    image: model.currentImage,
                    zoomScale: model.session.zoomScale,
                    panOffset: model.session.panOffset
                )
                if model.currentImage == nil {
                    Text(model.localized("empty.prompt"))
                        .foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Interactive Settings view persisting validated bounded JSON settings (`<= 64 KB`).
public struct SettingsView: View {
    @ObservedObject var model: MacViewerModel

    public var body: some View {
        Form {
            Stepper(
                value: Binding(
                    get: { model.settings.maxPixelMegapixels },
                    set: { model.updateSettings(maxPixelMegapixels: $0, slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: model.settings.locale) }
                ),
                in: AppSettings.minMegapixels...AppSettings.maxMegapixels,
                step: 10
            ) {
                Text("\(model.localized("settings.maxPixels")): \(model.settings.maxPixelMegapixels)")
            }

            Stepper(
                value: Binding(
                    get: { model.settings.slideshowIntervalSeconds },
                    set: { model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels, slideshowIntervalSeconds: $0, locale: model.settings.locale) }
                ),
                in: AppSettings.minSlideshowInterval...AppSettings.maxSlideshowInterval,
                step: 0.5
            ) {
                Text("\(model.localized("settings.slideshowInterval")): \(String(format: "%.1f", model.settings.slideshowIntervalSeconds))")
            }

            Picker(
                model.localized("settings.language"),
                selection: Binding(
                    get: { model.settings.locale },
                    set: { model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels, slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: $0) }
                )
            ) {
                Text("System").tag(AppLocale.system)
                Text("한국어").tag(AppLocale.ko)
                Text("English").tag(AppLocale.en)
            }

            Divider()

            Text(model.localized("about.license"))
                .font(.footnote)
            Text(model.localized("about.iosPending"))
                .font(.caption)
                .foregroundColor(.secondary)
            Text(model.localized("about.adHocBookmark"))
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding()
    }
}
