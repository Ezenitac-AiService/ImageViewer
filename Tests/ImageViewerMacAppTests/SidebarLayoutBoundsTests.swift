import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("017 Sidebar and filter bar (T055)", .serialized)
@MainActor
struct SidebarLayoutBoundsTests {
    @Test("Hosted sidebar and filter bar lay out inside 640/1280 pt windows", arguments: [CGFloat(640), 1280])
    func hosted(width: CGFloat) async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        let sidebar = NSHostingView(rootView: GallerySidebarView(model: model).frame(width: 240, height: 600))
        sidebar.layoutSubtreeIfNeeded()
        #expect(sidebar.fittingSize.width <= 240.5)
        let bar = NSHostingView(rootView: FilterBarView(model: model).frame(width: width))
        bar.frame = CGRect(x: 0, y: 0, width: width, height: 36)
        bar.layoutSubtreeIfNeeded()
        #expect(bar.fittingSize.width <= width + 0.5)
    }

    @Test("The sidebar stays open or closed when another folder, archive, or file is opened (018 T109)")
    func staysOpenAcrossContainers() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let loose = try GalleryFixtureBuilder.writeImage("loose.png", in: tree.parent)
        let model = GalleryTestModel.make(settingsDir: tree.root)
        #expect(!model.session.isSidebarVisible)  // hidden at launch (008)
        await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        #expect(!model.session.isSidebarVisible)
        model.toggleSidebar()
        await model.openContainer(try #require(ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent)), origin: .user)
        #expect(model.session.isSidebarVisible)
        model.openArchive(url: tree.parent.appendingPathComponent("C.cbz"), acquireSecurityScope: false)
        #expect(await waitUntil { model.isArchiveSession })
        #expect(model.session.isSidebarVisible)
        await model.goUp()
        #expect(model.session.isSidebarVisible)
        model.openSingleFile(url: loose, acquireSecurityScope: false)
        #expect(model.session.isSidebarVisible)
        model.toggleSidebar()
        await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        #expect(!model.session.isSidebarVisible)
    }

    @Test("Lazy expansion lists only non-symlink folders and archive leaves, natural order, rooted at the authorized root")
    func lazyTree() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        try GalleryFixtureBuilder.writeImage("loose.png", in: tree.parent)
        let model = FolderTreeModel(placeReader: PlaceReader(access: LocationAccess.direct, volumes: MountedVolumes()))
        model.setRoot(tree.parent, sortMode: .windowsCompatible)
        #expect(await waitUntil { model.isExpanded(tree.parent) })
        #expect(model.root?.path == ContainerLocation.canonicalize(tree.parent).path)
        let top = model.children[ContainerLocation.canonicalize(tree.parent).path] ?? []
        #expect(top.map(\.name) == ["A", "B.zip", "C.cbz", "D", "E.zip", "F"])
        #expect(model.children.count == 1)  // nothing below loads until expanded
        model.toggle(tree.folderA, sortMode: .windowsCompatible)
        #expect(await waitUntil { model.isExpanded(tree.folderA) })
        #expect(model.expanded.contains(ContainerLocation.canonicalize(tree.folderA).path))
        #expect((model.children[ContainerLocation.canonicalize(tree.folderA).path] ?? []).isEmpty)
        // Never lists outside the root.
        #expect(model.load(tree.root, sortMode: .windowsCompatible).isEmpty)
    }

    @Test("Choosing a folder shows its subfolders and never folds the tree above it (018 T110)")
    func expansion() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        try GalleryFixtureBuilder.makeFolder("inner", in: tree.folderA)
        let model = FolderTreeModel(placeReader: PlaceReader(access: LocationAccess.direct, volumes: MountedVolumes()))
        model.setRoot(tree.parent, sortMode: .windowsCompatible)
        #expect(await waitUntil { model.isExpanded(tree.parent) })  // the root starts open
        #expect(!model.isExpanded(tree.folderA))
        model.expand(tree.folderA, sortMode: .windowsCompatible)
        #expect(await waitUntil { model.isExpanded(tree.folderA) })
        #expect(model.isExpanded(tree.parent))
        #expect(model.children[ContainerLocation.canonicalize(tree.folderA).path]?.map(\.name) == ["inner"])
        // Choosing it again keeps it open; only the arrow folds.
        model.expand(tree.folderA, sortMode: .windowsCompatible)
        #expect(model.isExpanded(tree.folderA))
        model.toggle(tree.folderA, sortMode: .windowsCompatible)
        #expect(!model.isExpanded(tree.folderA))
        #expect(model.isExpanded(tree.parent))
        model.toggle(tree.parent, sortMode: .windowsCompatible)
        #expect(!model.isExpanded(tree.parent))
    }

    @Test("A refresh lists new and missing folders and keeps the open ones open (018 T113)")
    func refreshKeepsExpansion() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let gone = try GalleryFixtureBuilder.makeFolder("gone", in: tree.parent)
        _ = try GalleryFixtureBuilder.makeFolder("inner", in: gone)
        let model = FolderTreeModel(placeReader: PlaceReader(access: LocationAccess.direct, volumes: MountedVolumes()))
        model.setRoot(tree.parent, sortMode: .windowsCompatible)
        #expect(await waitUntil { model.isExpanded(tree.parent) })
        model.expand(tree.folderA, sortMode: .windowsCompatible)
        model.expand(gone, sortMode: .windowsCompatible)
        #expect(await waitUntil { model.isExpanded(tree.folderA) && model.isExpanded(gone) })
        func names(_ folder: URL) -> [String] {
            (model.children[ContainerLocation.canonicalize(folder).path] ?? []).map(\.name)
        }
        _ = try GalleryFixtureBuilder.makeFolder("made", in: tree.parent)
        _ = try GalleryFixtureBuilder.makeFolder("deep", in: tree.folderA)
        try FileManager.default.moveItem(at: gone, to: tree.root.appendingPathComponent("elsewhere"))
        await model.refresh(sortMode: .windowsCompatible)
        #expect(names(tree.parent).contains("made"))
        #expect(!names(tree.parent).contains("gone"))
        #expect(names(tree.folderA) == ["deep"])
        #expect(model.isExpanded(tree.parent))
        #expect(model.isExpanded(tree.folderA))
        #expect(!model.isExpanded(gone))
        #expect(model.children[ContainerLocation.canonicalize(gone).path] == nil)
    }

    @Test("File actions that change folders ask the sidebar tree to refresh (018 T113)")
    func fileActionsRefreshTheTree() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let destination = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        func items(_ kind: ItemKind) -> [BrowserItem] { model.browserItems.filter { $0.kind == kind } }
        func refreshes(_ action: () async -> Void) async -> Bool {
            let before = model.folderTreeRevision
            await action()
            return model.folderTreeRevision != before
        }
        model.requestNewFolderFromSelection(Array(items(.image).prefix(2)))
        #expect(await refreshes { await model.confirmNewFolder() })
        #expect(await refreshes { await model.undoAndWait() })
        let folder = try #require(items(.folder).first)
        #expect(await refreshes { await model.copyItems([folder], to: destination) })
        #expect(await refreshes { await model.runBatchTrash([folder]) })
        #expect(await refreshes { await model.undoAndWait() })
        #expect(await !refreshes { await model.copyItems(Array(items(.image).prefix(1)), to: destination) })
    }

    @Test("Settings works and keeps its layout with no viewer window open (019 T013)", arguments: [AppLocale.ko, .en])
    func settingsWithoutSession(locale: AppLocale) throws {
        let dir = try GalleryFixtureBuilder.makeTempRoot("iv-019-settings")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(fileURL: dir.appendingPathComponent("s.json"))
        let hub = AppSettingsHub(store: store)
        #expect(hub.allSessions.isEmpty)
        hub.update { $0.locale = locale; $0.wheelSensitivity = 4 }
        #expect(store.load().settings.wheelSensitivity == 4)
        let alone = NSHostingView(rootView: SettingsView(hub: hub)).fittingSize
        let model = MacViewerModel(settingsStore: store)
        #expect(alone.width > 0 && alone.height > 0)
        #expect(alone == NSHostingView(rootView: SettingsView(hub: model.context.settings)).fittingSize)
    }

    @Test("The tab settings fit the settings window without cut-off text (019 T052)", arguments: [AppLocale.ko, .en])
    func tabSettingsLayout(locale: AppLocale) throws {
        let dir = try GalleryFixtureBuilder.makeTempRoot("iv-019-tab-settings")
        defer { try? FileManager.default.removeItem(at: dir) }
        let hub = AppSettingsHub(store: SettingsStore(fileURL: dir.appendingPathComponent("s.json")))
        hub.update { $0.locale = locale }
        let table = try #require(NSDictionary(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ImageViewerMacApp/Resources/\(locale.rawValue).lproj/Localizable.strings")) as? [String: String])
        for key in ["finderOpen", "finderOpen.newWindow", "finderOpen.newTab", "restore", "restore.detail"] {
            #expect(table["settings.019.\(key)"]?.isEmpty == false)
        }
        func width(_ key: String) -> CGFloat {
            NSAttributedString(string: table["settings.019.\(key)"] ?? "", attributes: [.font: NSFont.systemFont(ofSize: 13)]).size().width
        }
        let inner: CGFloat = 440  // the settings window without its padding
        #expect(width("finderOpen") + 8 + 220 <= inner && width("restore") + 24 <= inner)
        #expect(max(width("finderOpen.newWindow"), width("finderOpen.newTab")) <= 180)
        // The explanation wraps instead of being cut off.
        let narrow = NSHostingView(rootView: TabSettingsSection(hub: hub).frame(width: inner)).fittingSize
        let wide = NSHostingView(rootView: TabSettingsSection(hub: hub).frame(width: 3_000)).fittingSize
        let caption = NSFont.preferredFont(forTextStyle: .caption1)
        let detail = NSAttributedString(string: table["settings.019.restore.detail"] ?? "", attributes: [.font: caption]).size().width
        #expect(narrow.width == inner && (detail > inner ? narrow.height > wide.height : narrow.height >= wide.height))
        #expect(locale == .ko || detail > inner, "one language has to show the wrapping")
    }

    @Test("No tree in single-file mode (Q25)")
    func noTreeInSingleFile() throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        model.openSingleFile(url: tree.folderA.appendingPathComponent("a1.png"))
        #expect(model.authorizedParentRootURL == nil)
        let treeModel = FolderTreeModel()
        treeModel.setRoot(model.authorizedParentRootURL, sortMode: .windowsCompatible)
        #expect(treeModel.root == nil && treeModel.children.isEmpty)
    }

    @Test("⌘F opens the bar; Esc clears the text first, then closes")
    func filterBarToggle() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false)
        model.toggleFilterBar()
        #expect(model.isFilterBarVisible)
        model.filterText = "a1"
        model.escapeFilterBar()
        #expect(model.filterText.isEmpty && model.isFilterBarVisible)
        model.escapeFilterBar()
        #expect(!model.isFilterBarVisible)
        model.isRenamePresented = true
        model.toggleFilterBar()
        #expect(!model.isFilterBarVisible)
    }
}

@Suite("017 Favorites from the folder tree (T069, T070, FR-007 Q26)", .serialized)
@MainActor
struct TreeFavoritesTests {
    @Test("A tree folder node can be added once; duplicates and archives are refused with a notice")
    func addFromTree() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)

        model.addFolderToFavorites(tree.folderA)
        #expect(model.settings.favoriteFolders.count == 1)
        model.addFolderToFavorites(tree.folderA)
        #expect(model.settings.favoriteFolders.count == 1)
        #expect(model.gallery.notice?.text == model.localized("favorites.error.duplicate"))
        model.addFolderToFavorites(tree.archiveB)
        #expect(model.settings.favoriteFolders.count == 1)
        #expect(model.gallery.notice?.text == model.localized("favorites.error.notAFolder"))
    }

    @Test("At 20 favorites the limit is reported, never silently ignored")
    func limitNotice() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        for index in 0..<AppSettings.maxFavoriteFolders {
            model.addFolderToFavorites(try GalleryFixtureBuilder.makeFolder("fav\(index)", in: tree.root))
        }
        #expect(model.settings.favoriteFolders.count == AppSettings.maxFavoriteFolders)
        #expect(model.isFavoritesLimitReached)
        #expect(model.favoritesLimitNotice == model.localized("favorites.error.limit"))
        model.addFolderToFavorites(tree.folderA)
        #expect(model.settings.favoriteFolders.count == AppSettings.maxFavoriteFolders)
        #expect(model.gallery.notice?.text == model.localized("favorites.error.limit"))
    }
}
