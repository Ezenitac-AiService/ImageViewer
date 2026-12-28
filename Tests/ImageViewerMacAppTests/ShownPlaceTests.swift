import Foundation
import ImageViewerCore
import Testing
@testable import ImageViewerMacApp

/// Covers T009 & T010: `ShownPlace` canonical cache eliminates disk queries across drawing,
/// shortcuts, breadcrumbs, sidebar rows, file-change routing, group validation, and string-only
/// canonical path keys.
@Suite("027 ShownPlace canonical cache (T009–T010)", .serialized)
@MainActor
struct ShownPlaceTests {
    private func makeTempRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShownPlaceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func makeModel(
        in tempRoot: URL,
        volumes: MountedVolumes = MountedVolumes(provider: {
            [MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 2), isLocal: true)]
        })
    ) -> MacViewerModel {
        let store = SettingsStore(fileURL: tempRoot.appendingPathComponent("settings-\(UUID().uuidString).json"))
        let context = ViewerAppContext(settingsStore: store, locationAccess: .direct)
        let model = MacViewerModel(context: context, settingsStore: store)
        model.mountedVolumes = volumes
        model.mountedVolumes.refresh()
        return model
    }

    // MARK: - ShownPlace value type

    @Test("ShownPlace stores canonical URL, root, and writability")
    func shownPlaceStoresCanonicalURLRootAndWritability() {
        let rawURL = URL(fileURLWithPath: "/private/var/folders/ab/test/sub/", isDirectory: true)
        let rawRoot = URL(fileURLWithPath: "/private/var/folders/ab/test/", isDirectory: true)
        let place = ShownPlace(url: rawURL, root: rawRoot, isWritable: true)

        #expect(place.url.path == "/private/var/folders/ab/test/sub")
        #expect(place.root.path == "/private/var/folders/ab/test")
        #expect(place.path == "/private/var/folders/ab/test/sub")
        #expect(place.rootPath == "/private/var/folders/ab/test")
        #expect(place.isWritable)
    }

    @Test("openFolder populates ShownPlace with canonical paths and writability")
    func openFolderPopulatesShownPlaceWithCanonicalPathsAndWritability() async throws {
        let tempRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let folder = tempRoot.appendingPathComponent("album", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let model = makeModel(in: tempRoot)
        let opened = await model.openFolderAndWait(url: folder, persistBookmark: false)
        #expect(opened)

        let expected = ContainerLocation.canonicalize(folder)
        #expect(model.shownPlace?.url == expected)
        #expect(model.shownPlace?.root == expected)
        #expect(model.shownPlace?.isWritable == true)
    }

    // MARK: - Drawing, shortcuts, breadcrumbs, sidebar, new-tab place without disk calls

    @Test("Container, shortcuts, breadcrumbs, and new-tab place use ShownPlace without disk")
    func containerShortcutBreadcrumbsAndNewTabPlaceUseShownPlaceWithoutDisk() throws {
        let tempRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        // Non-existent path: any disk resolution would fail or differ, yet canonical strings work.
        let root = URL(fileURLWithPath: "/nonexistent-shown-place/root", isDirectory: false)
        let sub = URL(fileURLWithPath: "/nonexistent-shown-place/root/chapter1", isDirectory: false)
        let model = makeModel(in: tempRoot)
        model.authorizedParentRootURL = root
        model.shownPlace = ShownPlace(url: sub, root: root, isWritable: true)
        model.session = ViewerSession(
            accessMode: .folder(rootURL: sub, bookmarkState: .none),
            entries: [
                ImageEntry(id: "01.png", url: sub.appendingPathComponent("01.png", isDirectory: false), detectedFormat: .png, fileSizeBytes: 100)
            ],
            currentIndex: 0,
            slideshowIntervalSeconds: 3,
            localePreference: .en,
            isSidebarVisible: true
        )

        #expect(model.currentContainer == .folder(sub))
        #expect(!model.shortcutContext.isAtAuthorizedRoot)
        #expect(model.shortcutContext.accessMode == .folder)

        let crumbs = model.breadcrumbSegments
        #expect(crumbs.map(\.name) == ["nonexistent-shown-place", "root", "chapter1"])
        #expect(crumbs.last?.isCurrent == true)
        #expect(crumbs.last?.location == .folder(sub))

        let place = model.place
        #expect(place?.location == .folder(sub))
        #expect(place?.currentItemID == "01.png")

        // At authorized root: shortcutContext reports isAtAuthorizedRoot == true.
        model.shownPlace = ShownPlace(url: root, root: root, isWritable: true)
        model.session = ViewerSession(
            accessMode: .folder(rootURL: root, bookmarkState: .none),
            entries: [],
            currentIndex: nil,
            slideshowIntervalSeconds: 3,
            localePreference: .en,
            isSidebarVisible: true
        )
        #expect(model.shortcutContext.isAtAuthorizedRoot)
    }

    @Test("Folder reached through symlink keeps breadcrumbs")
    func folderReachedThroughSymlinkKeepsBreadcrumbs() async throws {
        let tempRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let realRoot = tempRoot.appendingPathComponent("real-root", isDirectory: true)
        let realSub = realRoot.appendingPathComponent("nested", isDirectory: true)
        let linkRoot = tempRoot.appendingPathComponent("link-root", isDirectory: true)
        try FileManager.default.createDirectory(at: realSub, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkRoot, withDestinationURL: realRoot)

        let linkSub = linkRoot.appendingPathComponent("nested", isDirectory: true)
        let model = makeModel(in: tempRoot)
        let opened = await model.openFolderAndWait(url: linkSub, persistBookmark: false, authorizedParentRoot: linkRoot)
        #expect(opened)

        let canonicalRoot = ContainerLocation.canonicalize(realRoot)
        let canonicalSub = ContainerLocation.canonicalize(realSub)
        #expect(model.shownPlace?.root == canonicalRoot)
        #expect(model.shownPlace?.url == canonicalSub)

        let crumbs = model.breadcrumbSegments
        #expect(!crumbs.isEmpty)
        #expect(crumbs.last?.name == "nested")
        #expect(crumbs.last?.isCurrent == true)
        #expect(crumbs.last?.location == .folder(canonicalSub))
        #expect(crumbs.dropLast().last?.name == "real-root")
        #expect(crumbs.dropLast().last?.location == .folder(canonicalRoot))
    }

    // MARK: - SharedFileChanges, CanonicalPaths, WatchedFiles, LocationChecks.forgetBookmark

    @Test("SharedFileChanges and CanonicalPaths use known canonical folders")
    func sharedFileChangesAndCanonicalPathsUseKnownCanonicalFolders() throws {
        let tempRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let root = URL(fileURLWithPath: "/private/var/test-cache/root", isDirectory: false)
        let fileA = root.appendingPathComponent("a.png", isDirectory: false)
        let fileB = root.appendingPathComponent("b.png", isDirectory: false)

        let known = [root.path: root.path + "/"]
        var canonical = CanonicalPaths(knownFolders: known)
        #expect(canonical.path(of: fileA) == "/private/var/test-cache/root/a.png")
        #expect(canonical.path(of: fileB) == "/private/var/test-cache/root/b.png")

        let watched = WatchedFiles([fileA], knownFolders: known)
        #expect(watched.present == [fileA.path])
        #expect(watched.areAllPresent)

        let change = MacViewerModel.makeChange(
            directories: [root],
            removed: [fileA],
            renamed: [fileB: root.appendingPathComponent("c.png", isDirectory: false)],
            added: [],
            changesContainers: false,
            origin: UUID(),
            undoes: nil,
            knownFolders: known
        )
        #expect(change.directories.contains(root.path))
        #expect(change.removed.contains(fileA.path))
        #expect(change.renamed[fileB.path] == "/private/var/test-cache/root/c.png")

        let model = makeModel(in: tempRoot)
        model.shownPlace = ShownPlace(url: root, root: root, isWritable: true)
        model.authorizedParentRootURL = root
        model.session = ViewerSession(
            accessMode: .folder(rootURL: root, bookmarkState: .none),
            entries: [
                ImageEntry(id: "a.png", url: fileA, detectedFormat: .png, fileSizeBytes: 10),
                ImageEntry(id: "b.png", url: fileB, detectedFormat: .png, fileSizeBytes: 10)
            ],
            currentIndex: 0,
            slideshowIntervalSeconds: 3,
            localePreference: .en,
            isSidebarVisible: true
        )
        model.receive(change)
        #expect(model.session.entries.map(\.id) == ["c.png"])
    }

    @Test("forgetBookmark with no stored bookmarks is a no-op without disk")
    func forgetBookmarkWithNoStoredBookmarksIsNoOpWithoutDisk() {
        let checks = LocationChecks(grants: FolderAccessRegistry())
        let fakeURL = URL(fileURLWithPath: "/nonexistent-volume/folder", isDirectory: false)
        // Must return immediately without touching disk.
        checks.forgetBookmark(of: fakeURL)
        #expect(checks.runningCount == 0)
    }

    // MARK: - SelectionController.groupValidation

    @Test("groupValidation uses ShownPlace.isWritable and MountedVolumes")
    func groupValidationUsesShownPlaceIsWritableAndMountedVolumes() throws {
        let tempRoot = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let volumes = MountedVolumes(provider: {
            [
                MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 10), isLocal: true),
                MountedVolume(mountPath: "/Volumes/External", fsID: VolumeFSID(val0: 2, val1: 20), isLocal: false)
            ]
        })
        let model = makeModel(in: tempRoot, volumes: volumes)
        let folder = URL(fileURLWithPath: "/nonexistent-group/folder", isDirectory: false)
        let itemURL = folder.appendingPathComponent("a.png", isDirectory: false)
        let item = BrowserItem(id: "a.png", kind: .image, name: "a.png", url: itemURL)

        model.authorizedParentRootURL = folder
        model.session = ViewerSession(
            accessMode: .folder(rootURL: folder, bookmarkState: .none),
            entries: [],
            currentIndex: nil,
            slideshowIntervalSeconds: 3,
            localePreference: .en,
            isSidebarVisible: true
        )

        // Read-only ShownPlace disables grouping even when the path does not exist on disk.
        model.shownPlace = ShownPlace(url: folder, root: folder, isWritable: false)
        #expect(model.groupValidation(for: [item]) == .disabled(.readOnlyLocation))

        // Writable ShownPlace on same volume enables grouping.
        model.shownPlace = ShownPlace(url: folder, root: folder, isWritable: true)
        #expect(model.groupValidation(for: [item]) == .ok)

        // Item on a different mounted volume disables grouping.
        let externalItem = BrowserItem(
            id: "ext.png",
            kind: .image,
            name: "ext.png",
            url: URL(fileURLWithPath: "/Volumes/External/ext.png", isDirectory: false)
        )
        #expect(model.groupValidation(for: [externalItem]) == .disabled(.crossVolume))
    }

    // MARK: - Capture-date keys below /private/var and `..` path comparison

    @Test("Capture-date keys keep /private/var and normalize .. without disk")
    func captureDateKeysKeepPrivateVarAndNormalizeDotDotWithoutDisk() {
        let client = IsolatedDecoderClient()
        let coordinator = ContainerScanCoordinator(client: client)

        let privateURL = URL(fileURLWithPath: "/private/var/folders/xx/yy/photo.jpg", isDirectory: false)
        let dotDotURL = URL(fileURLWithPath: "/private/var/folders/xx/zz/../yy/photo.jpg", isDirectory: false)

        let expectedDate = Date(timeIntervalSince1970: 1_700_000_000)
        _ = coordinator.updateCaptureDates(
            removed: [],
            renamed: [:],
            restored: [privateURL.path: .some(expectedDate)]
        )

        #expect(coordinator.hasCaptureDate(for: privateURL))
        #expect(coordinator.captureDate(for: privateURL) == expectedDate)
        #expect(coordinator.captureDate(for: dotDotURL) == expectedDate)

        let renamedPath = "/private/var/folders/xx/yy/renamed.jpg"
        let lost = coordinator.updateCaptureDates(
            removed: [],
            renamed: [privateURL.path: renamedPath],
            restored: [:]
        )
        #expect(lost.isEmpty)
        #expect(coordinator.captureDate(for: privateURL) == nil)
        #expect(coordinator.captureDate(for: URL(fileURLWithPath: renamedPath, isDirectory: false)) == expectedDate)
    }

    @Test("FolderAccessRegistry normalizes .. without disk")
    func folderAccessRegistryNormalizesDotDotWithoutDisk() {
        let registry = FolderAccessRegistry(start: { _ in true }, stop: { _ in })
        let a = URL(fileURLWithPath: "/private/var/test-grant/sub/../album", isDirectory: false)
        let b = URL(fileURLWithPath: "/private/var/test-grant/album", isDirectory: false)

        let g1 = registry.grant(for: a)
        let g2 = registry.grant(for: b)
        #expect(g1 != nil)
        #expect(g1 === g2)
    }
}
