import Foundation
import Testing
import os
@testable import ImageViewerMacApp

/// `019` T007 (R6): access starts once per folder and ends with its last holder.
@Suite("019 FolderAccessGrant (T007)")
@MainActor
struct FolderAccessGrantTests {
    private final class Log: Sendable {
        private let storage = OSAllocatedUnfairLock(initialState: [String]())
        func add(_ text: String) { storage.withLock { $0.append(text) } }
        var events: [String] { storage.withLock { $0 } }
    }

    private func registry(_ log: Log, allows: Bool = true) -> FolderAccessRegistry {
        FolderAccessRegistry(
            start: { log.add("start \($0.lastPathComponent)"); return allows },
            stop: { log.add("stop \($0.lastPathComponent)") }
        )
    }

    @Test("Two holders share one access; it stops exactly once after the last")
    func shared() async {
        let log = Log()
        let access = registry(log)
        let url = URL(fileURLWithPath: "/tmp/one")
        var first = access.grant(for: url)
        var second = access.grant(for: url)
        #expect(first === second)
        #expect(log.events == ["start one"])
        first = nil
        #expect(log.events == ["start one"])
        #expect(second != nil)
        second = nil
        #expect(await waitUntil { log.events == ["start one", "stop one"] })
        _ = access.grant(for: url)
        #expect(await waitUntil { log.events == ["start one", "stop one", "start one", "stop one"] })
    }

    @Test("Different folders are separate, and a folder without scope is never stopped")
    func separate() async {
        let log = Log()
        let access = registry(log)
        let one = access.grant(for: URL(fileURLWithPath: "/tmp/one"))
        do { _ = access.grant(for: URL(fileURLWithPath: "/tmp/two")) }
        #expect(await waitUntil { log.events == ["start one", "start two", "stop two"] })
        withExtendedLifetime(one) {}
        let none = Log()
        #expect(registry(none, allows: false).grant(for: URL(fileURLWithPath: "/tmp/x")) == nil)
        #expect(none.events == ["start x"])
    }

    @Test("Closing one of two sessions keeps the folder accessible to the other")
    func sessions() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let log = Log()
        let context = ViewerAppContext(settingsStore: f.store, access: registry(log), locationAccess: .direct)
        let one = MacViewerModel(context: context)
        let two = MacViewerModel(context: context)
        await one.openFolderAndWait(url: f.a, persistBookmark: false, acquireSecurityScope: true)
        await two.openFolderAndWait(url: f.a, persistBookmark: false, acquireSecurityScope: true)
        one.releaseActiveSecurityScope()
        #expect(log.events == ["start A"])
        two.releaseActiveSecurityScope()
        #expect(await waitUntil { log.events == ["start A", "stop A"] })
    }

    @Test("A stored bookmark leads to its folder, and one of a deleted or trashed folder, or junk, leads nowhere (T114)")
    func storedFolders() throws {
        let root = try GalleryFixtureBuilder.makeTempRoot("iv-019")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = MacBookmarkStore()
        let folder = try GalleryFixtureBuilder.makeFolder("a", in: root)
        let trash = try GalleryFixtureBuilder.makeFolder(".Trash", in: root)
        let bookmark = try store.createBookmark(for: folder)
        #expect(MacBookmarkStore.expectedURL(of: bookmark)?.lastPathComponent == "a")
        for connects in [false, true] {
            guard case .found(let url) = store.folder(of: bookmark, connectsVolume: connects) else { return #expect(Bool(false)) }
            #expect(url.lastPathComponent == "a")
        }
        func isGone(_ data: Data) -> Bool { if case .gone = store.folder(of: data, connectsVolume: false) { true } else { false } }
        let trashed = trash.appendingPathComponent("a")
        try FileManager.default.moveItem(at: folder, to: trashed)
        #expect(isGone(bookmark))
        try FileManager.default.removeItem(at: trashed)
        #expect(isGone(bookmark) && isGone(Data("junk".utf8)))
    }
}
