import Foundation
import ImageViewerCore
import XCTest
@testable import ImageViewerMacApp

/// Covers T009 & T010: `ShownPlace` canonical cache eliminates disk queries across drawing,
/// shortcuts, breadcrumbs, sidebar rows, file-change routing, group validation, and string-only
/// canonical path keys.
@MainActor
final class ShownPlaceTests: XCTestCase {
    private var tempRoot: URL!

    override func setUp() async throws {
        try await super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShownPlaceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try await super.tearDown()
    }

    private func makeModel(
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

    func testShownPlaceStoresCanonicalURLRootAndWritability() {
        let rawURL = URL(fileURLWithPath: "/private/var/folders/ab/test/sub/", isDirectory: true)
        let rawRoot = URL(fileURLWithPath: "/private/var/folders/ab/test/", isDirectory: true)
        let place = ShownPlace(url: rawURL, root: rawRoot, isWritable: true)

        XCTAssertEqual(place.url.path, "/private/var/folders/ab/test/sub")
        XCTAssertEqual(place.root.path, "/private/var/folders/ab/test")
        XCTAssertEqual(place.path, "/private/var/folders/ab/test/sub")
        XCTAssertEqual(place.rootPath, "/private/var/folders/ab/test")
        XCTAssertTrue(place.isWritable)
    }

    func testOpenFolderPopulatesShownPlaceWithCanonicalPathsAndWritability() async throws {
        let folder = tempRoot.appendingPathComponent("album", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let model = makeModel()
        let opened = await model.openFolderAndWait(url: folder, persistBookmark: false)
        XCTAssertTrue(opened)

        let expected = ContainerLocation.canonicalize(folder)
        XCTAssertEqual(model.shownPlace?.url, expected)
        XCTAssertEqual(model.shownPlace?.root, expected)
        XCTAssertEqual(model.shownPlace?.isWritable, true)
    }

    // MARK: - Drawing, shortcuts, breadcrumbs, sidebar, new-tab place without disk calls

    func testContainerShortcutBreadcrumbsAndNewTabPlaceUseShownPlaceWithoutDisk() {
        // Non-existent path: any disk resolution would fail or differ, yet canonical strings work.
        let root = URL(fileURLWithPath: "/nonexistent-shown-place/root", isDirectory: false)
        let sub = URL(fileURLWithPath: "/nonexistent-shown-place/root/chapter1", isDirectory: false)
        let model = makeModel()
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

        XCTAssertEqual(model.currentContainer, .folder(sub))
        XCTAssertFalse(model.shortcutContext.isAtAuthorizedRoot)
        XCTAssertEqual(model.shortcutContext.accessMode, .folder)

        let crumbs = model.breadcrumbSegments
        XCTAssertEqual(crumbs.map(\.name), ["nonexistent-shown-place", "root", "chapter1"])
        XCTAssertEqual(crumbs.last?.isCurrent, true)
        XCTAssertEqual(crumbs.last?.location, .folder(sub))

        let place = model.place
        XCTAssertEqual(place?.location, .folder(sub))
        XCTAssertEqual(place?.currentItemID, "01.png")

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
        XCTAssertTrue(model.shortcutContext.isAtAuthorizedRoot)
    }

    func testFolderReachedThroughSymlinkKeepsBreadcrumbs() async throws {
        let realRoot = tempRoot.appendingPathComponent("real-root", isDirectory: true)
        let realSub = realRoot.appendingPathComponent("nested", isDirectory: true)
        let linkRoot = tempRoot.appendingPathComponent("link-root", isDirectory: true)
        try FileManager.default.createDirectory(at: realSub, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkRoot, withDestinationURL: realRoot)

        let linkSub = linkRoot.appendingPathComponent("nested", isDirectory: true)
        let model = makeModel()
        let opened = await model.openFolderAndWait(url: linkSub, persistBookmark: false, authorizedParentRoot: linkRoot)
        XCTAssertTrue(opened)

        let canonicalRoot = ContainerLocation.canonicalize(realRoot)
        let canonicalSub = ContainerLocation.canonicalize(realSub)
        XCTAssertEqual(model.shownPlace?.root, canonicalRoot)
        XCTAssertEqual(model.shownPlace?.url, canonicalSub)

        let crumbs = model.breadcrumbSegments
        XCTAssertFalse(crumbs.isEmpty)
        XCTAssertEqual(crumbs.last?.name, "nested")
        XCTAssertEqual(crumbs.last?.isCurrent, true)
        XCTAssertEqual(crumbs.last?.location, .folder(canonicalSub))
        XCTAssertEqual(crumbs.dropLast().last?.name, "real-root")
        XCTAssertEqual(crumbs.dropLast().last?.location, .folder(canonicalRoot))
    }

    // MARK: - SharedFileChanges, CanonicalPaths, WatchedFiles, LocationChecks.forgetBookmark

    func testSharedFileChangesAndCanonicalPathsUseKnownCanonicalFolders() {
        let root = URL(fileURLWithPath: "/private/var/test-cache/root", isDirectory: false)
        let fileA = root.appendingPathComponent("a.png", isDirectory: false)
        let fileB = root.appendingPathComponent("b.png", isDirectory: false)

        let known = [root.path: root.path + "/"]
        var canonical = CanonicalPaths(knownFolders: known)
        XCTAssertEqual(canonical.path(of: fileA), "/private/var/test-cache/root/a.png")
        XCTAssertEqual(canonical.path(of: fileB), "/private/var/test-cache/root/b.png")

        let watched = WatchedFiles([fileA], knownFolders: known)
        XCTAssertEqual(watched.present, [fileA.path])
        XCTAssertTrue(watched.areAllPresent)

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
        XCTAssertTrue(change.directories.contains(root.path))
        XCTAssertTrue(change.removed.contains(fileA.path))
        XCTAssertEqual(change.renamed[fileB.path], "/private/var/test-cache/root/c.png")

        let model = makeModel()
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
        XCTAssertEqual(model.session.entries.map(\.id), ["c.png"])
    }

    func testForgetBookmarkWithNoStoredBookmarksIsNoOpWithoutDisk() {
        let checks = LocationChecks(grants: FolderAccessRegistry())
        let fakeURL = URL(fileURLWithPath: "/nonexistent-volume/folder", isDirectory: false)
        // Must return immediately without touching disk.
        checks.forgetBookmark(of: fakeURL)
        XCTAssertEqual(checks.runningCount, 0)
    }

    // MARK: - SelectionController.groupValidation

    func testGroupValidationUsesShownPlaceIsWritableAndMountedVolumes() {
        let volumes = MountedVolumes(provider: {
            [
                MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 10), isLocal: true),
                MountedVolume(mountPath: "/Volumes/External", fsID: VolumeFSID(val0: 2, val1: 20), isLocal: false)
            ]
        })
        let model = makeModel(volumes: volumes)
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
        XCTAssertEqual(model.groupValidation(for: [item]), .disabled(.readOnlyLocation))

        // Writable ShownPlace on same volume enables grouping.
        model.shownPlace = ShownPlace(url: folder, root: folder, isWritable: true)
        XCTAssertEqual(model.groupValidation(for: [item]), .ok)

        // Item on a different mounted volume disables grouping.
        let externalItem = BrowserItem(
            id: "ext.png",
            kind: .image,
            name: "ext.png",
            url: URL(fileURLWithPath: "/Volumes/External/ext.png", isDirectory: false)
        )
        XCTAssertEqual(model.groupValidation(for: [externalItem]), .disabled(.crossVolume))
    }

    // MARK: - Capture-date keys below /private/var and `..` path comparison

    func testCaptureDateKeysKeepPrivateVarAndNormalizeDotDotWithoutDisk() {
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

        XCTAssertTrue(coordinator.hasCaptureDate(for: privateURL))
        XCTAssertEqual(coordinator.captureDate(for: privateURL), expectedDate)
        XCTAssertEqual(coordinator.captureDate(for: dotDotURL), expectedDate)

        let renamedPath = "/private/var/folders/xx/yy/renamed.jpg"
        let lost = coordinator.updateCaptureDates(
            removed: [],
            renamed: [privateURL.path: renamedPath],
            restored: [:]
        )
        XCTAssertTrue(lost.isEmpty)
        XCTAssertNil(coordinator.captureDate(for: privateURL))
        XCTAssertEqual(coordinator.captureDate(for: URL(fileURLWithPath: renamedPath, isDirectory: false)), expectedDate)
    }

    func testFolderAccessRegistryNormalizesDotDotWithoutDisk() {
        let registry = FolderAccessRegistry(start: { _ in true }, stop: { _ in })
        let a = URL(fileURLWithPath: "/private/var/test-grant/sub/../album", isDirectory: false)
        let b = URL(fileURLWithPath: "/private/var/test-grant/album", isDirectory: false)

        let g1 = registry.grant(for: a)
        let g2 = registry.grant(for: b)
        XCTAssertNotNil(g1)
        XCTAssertTrue(g1 === g2)
    }
}
