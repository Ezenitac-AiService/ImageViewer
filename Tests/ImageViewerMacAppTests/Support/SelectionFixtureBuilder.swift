import Foundation
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `018` US4 temp-directory fixtures (T003): N images, a nested folder with known byte sizes,
/// a symlinked file, a read-only subfolder, and a `.cbz`. All files live under a fresh temp root.
enum SelectionFixtureBuilder {
    struct Tree {
        let root: URL
        /// The folder the tests open (inside `root`).
        let folder: URL
        let images: [URL]
        let nested: URL
        /// Exact sum of the regular files under `nested`.
        let nestedBytes: Int64
        let symlink: URL
        let readOnly: URL
        let cbz: URL
        /// Fake Trash directory used by `FolderTrashOperator`.
        let trash: URL

        func cleanUp() {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnly.path)
            let lockedFile = readOnly.appendingPathComponent("locked.png")
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: lockedFile.path)
            try? FileManager.default.removeItem(at: root)
        }
    }

    static func build(imageCount: Int = 6) throws -> Tree {
        let root = try GalleryFixtureBuilder.makeTempRoot("iv-018")
        let folder = try GalleryFixtureBuilder.makeFolder("work", in: root)
        var images: [URL] = []
        for i in 1...imageCount {
            images.append(try GalleryFixtureBuilder.writeImage(String(format: "img%03d.png", i), in: folder))
        }
        let nested = try GalleryFixtureBuilder.makeFolder("nested", in: folder)
        let deep = try GalleryFixtureBuilder.makeFolder("deep", in: nested)
        try Data(count: 1_000).write(to: nested.appendingPathComponent("a.bin"))
        try Data(count: 2_500).write(to: deep.appendingPathComponent("b.bin"))
        try Data(count: 4_096).write(to: deep.appendingPathComponent("c.bin"))
        // A symlink inside `nested` that must not be followed or counted.
        try FileManager.default.createSymbolicLink(at: nested.appendingPathComponent("outside"), withDestinationURL: root)
        let nestedBytes: Int64 = 1_000 + 2_500 + 4_096
        let symlink = folder.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: images[0])
        let readOnly = try GalleryFixtureBuilder.makeFolder("readonly", in: folder)
        try GalleryFixtureBuilder.writeImage("locked.png", in: readOnly)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnly.path)
        let cbz = try GalleryFixtureBuilder.writeArchive("book.cbz", in: folder, data: GalleryFixtureBuilder.imageZip())
        let trash = try GalleryFixtureBuilder.makeFolder("FakeTrash", in: root)
        return Tree(root: root, folder: folder, images: images, nested: nested, nestedBytes: nestedBytes,
                    symlink: symlink, readOnly: readOnly, cbz: cbz, trash: trash)
    }
}

/// A Trash operator that moves items into a fake Trash folder (never `removeItem`), with
/// optional failure injection by file name.
final class FolderTrashOperator: TrashFileOperator, @unchecked Sendable {
    let trash: URL
    private let lock = NSLock()
    private var failingNames: Set<String> = []
    private(set) var trashedNames: [String] = []

    init(trash: URL) { self.trash = trash }

    func failOn(_ name: String) {
        lock.lock(); failingNames.insert(name); lock.unlock()
    }

    func moveToTrash(at url: URL) throws -> URL {
        lock.lock(); defer { lock.unlock() }
        if failingNames.contains(url.lastPathComponent) { throw TrashDeletionError.permissionDenied }
        let destination = trash.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
        try FileManager.default.moveItem(at: url, to: destination)
        trashedNames.append(url.lastPathComponent)
        return destination
    }

    func restoreFromTrash(at trashedURL: URL, to originalURL: URL) throws {
        guard !FileManager.default.fileExists(atPath: originalURL.path) else { throw TrashDeletionError.undoCollision }
        guard FileManager.default.fileExists(atPath: trashedURL.path) else { throw TrashDeletionError.undoRequiresFinder }
        try FileManager.default.moveItem(at: trashedURL, to: originalURL)
    }
}

/// File organizer that fails `moveItem` / `copyItem` for chosen names (failure at item k), and
/// optionally fails the second move of a name (the rollback move).
final class FailingFileOrganizer: FileOrganizing, @unchecked Sendable {
    private let base = SystemFileOrganizer()
    private let lock = NSLock()
    let failingNames: Set<String>
    let failRollbackNames: Set<String>
    private var moveCounts: [String: Int] = [:]

    init(failingNames: Set<String> = [], failRollbackNames: Set<String> = []) {
        self.failingNames = failingNames
        self.failRollbackNames = failRollbackNames
    }

    func renameItem(at sourceURL: URL, to destinationURL: URL) throws {
        try base.renameItem(at: sourceURL, to: destinationURL)
    }

    func moveItem(at sourceURL: URL, to destinationURL: URL) throws {
        let name = sourceURL.lastPathComponent
        lock.lock()
        moveCounts[name, default: 0] += 1
        let count = moveCounts[name] ?? 0
        lock.unlock()
        if failingNames.contains(name) { throw FileOrganizationError.permissionDenied }
        if failRollbackNames.contains(name), count >= 2 { throw FileOrganizationError.permissionDenied }
        try base.moveItem(at: sourceURL, to: destinationURL)
    }

    func copyItem(at sourceURL: URL, to destinationURL: URL) throws {
        if failingNames.contains(sourceURL.lastPathComponent) { throw FileOrganizationError.permissionDenied }
        try base.copyItem(at: sourceURL, to: destinationURL)
    }
}

/// A clock advanced by hand.
final class ManualClock: MonotonicClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current = ContinuousClock.now
    /// Added on every `now()` call (simulates elapsed time per item).
    var stepPerRead: Duration = .zero

    func now() -> ContinuousClock.Instant {
        lock.lock(); defer { lock.unlock() }
        current = current.advanced(by: stepPerRead)
        return current
    }
}

enum SelectionTestModel {
    @MainActor
    static func make(tree: SelectionFixtureBuilder.Tree, organizer: FileOrganizing = SystemFileOrganizer(),
                     trash: TrashFileOperator, clipboard: ClipboardAndFinderPresenting? = nil) async -> MacViewerModel {
        let client = IsolatedDecoderClient(transportFactory: { InProcessArchiveTransport() })
        let model = MacViewerModel(
            settingsStore: SettingsStore(fileURL: tree.root.appendingPathComponent("settings.json")),
            isolatedDecoderClient: client,
            trashOperator: trash,
            fileOrganizer: organizer,
            clipboardPresenter: clipboard
        )
        model.openFolder(url: tree.folder, persistBookmark: false, acquireSecurityScope: false)
        await model.scanCoordinator.waitUntilIdle()
        model.viewMode = .browser
        return model
    }
}
