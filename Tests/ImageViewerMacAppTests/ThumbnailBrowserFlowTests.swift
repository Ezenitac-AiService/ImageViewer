import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("013 Thumbnail Browser Flow & Layout Bounds Tests")
struct ThumbnailBrowserFlowTests {
    @MainActor
    @Test("ThumbnailBrowserView fits cleanly on 1280 pt and 640 pt widths in grid and waterfall modes")
    func browserLayoutBoundsAndLocalization() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("browser-ui-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let model = MacViewerModel(settingsStore: store)
        model.session = ViewerSession(
            accessMode: .folder(rootURL: dir, bookmarkState: .active),
            entries: (1...6).map {
                ImageEntry(id: "\($0).png", url: dir.appendingPathComponent("\($0).png"), detectedFormat: nil, fileSizeBytes: 10)
            },
            currentIndex: 0
        )

        for style in BrowserLayoutStyle.allCases {
            model.updateSettings(maxPixelMegapixels: 150, slideshowIntervalSeconds: 3.0, locale: .en, browserLayoutStyle: style)
            let landHost = NSHostingView(
                rootView: ThumbnailBrowserView(model: model, coordinator: model.thumbnailCoordinator)
                    .frame(width: 1280, height: 720)
            )
            landHost.layoutSubtreeIfNeeded()
            #expect(landHost.fittingSize.width <= 1280)

            let portHost = NSHostingView(
                rootView: ThumbnailBrowserView(model: model, coordinator: model.thumbnailCoordinator)
                    .frame(width: 640, height: 960)
            )
            portHost.layoutSubtreeIfNeeded()
            #expect(portHost.fittingSize.width <= 640)
        }

        for key in [
            "menu.browserMode", "menu.prevFolder", "menu.nextFolder",
            "settings.browserLayoutStyle", "browser.grid", "browser.waterfall",
            "settings.recursiveSubfolders", "error.folderJumpNeedsParent",
        ] {
            #expect(model.localized(key) != key)
        }
    }

    @MainActor
    @Test("Browser toggle, single-click open, and R1 sibling-folder guard without parent grant")
    func browserToggleAndFolderJumpGuard() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("browser-flow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: dir.appendingPathComponent("1.png"))
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: dir.appendingPathComponent("2.png"))
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let model = MacViewerModel(context: ViewerAppContext(settingsStore: store, locationAccess: .direct))
        await model.openFolderAndWait(url: dir, persistBookmark: false)

        #expect(model.viewMode == .singleImage)
        model.toggleBrowserMode()
        #expect(model.viewMode == .browser)
        model.openEntryFromBrowser(at: 1)
        #expect(model.viewMode == .singleImage)
        #expect(model.session.currentIndex == 1)

        // No authorized parent above `dir` -> must fail safely with guidance (`R1`).
        model.navigateSiblingFolder(direction: .next)
        #expect(model.diagnosticMessage == model.localized("error.folderJumpNeedsParent"))
    }
}

@Suite("017 Gallery browser cards and layouts (T033, SC-002)", .serialized)
@MainActor
struct GalleryBrowserCardTests {
    private func folderModel() async throws -> (GalleryFixtureBuilder.SiblingTree, MacViewerModel) {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        let model = GalleryTestModel.make(settingsDir: tree.root)
        await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        return (tree, model)
    }

    @Test("Hosted browser at 640/1280 pt in every layout keeps every card frame inside the bounds",
          arguments: [BrowserLayoutStyle.grid, .waterfall, .justified], [CGFloat(640), 1280])
    func hostedLayouts(style: BrowserLayoutStyle, width: CGFloat) async throws {
        let (tree, model) = try await folderModel()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        await model.scanCoordinator.waitUntilIdle()
        model.updateGallerySettings { $0.browserLayoutStyle = style }
        model.viewMode = .browser
        let host = NSHostingView(rootView: ThumbnailBrowserView(model: model, coordinator: model.thumbnailCoordinator))
        host.frame = CGRect(x: 0, y: 0, width: width, height: 700)
        host.layoutSubtreeIfNeeded()

        let items = model.browserItems
        #expect(items.count == 6)  // A, B.zip, C.cbz, D, E.zip, F (S is a symlink)
        #expect(items.allSatisfy { $0.kind.isContainer })
        let frames = model.browserFrames(for: items, width: model.browserContentWidth)
        #expect(model.browserContentWidth > 0 && model.browserContentWidth <= width)
        #expect(frames.allSatisfy { $0.minX >= 0 && $0.maxX <= model.browserContentWidth + 0.5 })
    }

    @Test("Cards show ≤3 tag dots plus +N, ZIP/CBZ/lock/animated badges and MM:SS")
    func cardContent() {
        let url = URL(fileURLWithPath: "/tmp/x")
        let tagged = BrowserItem(id: "t.png", kind: .image, name: "t.png", url: url, tags: [.red, .blue, .green, .gray, .purple])
        let dots = BrowserCardContent(item: tagged).tagDots
        #expect(dots.colors == [.red, .green, .blue])
        #expect(dots.overflow == 2)
        #expect(BrowserCardContent(item: BrowserItem(id: "z", kind: .archive(.zip), name: "z.zip", url: url)).badgeKey == "card.badge.zip")
        #expect(BrowserCardContent(item: BrowserItem(id: "c", kind: .archive(.cbz), name: "c.cbz", url: url)).badgeKey == "card.badge.cbz")
        #expect(BrowserCardContent(item: BrowserItem(id: "c", kind: .archive(.cbz), name: "c.cbz", url: url), archiveState: .encrypted).badgeKey == "card.badge.locked")
        #expect(BrowserCardContent(item: BrowserItem(id: "g", kind: .image, name: "g.gif", url: URL(fileURLWithPath: "/tmp/g.gif"))).badgeKey == "card.badge.animated")
        #expect(ContainerScanCoordinator.durationText(65.9) == "01:05")
        #expect(ContainerScanCoordinator.durationText(3_725) == "1:02:05")
    }

    @Test("showCardMetadataLine toggles the second line")
    func metadataLine() async throws {
        let (tree, model) = try await folderModel()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let withLine = model.browserCardTextHeight
        model.updateGallerySettings { $0.showCardMetadataLine = !$0.showCardMetadataLine }
        #expect(model.browserCardTextHeight != withLine)
        #expect(abs(model.browserCardTextHeight - withLine) == BrowserCardView.metadataHeight)
    }

    @Test("folderPreviewStyle selects collage (4), cover (1) or icon (none)", arguments: [
        (FolderPreviewStyle.collage, 2), (.singleCover, 1), (.icon, 0),
    ])
    func folderPreviews(style: FolderPreviewStyle, expected: Int) async throws {
        let (tree, model) = try await folderModel()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        model.updateGallerySettings { $0.folderPreviewStyle = style }
        #expect(await waitUntil { model.relistTask == nil })
        await model.scanCoordinator.waitUntilIdle()
        let id = try #require(model.scanCoordinator.containers.first { $0.url.lastPathComponent == "A" }?.id)
        #expect(await waitUntil { (model.scanCoordinator.folderPreviewURLs[id] ?? []).count == expected })
        #expect((model.scanCoordinator.folderPreviewURLs[id] ?? []).count == expected)
        #expect(ContainerScanCoordinator.directImageURLs(in: tree.folderA, limit: 4, sortMode: .windowsCompatible).map(\.lastPathComponent) == ["a1.png", "a2.png"])
    }

    @Test("An encrypted archive card gets a lock badge only: no cover, no password prompt")
    func encryptedArchiveCard() async throws {
        let (tree, model) = try await folderModel()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        await model.scanCoordinator.waitUntilIdle()
        let item = try #require(model.browserItems.first { $0.url.lastPathComponent == "C.cbz" })
        #expect(model.scanCoordinator.archiveStates[item.id] == .encrypted)
        #expect(item.isEncryptedArchive)
        #expect(model.scanCoordinator.archiveCovers[item.id] == nil)
        #expect(!model.isArchivePasswordPresented)
        let corrupt = try #require(model.browserItems.first { $0.url.lastPathComponent == "E.zip" })
        #expect(model.scanCoordinator.archiveStates[corrupt.id] == .corrupt)
    }

    @Test("Results from a superseded scan are dropped (zero late writes, SC-006)")
    func staleGenerationDropped() async throws {
        let (tree, model) = try await folderModel()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let scan = model.scanCoordinator
        let stale = Task { await scan.rescan(folder: tree.parent, sortMode: .windowsCompatible, previewStyle: .collage) }
        await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false)
        _ = await stale.value
        await scan.waitUntilIdle()
        try await Task.sleep(for: .milliseconds(100))
        #expect(scan.containers.isEmpty)
        #expect(scan.archiveStates.isEmpty)
        #expect(scan.archiveCovers.isEmpty)
    }

    @Test("↓ in the browser moves the selection by row and clamps at the last row")
    func browserRowSelection() async throws {
        let (tree, model) = try await folderModel()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        model.viewMode = .browser
        model.browserContentWidth = 640
        model.updateGallerySettings { $0.browserLayoutStyle = .grid; $0.thumbnailCardSize = 200 }  // 3 columns
        let items = model.browserItems
        model.browserSelectedID = items[1].id
        model.moveBrowserSelection(.down)
        #expect(model.browserSelectedID == items[4].id)
        model.moveBrowserSelection(.down)
        #expect(model.browserSelectedID == items[4].id)
        model.moveBrowserSelection(.up)
        #expect(model.browserSelectedID == items[1].id)
    }
}

@Suite("017 Recursive mode hides container cards (T068, FR-006 Q21)", .serialized)
@MainActor
struct RecursiveContainerCardTests {
    @Test("Recursive ON lists only flattened media; OFF lists containers first")
    func recursiveHidesContainers() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        try GalleryFixtureBuilder.writeImage("top.png", in: tree.parent)

        await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        #expect(model.browserItems.contains { $0.kind.isContainer })

        model.updateSettings(
            maxPixelMegapixels: model.settings.maxPixelMegapixels,
            slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds,
            locale: model.settings.locale,
            recursiveSubfoldersEnabled: true
        )
        await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        let items = model.browserItems
        #expect(!items.isEmpty)
        #expect(items.allSatisfy { !$0.kind.isContainer })
        #expect(model.mediaSummary.archives == nil)
    }
}
