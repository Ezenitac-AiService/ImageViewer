import Foundation
import Testing
@testable import ImageViewerCore

@Suite("019 Saved windows and tabs (T038, C6)")
struct SavedWindowListTests {
    private typealias Tab = SavedWindowList.Tab
    private typealias Window = SavedWindowList.Window

    private func tab(_ path: String, grant: Int = 0, kind: Tab.Kind = .folder, item: String? = nil) -> Tab {
        Tab(grantIndex: grant, relativePath: path, kind: kind, currentItemID: item, viewMode: .browser)
    }

    private func withStore(_ body: (SavedWindowListStore, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("iv-saved-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(SavedWindowListStore(fileURL: root.appendingPathComponent("windows.json")), root)
    }

    private func paths(_ list: SavedWindowList) -> [[String]] { list.windows.map { $0.tabs.map(\.relativePath) } }

    @Test("Windows, order, front tabs, items, and modes return; erasing leaves an empty list")
    func roundTrip() throws {
        try withStore { store, _ in
            #expect(store.load() == .empty)
            let list = SavedWindowList.fitting(windows: [
                Window(frontTab: 1, tabs: [tab("a", item: "1.png"), tab("b", grant: 1, kind: .archive), tab("c.png", kind: .file, item: "c.png")]),
                Window(frontTab: 0, tabs: [tab("")]),
            ], grants: [Data([1]), Data([2])])
            #expect(list.omittedCount == 0 && list.tabCount == 4)
            try store.save(list)
            #expect(store.load() == list)
            try store.erase()
            #expect(store.load() == .empty)
            #expect(try !String(decoding: Data(contentsOf: store.fileURL), as: UTF8.self).contains("relativePath"))
        }
    }

    @Test("Tabs of one folder share its grant, and unused or oversized grants are not saved")
    func sharedGrants() throws {
        let big = Data(count: SavedWindowList.maxGrantBytes + 1)
        let list = SavedWindowList.fitting(windows: [
            Window(frontTab: 2, tabs: [tab("a", grant: 3), tab("big", grant: 1), tab("b", grant: 3), tab("bad", grant: 9)]),
        ], grants: [Data([0]), big, Data([2]), Data([3])])
        #expect(list.grants == [Data([3])])
        #expect(paths(list) == [["a", "b"]])
        let window = try #require(list.windows.first)
        #expect(window.tabs.allSatisfy { $0.grantIndex == 0 })
        #expect(window.frontTab == 1 && list.omittedCount == 2)
    }

    @Test("Of 41 tabs 40 are saved, every front tab among them")
    func limit() throws {
        let first = Window(frontTab: 39, tabs: (0..<40).map { tab("a\($0)") })
        let list = SavedWindowList.fitting(windows: [first, Window(frontTab: 0, tabs: [tab("z")])], grants: [Data([1])])
        #expect(list.tabCount == 40 && list.omittedCount == 1)
        #expect(paths(list) == [(0..<38).map { "a\($0)" } + ["a39"], ["z"]])
        let window = try #require(list.windows.first)
        #expect(window.tabs[window.frontTab].relativePath == "a39")

        let many = (0..<45).map { Window(frontTab: 1, tabs: [tab("w\($0)a"), tab("w\($0)b")]) }
        let fronts = SavedWindowList.fitting(windows: many, grants: [Data([1])])
        #expect(paths(fronts) == (0..<40).map { ["w\($0)b"] })
        #expect(fronts.omittedCount == 50)
    }

    @Test("Tabs that make the file too large are left out from the end and counted")
    func tooLarge() throws {
        try withStore { store, _ in
            let long = String(repeating: "x", count: 900)
            let windows = [Window(frontTab: 0, tabs: (0..<30).map { tab("\($0)" + long) })]
            let list = SavedWindowList.fitting(windows: windows, grants: [Data([1])], maxBytes: 10_000)
            #expect((1..<30).contains(list.tabCount) && list.omittedCount == 30 - list.tabCount)
            #expect(paths(list).first == (0..<list.tabCount).map { "\($0)" + long })
            #expect(try JSONEncoder().encode(list).count <= 10_000)
            try store.save(list)
            #expect(store.load() == list)
        }
    }

    @Test("A hostile file is ignored as a whole", arguments: [
        #"{"version":2,"omittedCount":0,"grants":[],"windows":[]}"#, "", "{", "[]", #"{"version":1}"#,
        #"{"version":1,"omittedCount":3,"grants":["AQ=="],"windows":[{"frontTab":0,"tabs":[{"grantIndex":"0"}]}]}"#,
    ])
    func hostileText(text: String) throws {
        try withStore { store, _ in
            try Data(text.utf8).write(to: store.fileURL)
            #expect(store.load() == .empty)
        }
    }

    @Test("An oversized file, a symlink, too many tabs, and too large a grant are ignored; a link is never written through")
    func hostileFiles() throws {
        try withStore { store, root in
            try Data(repeating: 0x20, count: SavedWindowList.maxBytes + 1).write(to: store.fileURL)
            #expect(store.load() == .empty)
            let tabs = (0..<10_000).map { _ in tab("a") }
            let encoded = try JSONEncoder().encode(SavedWindowList(omittedCount: 0, grants: [Data([1])], windows: [Window(frontTab: 0, tabs: Array(tabs.prefix(41)))]))
            try encoded.write(to: store.fileURL)
            #expect(store.load() == .empty)
            #expect(throws: (any Error).self) {
                try store.save(SavedWindowList(omittedCount: 0, grants: [Data([1])], windows: [Window(frontTab: 0, tabs: tabs)]))
            }
            let large = SavedWindowList(omittedCount: 0, grants: [Data(count: SavedWindowList.maxGrantBytes + 1)], windows: [Window(frontTab: 0, tabs: [tab("a")])])
            try JSONEncoder().encode(large).write(to: store.fileURL)
            #expect(store.load() == .empty)

            let target = root.appendingPathComponent("target.json")
            try Data("keep".utf8).write(to: target)
            let link = SavedWindowListStore(fileURL: root.appendingPathComponent("link.json"))
            try FileManager.default.createSymbolicLink(at: link.fileURL, withDestinationURL: target)
            #expect(link.load() == .empty)
            #expect(throws: (any Error).self) { try link.save(.empty) }
            #expect(try String(contentsOf: target, encoding: .utf8) == "keep")
        }
    }

    @Test("Numbers out of range are repaired, and a tab with a bad grant is left out and counted")
    func repairs() throws {
        try withStore { store, _ in
            let list = SavedWindowList(omittedCount: -4, grants: [Data([1])], windows: [
                Window(frontTab: 99, tabs: [tab("a"), tab("bad", grant: 7), tab("b")]),
                Window(frontTab: 0, tabs: [tab("bad", grant: -1)]),
            ])
            try JSONEncoder().encode(list).write(to: store.fileURL)
            let loaded = store.load()
            #expect(paths(loaded) == [["a", "b"]])
            #expect(loaded.windows.first?.frontTab == 1)
            #expect(loaded.omittedCount == 2)
        }
    }

    @Test("A count out of range counts as 0, keeps the tabs, and no sum passes the end of the range (T171)", arguments: [
        (Int.max, 1), (.min, 1), (-1, 1), (0, 1), (1_000_000, 1_000_000), (999_999, 1_000_000), (1_000_001, 1),
    ])
    func omittedCount(stored: Int, loaded: Int) throws {
        try withStore { store, _ in
            var list = SavedWindowList(omittedCount: 0, grants: [Data([1])], windows: [Window(frontTab: 0, tabs: [tab("a"), tab("bad", grant: 7)])])
            list.omittedCount = stored
            try JSONEncoder().encode(list).write(to: store.fileURL)
            #expect(store.load().omittedCount == loaded && paths(store.load()) == [["a"]])
        }
        #expect(SavedWindowList(omittedCount: stored, grants: [], windows: []).omittedCount == (0...1_000_000 ~= stored ? stored : 0))
    }

    @Test("A path longer than the system allows is not joined, and such a tab is not saved (T171)")
    func longPath() throws {
        let root = URL(fileURLWithPath: "/root")
        let limit = String(repeating: "가", count: 341) + "a"  // 1,024 bytes
        #expect(SavedWindowList.expectedURL(tab(limit), root: root) != nil && SavedWindowList.expectedURL(tab(limit + "a"), root: root) == nil)
        let hostile = tab(Array(repeating: "a", count: 40_000).joined(separator: "/"))
        let start = ContinuousClock.now
        #expect(SavedWindowList.expectedURL(hostile, root: root) == nil && SavedWindowList.resolve(hostile, root: root).state == .notFound)
        #expect(start.duration(to: .now) < .seconds(1))
        let list = SavedWindowList.fitting(windows: [Window(frontTab: 0, tabs: [tab("a"), tab(limit + "a")])], grants: [Data([1])])
        #expect(paths(list) == [["a"]] && list.omittedCount == 1)
    }

    @Test("A pipe at the place of the list does not hold the start (T171)", .timeLimit(.minutes(1)))
    func pipe() throws {
        try withStore { store, _ in
            try #require(mkfifo(store.fileURL.path, 0o600) == 0)
            #expect(store.load() == .empty)
        }
    }

    @Test("A tab never leads outside the folder of its grant")
    func resolving() throws {
        try withStore { _, root in
            let allowed = root.appendingPathComponent("allowed")
            let outside = root.appendingPathComponent("allowed-evil")
            for folder in [allowed.appendingPathComponent("sub"), outside] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            for file in [allowed.appendingPathComponent("a.png"), allowed.appendingPathComponent("b.cbz"), outside.appendingPathComponent("x.png")] { try Data([1]).write(to: file) }
            try FileManager.default.createSymbolicLink(at: allowed.appendingPathComponent("link"), withDestinationURL: outside)
            func path(_ relative: String, _ kind: Tab.Kind) -> String? { SavedWindowList.resolve(tab(relative, kind: kind), root: allowed).url?.path }
            #expect(path("", .folder) == allowed.path && path("sub", .folder) == allowed.appendingPathComponent("sub").path)
            #expect(path("a.png", .file) == allowed.appendingPathComponent("a.png").path && path("b.cbz", .archive) != nil)
            for bad in ["..", "../allowed-evil", "sub/../../allowed-evil", "/etc", outside.path, "link", "link/x.png", "./sub", "sub//", "a\0.png", "missing"] {
                #expect(path(bad, .folder) == nil && path(bad, .file) == nil, "\(bad)")
            }
            // The kind has to be right as well.
            #expect(path("a.png", .folder) == nil && path("sub", .file) == nil && path("a.png", .archive) == nil && path("", .file) == nil)
        }
    }

    @Test("A tab with an oversized or traversal path is dropped at load time and counted (T151 F19)")
    func validatedDropsInvalidPaths() throws {
        try withStore { store, _ in
            let oversized = String(repeating: "a", count: SavedWindowList.maxPathBytes + 1)
            let list = SavedWindowList(omittedCount: 0, grants: [Data([1])], windows: [
                Window(frontTab: 2, tabs: [tab("../escape"), tab("ok"), tab(oversized), tab("a\0b")]),
            ])
            try JSONEncoder().encode(list).write(to: store.fileURL)
            let loaded = store.load()
            #expect(paths(loaded) == [["ok"]])
            #expect(loaded.omittedCount == 3)
        }
    }

    @Test("A symlink root itself is rejected when relativePath is empty (T151 F19)")
    func resolveRejectsSymlinkRoot() throws {
        try withStore { _, root in
            let real = root.appendingPathComponent("real")
            try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
            let link = root.appendingPathComponent("linkRoot")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
            #expect(SavedWindowList.resolve(tab("", kind: .folder), root: real).state == .available)
            #expect(SavedWindowList.resolve(tab("", kind: .folder), root: link).url == nil)
            #expect(SavedWindowList.resolve(tab("", kind: .folder), root: link).state == .notFound)
        }
    }

    @Test("A folder, an archive, and a file that cannot be read are told apart from missing ones (T114)")
    func unreadable() throws {
        try withStore { _, root in
            let folder = root.appendingPathComponent("sub")
            let closed = root.appendingPathComponent("closed")
            for url in [folder, closed] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
            let files = ["b.cbz", "a.png", "closed/inner.png"].map { root.appendingPathComponent($0) }
            for file in files { try Data([1]).write(to: file) }
            let locked = [folder, files[0], files[1], closed]
            for url in locked { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path) }
            defer { for url in locked { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path) } }
            func state(_ relative: String, _ kind: Tab.Kind) -> LocationState { SavedWindowList.resolve(tab(relative, kind: kind), root: root).state }
            #expect(state("sub", .folder) == .unreadable && state("b.cbz", .archive) == .unreadable && state("a.png", .file) == .unreadable)
            #expect(state("closed/inner.png", .file) == .unreadable)  // the folder above it is locked
            #expect(state("none", .folder) == .notFound && state("../x", .folder) == .notFound && state("", .folder) == .available)
            #expect(SavedWindowList.expectedURL(tab("sub/x", kind: .folder), root: root)?.path == root.path + "/sub/x")
            #expect(SavedWindowList.expectedURL(tab("../x", kind: .folder), root: root) == nil)
        }
    }
}
