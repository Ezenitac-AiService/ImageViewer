import Foundation
import ImageViewerCore
import Synchronization
import Testing
@testable import ImageViewerMacApp

@Suite("027 PlaceAccess bookmarks and volume check boundary (T061)")
struct PlaceAccessTests {
    private func makeTempFolder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("iv-place-access-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Both bookmarks are made once on a dedicated thread before the first reader question")
    @MainActor
    func bothBookmarksMadeOnceOffMainThread() async throws {
        let dir = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: dir) }

        let plainCalls = Mutex<Int>(0)
        let savedCalls = Mutex<Int>(0)
        let offMain = Mutex<[Bool]>([])
        let events = Mutex<[String]>([])

        let placeAccess = try await PlaceAccess.make(
            for: dir,
            createPlain: { url in
                plainCalls.withLock { $0 += 1 }
                offMain.withLock { $0.append(!Thread.isMainThread) }
                events.withLock { $0.append("plain") }
                return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            },
            createSaved: { url in
                savedCalls.withLock { $0 += 1 }
                offMain.withLock { $0.append(!Thread.isMainThread) }
                events.withLock { $0.append("saved") }
                return try MacBookmarkStore().createBookmark(for: url)
            }
        )

        #expect(!placeAccess.forReader.isEmpty)
        #expect(placeAccess.saved != nil)
        #expect(plainCalls.withLock { $0 } == 1)
        #expect(savedCalls.withLock { $0 } == 1)
        #expect(offMain.withLock { $0 } == [true, true])

        // Stored on FolderAccessRegistry / FolderAccessGrant and reused without recreating.
        let registry = FolderAccessRegistry(start: { _ in true }, stop: { _ in })
        let firstGrant = registry.grant(for: dir, placeAccess: placeAccess)
        let secondGrant = registry.grant(for: dir)
        #expect(firstGrant === secondGrant)
        #expect(secondGrant?.placeAccess === placeAccess)
        #expect(plainCalls.withLock { $0 } == 1)
        #expect(savedCalls.withLock { $0 } == 1)

        // First reader question sees the already-created plain bookmark.
        events.withLock { $0.append("reader") }
        let order = events.withLock { $0 }
        #expect(order == ["plain", "saved", "reader"])
    }

    @Test("Bookmark creation failure for an outside item holds nothing and surfaces ViewerError.sandboxAccessDenied")
    @MainActor
    func bookmarkCreationFailureHoldsNothing() async throws {
        let dir = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: dir) }

        await #expect(throws: ViewerError.sandboxAccessDenied) {
            _ = try await PlaceAccess.make(
                for: dir,
                createPlain: { _ in throw ViewerError.sandboxAccessDenied },
                createSaved: { url in try MacBookmarkStore().createBookmark(for: url) }
            )
        }

        let registry = FolderAccessRegistry(start: { _ in true }, stop: { _ in })
        let tabAccess = TabAccess(grant: nil, root: dir, placeAccess: nil)
        #expect(tabAccess.placeAccess == nil)
        #expect(registry.grant(for: dir)?.placeAccess == nil)
    }

    @Test("Saved bookmark creation failure also fails and holds nothing")
    func savedBookmarkCreationFailureHoldsNothing() async throws {
        let dir = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: dir) }

        await #expect(throws: ViewerError.sandboxAccessDenied) {
            _ = try await PlaceAccess.make(
                for: dir,
                createPlain: { url in try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) },
                createSaved: { _ in throw CocoaError(.fileReadNoPermission) }
            )
        }
    }

    @Test("A restored tab keeps the saved bookmark from the last run without recreating it")
    func restoredTabKeepsLastRunSavedBookmark() async throws {
        let dir = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: dir) }

        let previousSaved = Data("last-run-security-scoped".utf8)
        let createSavedCalled = Mutex<Bool>(false)

        let placeAccess = try await PlaceAccess.make(
            for: dir,
            savedBookmark: previousSaved,
            createPlain: { url in try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) },
            createSaved: { _ in
                createSavedCalled.withLock { $0 = true }
                return Data("unexpected-new".utf8)
            }
        )

        #expect(createSavedCalled.withLock { $0 } == false)
        #expect(placeAccess.saved == previousSaved)
        #expect(!placeAccess.forReader.isEmpty)

        let tabAccess = TabAccess(grant: nil, root: dir, placeAccess: placeAccess)
        #expect(tabAccess.placeAccess?.saved == previousSaved)
    }

    @Test("Ending access releases the bookmarks")
    @MainActor
    func endingAccessReleasesBookmarks() async throws {
        let dir = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: dir) }

        let ended = Mutex<Int>(0)
        let stopped = Mutex<Int>(0)
        weak var weakPlaceAccess: PlaceAccess?
        let registry = FolderAccessRegistry(
            start: { _ in true },
            stop: { _ in stopped.withLock { $0 += 1 } }
        )

        do {
            let placeAccess = try await PlaceAccess.make(for: dir)
            weakPlaceAccess = placeAccess
            let grant = registry.grant(for: dir, placeAccess: placeAccess) {
                ended.withLock { $0 += 1 }
            }
            let tabAccess = TabAccess(grant: grant, root: dir)
            #expect(tabAccess.placeAccess === placeAccess)
            withExtendedLifetime(tabAccess) {}
        }

        #expect(weakPlaceAccess == nil)
        #expect(await waitUntil { ended.withLock { $0 } == 1 && stopped.withLock { $0 } == 1 })
        #expect(ended.withLock { $0 } == 1)
        #expect(stopped.withLock { $0 } == 1)
    }

    @Test("MacBookmarkStore.isVolumeConnected routes through an injectable volume check boundary")
    func isVolumeConnectedUsesInjectableBoundary() throws {
        let dir = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: dir) }

        let bookmark = try MacBookmarkStore().createBookmark(for: dir)
        let seenVolumes = Mutex<[URL]>([])

        let disconnected = MacBookmarkStore.isVolumeConnected(of: bookmark) { volumeURL, _ in
            seenVolumes.withLock { $0.append(volumeURL) }
            return false
        }
        #expect(disconnected == false)
        #expect(seenVolumes.withLock { $0.count } == 1)

        let connected = MacBookmarkStore.isVolumeConnected(of: bookmark) { _, _ in
            true
        }
        #expect(connected == true)

        // When resolving fails on a deleted folder, folder(of:connectsVolume:volumeCheck:) uses the boundary.
        try FileManager.default.removeItem(at: dir)
        let store = MacBookmarkStore()
        if case .notConnected = store.folder(of: bookmark, connectsVolume: false, volumeCheck: { _, _ in false }) {
            // Expected.
        } else {
            #expect(Bool(false), "Expected .notConnected when volume check returns false")
        }
        if case .gone = store.folder(of: bookmark, connectsVolume: false, volumeCheck: { _, _ in true }) {
            // Expected.
        } else {
            #expect(Bool(false), "Expected .gone when volume check returns true")
        }
    }
}
