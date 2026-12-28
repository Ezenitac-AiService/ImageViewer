import Foundation
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T002: folders `A` and `B` with equal file names and different pictures, an archive, and
/// several sessions that share one settings file, one file-operation lock, and one access registry.
@MainActor
struct SessionFixture {
    let root: URL
    let a: URL
    let b: URL
    let nested: URL
    let archive: URL
    let trash: FolderTrashOperator
    let store: SettingsStore
    let context: ViewerAppContext

    nonisolated static let names = (1...6).map { String(format: "img%03d.png", $0) }

    static func build(count: Int = 6, access: FolderAccessRegistry? = nil, locations: LocationAccess = .direct) throws -> SessionFixture {
        let root = try GalleryFixtureBuilder.makeTempRoot("iv-019")
        let a = try GalleryFixtureBuilder.makeFolder("A", in: root)
        let b = try GalleryFixtureBuilder.makeFolder("B", in: root)
        for name in names.prefix(count) {
            try GalleryFixtureBuilder.writeImage(name, in: a)
            try GalleryFixtureBuilder.writeImage(name, in: b)
        }
        let nested = try GalleryFixtureBuilder.makeFolder("nested", in: a)
        try GalleryFixtureBuilder.writeImage("inner.png", in: nested)
        let archive = try GalleryFixtureBuilder.writeArchive("book.cbz", in: a, data: GalleryFixtureBuilder.imageZip())
        let trash = FolderTrashOperator(trash: try GalleryFixtureBuilder.makeFolder("FakeTrash", in: root))
        let store = SettingsStore(fileURL: root.appendingPathComponent("settings.json"))
        return SessionFixture(root: root, a: a, b: b, nested: nested, archive: archive, trash: trash, store: store,
                              context: ViewerAppContext(settingsStore: store, access: access ?? FolderAccessRegistry(), locationAccess: locations))
    }

    /// An archive with these files of folder A, made by the system's own tool.
    func zip(_ files: [String], password: String? = nil, named name: String = "made.zip") throws -> URL {
        let archive = b.appendingPathComponent(name)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = a
        process.arguments = ["-q"] + (password.map { ["-P", $0] } ?? []) + [archive.path] + files
        try process.run()
        process.waitUntilExit()
        return archive
    }

    func session(organizer: FileOrganizing = SystemFileOrganizer(), trash custom: TrashFileOperator? = nil) -> MacViewerModel {
        MacViewerModel(
            context: context,
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { InProcessArchiveTransport() }),
            trashOperator: custom ?? trash,
            fileOrganizer: organizer,
            clipboardPresenter: RevealRecorder()
        )
    }

    /// A session showing `folder` in the browser.
    func session(showing folder: URL, organizer: FileOrganizing = SystemFileOrganizer(),
                 trash custom: TrashFileOperator? = nil) async -> MacViewerModel {
        let model = session(organizer: organizer, trash: custom)
        _ = await model.openFolderAndWait(url: folder, persistBookmark: false, acquireSecurityScope: false)
        await model.scanCoordinator.waitUntilIdle()
        await model.decodeTask?.value  // its message can come at any time and would replace the one of a test (`019` T154)
        model.viewMode = .browser
        return model
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }
}

extension MacViewerModel {
    /// Starts `openFolder` and awaits completion of its async `PlaceOpening` (`027` T013).
    /// Returns `true` when the folder is shown, `false` when refused, failed, or cancelled.
    @discardableResult
    func openFolderAndWait(
        url: URL,
        persistBookmark: Bool = true,
        acquireSecurityScope: Bool = false,
        authorizedParentRoot: URL? = nil,
        landing: BoundaryLandingPosition = .first,
        selectedItemID: String? = nil
    ) async -> Bool {
        guard openFolder(
            url: url,
            persistBookmark: persistBookmark,
            acquireSecurityScope: acquireSecurityScope,
            authorizedParentRoot: authorizedParentRoot,
            landing: landing,
            selectedItemID: selectedItemID
        ) else { return false }
        let outcome = await folderOpeningTask?.value
        return outcome == .opened
    }

    var entryNames: [String] { session.entries.map(\.url.lastPathComponent) }
    func items(_ names: String...) -> [BrowserItem] { browserItems.filter { names.contains($0.name) } }

    /// Awaits completion of any in-flight `videoController` check (`027` T026/T027).
    /// Returns `true` when the player is created within `timeout`, `false` otherwise.
    @discardableResult
    func waitForVideoPlayer(timeout: Duration = .seconds(5)) async -> Bool {
        await waitUntil(timeout: timeout) {
            !self.videoController.isChecking && (self.videoController.player != nil || self.videoController.lastError != nil)
        }
        return videoController.player != nil
    }

    /// Awaits completion of an in-flight `videoController` check regardless of whether it succeeds or fails.
    @discardableResult
    func waitForVideoCheck(timeout: Duration = .seconds(5)) async -> Bool {
        await waitUntil(timeout: timeout) { !self.videoController.isChecking }
    }
}
