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
    func hosted(width: CGFloat) throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        model.openFolder(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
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
        model.openFolder(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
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
        model.openFolder(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        #expect(!model.session.isSidebarVisible)
    }

    @Test("Lazy expansion lists only non-symlink folders and archive leaves, natural order, rooted at the authorized root")
    func lazyTree() throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        try GalleryFixtureBuilder.writeImage("loose.png", in: tree.parent)
        let model = FolderTreeModel()
        model.setRoot(tree.parent, sortMode: .windowsCompatible)
        #expect(model.root?.path == ContainerLocation.canonicalize(tree.parent).path)
        let top = model.children[ContainerLocation.canonicalize(tree.parent).path] ?? []
        #expect(top.map(\.name) == ["A", "B.zip", "C.cbz", "D", "E.zip", "F"])
        #expect(model.children.count == 1)  // nothing below loads until expanded
        model.toggle(tree.folderA, sortMode: .windowsCompatible)
        #expect(model.expanded.contains(ContainerLocation.canonicalize(tree.folderA).path))
        #expect((model.children[ContainerLocation.canonicalize(tree.folderA).path] ?? []).isEmpty)
        // Never lists outside the root.
        #expect(model.load(tree.root, sortMode: .windowsCompatible).isEmpty)
    }

    @Test("Choosing a folder shows its subfolders and never folds the tree above it (018 T110)")
    func expansion() throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        try GalleryFixtureBuilder.makeFolder("inner", in: tree.folderA)
        let model = FolderTreeModel()
        model.setRoot(tree.parent, sortMode: .windowsCompatible)
        #expect(model.isExpanded(tree.parent))  // the root starts open
        #expect(!model.isExpanded(tree.folderA))
        model.expand(tree.folderA, sortMode: .windowsCompatible)
        #expect(model.isExpanded(tree.folderA))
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
    func filterBarToggle() throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        model.openFolder(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false)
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
    func addFromTree() throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        model.openFolder(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)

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
    func limitNotice() throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        model.openFolder(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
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
