import AppKit
import Foundation
import ImageViewerCore
import Synchronization
import Testing
@testable import ImageViewerMacApp

/// `027` T018 / T016 search bullets:
/// - Back, Forward, and folder jump run as `PlaceOpening` with `kind: .search`
/// - Waiting text after `1 s`, Cancel, `30 s` timeout starting at key press
/// - Hint-only lookup shows no waiting text
/// - File command ends active search
/// - Unreadable list/folder gives `error.placeUnread` and never "No more images"
/// - Unreadable archive is skipped, not cached, and found once readable; damaged archive is cached
/// - `XPCArchiveQualifier` and `ContainerScanCoordinator.fillArchive` use `archiveErrorMessageKey(for:)`
@Suite("027 Search PlaceOpening & Archive Cards (T018, T016)", .serialized)
@MainActor
struct PlaceSearchOpeningTests {
    private final class VirtualClock: @unchecked Sendable {
        private struct Waiter {
            let deadline: Duration
            let continuation: CheckedContinuation<Void, any Error>
        }
        private let lock = NSLock()
        private var elapsed: Duration = .zero
        private var origin = ContinuousClock.now
        private var waiters: [Waiter] = []

        var clock: PlaceOpeningClock {
            PlaceOpeningClock(
                now: { [self] in
                    lock.lock()
                    defer { lock.unlock() }
                    return origin.advanced(by: elapsed)
                },
                sleep: { [self] duration in
                    if duration <= .zero { return }
                    try await withCheckedThrowingContinuation { continuation in
                        lock.lock()
                        let deadline = elapsed + duration
                        if deadline <= elapsed {
                            lock.unlock()
                            continuation.resume()
                            return
                        }
                        waiters.append(Waiter(deadline: deadline, continuation: continuation))
                        lock.unlock()
                    }
                }
            )
        }

        func advance(by duration: Duration) async {
            let ready: [CheckedContinuation<Void, any Error>] = lock.withLock {
                elapsed += duration
                var fire: [CheckedContinuation<Void, any Error>] = []
                waiters.removeAll { waiter in
                    if waiter.deadline <= elapsed {
                        fire.append(waiter.continuation)
                        return true
                    }
                    return false
                }
                return fire
            }
            for cont in ready { cont.resume() }
            for _ in 0..<8 { await Task.yield() }
        }

        func waitForWaiters(_ count: Int) async -> Bool {
            await waitUntil { [self] in
                lock.withLock { waiters.count >= count }
            }
        }
    }

    private final class ErrorArchiveTransport: DecoderXPCTransport, @unchecked Sendable {
        let error: ViewerError
        init(error: ViewerError) { self.error = error }

        func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
            throw error
        }
        func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            throw error
        }
        func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            throw error
        }
        func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
            throw error
        }
        func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            throw error
        }
        func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
            throw error
        }
        func invalidate() async {}
    }

    private func withVirtualClock(_ body: (VirtualClock) async throws -> Void) async rethrows {
        let vc = VirtualClock()
        let previous = MacViewerModel.openingNoticeClock
        MacViewerModel.openingNoticeClock = vc.clock
        defer { MacViewerModel.openingNoticeClock = previous }
        try await body(vc)
    }

    private func makeModel(
        settingsDir: URL,
        locations: LocationAccess = .direct,
        qualifier: ArchiveQualifying? = nil,
        client: IsolatedDecoderClient? = nil
    ) -> MacViewerModel {
        let store = SettingsStore(fileURL: settingsDir.appendingPathComponent("settings.json"))
        let context = ViewerAppContext(settingsStore: store, locationAccess: locations)
        let decoder = client ?? RecognitionFlowTransport.Desk().client()
        return MacViewerModel(
            context: context,
            isolatedDecoderClient: decoder,
            trashOperator: SystemTrashFileOperator(),
            clipboardPresenter: RevealRecorder(),
            archiveQualifier: qualifier ?? XPCArchiveQualifier(client: decoder)
        )
    }

    // MARK: - XPCArchiveQualifier & ContainerScanCoordinator.fillArchive

    @Test("XPCArchiveQualifier uses archiveErrorMessageKey so read errors are transientFailure and corrupt content is corrupt")
    func xpcArchiveQualifierClassification() async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let archiveURL = try GalleryFixtureBuilder.writeArchive("sample.zip", in: root, data: GalleryFixtureBuilder.imageZip())

        for transient in [ViewerError.fileReadFailed, .sandboxAccessDenied, .helperTimedOut, .helperCrashed] {
            let client = IsolatedDecoderClient { ErrorArchiveTransport(error: transient) }
            let qualifier = XPCArchiveQualifier(client: client)
            let verdict = await qualifier.qualify(archiveURL: archiveURL)
            #expect(verdict == .transientFailure, "Expected .transientFailure for \(transient)")
        }

        for corrupt in [ViewerError.decodeFailed, .unsupportedFormat, .symlinkRejected] {
            let client = IsolatedDecoderClient { ErrorArchiveTransport(error: corrupt) }
            let qualifier = XPCArchiveQualifier(client: client)
            let verdict = await qualifier.qualify(archiveURL: archiveURL)
            #expect(verdict == .corrupt, "Expected .corrupt for \(corrupt)")
        }
    }

    @Test("ContainerScanCoordinator.fillArchive marks unreadable archive as transientFailure, not corrupt")
    func fillArchiveUnreadableIsNotCorrupt() async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try GalleryFixtureBuilder.writeArchive("unreadable.zip", in: root, data: GalleryFixtureBuilder.imageZip())

        let client = IsolatedDecoderClient { ErrorArchiveTransport(error: .fileReadFailed) }
        let model = makeModel(settingsDir: root, client: client)
        _ = await model.openFolderAndWait(url: root, persistBookmark: false)
        await model.scanCoordinator.waitUntilIdle()

        #expect(model.scanCoordinator.archiveStates["unreadable.zip"] == .transientFailure)
        #expect(model.scanCoordinator.archiveStates["unreadable.zip"] != .corrupt)
    }

    // MARK: - Search PlaceOpening: Waiting text, Cancel, 30 s timeout

    @Test("Folder jump starts PlaceOpening(kind: .search), shows notice after 1 s, and Cancel ends it")
    func folderJumpNoticeAndCancel() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let silent = SilentVolume()
        let model = makeModel(settingsDir: tree.root, locations: silent.access)

        #expect(await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, authorizedParentRoot: tree.parent))
        let startFolder = model.currentContainer

        try await withVirtualClock { vc in
            silent.silence([tree.parent.lastPathComponent])
            let task = Task { @MainActor in
                await model.jumpContainer(.next)
            }
            #expect(await vc.waitForWaiters(2))
            #expect(model.archiveOpening?.kind == .search)
            #expect(model.archiveOpeningNotice == nil)

            await vc.advance(by: .seconds(1))
            let notice = try #require(model.archiveOpeningNotice)
            #expect(!notice.isEmpty)

            model.cancelArchiveOpening()
            silent.answer()
            await task.value

            #expect(model.archiveOpening == nil)
            #expect(model.currentContainer == startFolder)
        }
    }

    @Test("Folder jump times out after 30 s with missing.noAnswer")
    func folderJumpTimeout() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let silent = SilentVolume()
        let model = makeModel(settingsDir: tree.root, locations: silent.access)

        #expect(await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, authorizedParentRoot: tree.parent))

        try await withVirtualClock { vc in
            silent.silence([tree.parent.lastPathComponent])
            let task = Task { @MainActor in
                await model.jumpContainer(.next)
            }
            #expect(await vc.waitForWaiters(2))
            #expect(model.archiveOpening?.kind == .search)

            await vc.advance(by: .seconds(30))
            silent.answer()
            await task.value

            #expect(model.archiveOpening == nil)
            #expect(model.diagnostic == .key("missing.noAnswer", name: tree.folderA.lastPathComponent))
        }
    }

    @Test("Back and Forward start PlaceOpening(kind: .search), show notice after 1 s, and time out after 30 s")
    func historySearchNoticeAndTimeout() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let silent = SilentVolume()
        let model = makeModel(settingsDir: tree.root, locations: silent.access)

        #expect(await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, authorizedParentRoot: tree.parent))
        let locA = try #require(model.currentContainer)
        await model.openContainer(try #require(ContainerLocation.folder(tree.folderF, authorizedRoot: tree.parent)), origin: .user)
        let locF = try #require(model.currentContainer)
        model.gallery.history = NavigationHistory()
        model.gallery.history.push(HistoryEntry(location: locA))
        model.gallery.history.push(HistoryEntry(location: locF))

        try await withVirtualClock { vc in
            silent.silence([tree.folderA.lastPathComponent])
            let task = Task { @MainActor in
                await model.navigateBack()
            }
            #expect(await vc.waitForWaiters(2))
            #expect(model.archiveOpening?.kind == .search)

            await vc.advance(by: .seconds(1))
            let notice = try #require(model.archiveOpeningNotice)
            #expect(notice.contains(tree.folderA.lastPathComponent))

            await vc.advance(by: .seconds(29))
            silent.answer()
            await task.value

            #expect(model.archiveOpening == nil)
            #expect(model.currentContainer == locF)
            #expect(model.diagnostic == .key("missing.noAnswer", name: tree.folderA.lastPathComponent))
        }
    }

    @Test("Hint-only lookup at the last picture shows no waiting text")
    func hintOnlyLookupShowsNoWaitingText() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let silent = SilentVolume()
        let model = makeModel(settingsDir: tree.root, locations: silent.access)

        #expect(await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, authorizedParentRoot: tree.parent))
        model.updateGallerySettings { $0.containerBoundaryBehavior = .confirmThenAdvance }
        model.selectEntry(at: model.session.entries.count - 1)

        try await withVirtualClock { vc in
            silent.silence([tree.parent.lastPathComponent])
            let task = Task { @MainActor in
                await model.navigateItem(.next)
            }
            // Wait briefly for the lookup to start.
            #expect(await waitUntil { model.gallery.isLooking })
            #expect(model.archiveOpening == nil)
            #expect(model.archiveOpeningNotice == nil)

            await vc.advance(by: .seconds(2))
            #expect(model.archiveOpening == nil)
            #expect(model.archiveOpeningNotice == nil)

            silent.answer()
            await task.value
        }
    }

    @Test("File command (giveUpLooks) ends active search")
    func fileCommandEndsSearch() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let silent = SilentVolume()
        let model = makeModel(settingsDir: tree.root, locations: silent.access)

        #expect(await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, authorizedParentRoot: tree.parent))
        let startFolder = model.currentContainer

        try await withVirtualClock { vc in
            silent.silence([tree.parent.lastPathComponent])
            let task = Task { @MainActor in
                await model.jumpContainer(.next)
            }
            #expect(await vc.waitForWaiters(2))
            #expect(model.archiveOpening?.kind == .search)

            model.gallery.giveUpLooks()
            silent.answer()
            await task.value

            #expect(model.archiveOpening == nil)
            #expect(model.currentContainer == startFolder)
        }
    }

    @Test("Unreadable list during folder jump posts error.placeUnread and never No more images")
    func unreadableListGivesPlaceUnread() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }

        let parentPath = ContainerLocation.normalizeCanonicalPath(tree.parent.path)
        var locations = LocationAccess.direct
        let baseList = locations.listFolder
        locations.listFolder = { bookmark, path, recursive, sortMode, completion in
            if ContainerLocation.normalizeCanonicalPath(path) == parentPath {
                completion(.failure(.readFailed))
                return
            }
            baseList(bookmark, path, recursive, sortMode, completion)
        }

        let model = makeModel(settingsDir: tree.root, locations: locations)
        #expect(await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, authorizedParentRoot: tree.parent))

        await model.jumpContainer(.next)
        #expect(model.diagnostic == .key("error.placeUnread", name: tree.parent.lastPathComponent))
        #expect(model.gallery.notice?.kind != .noMoreItems)
    }
}
