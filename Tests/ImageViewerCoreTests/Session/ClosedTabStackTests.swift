import Foundation
import Testing
@testable import ImageViewerCore

@Suite("019 Closed tabs (T037, FR-008)")
struct ClosedTabStackTests {
    private final class Grant: Sendable {}

    private func record(_ name: String, grant: Grant? = nil) -> ClosedTabRecord {
        ClosedTabRecord(location: .folder(URL(fileURLWithPath: "/tmp/iv-none/\(name)")), currentItemID: "a.png", viewMode: .browser, grant: grant)
    }

    private func names(_ stack: ClosedTabStack) -> [String] { stack.records.map(\.location.url.lastPathComponent) }

    @Test("The newest tab comes first, and at most ten are kept")
    func newestFirst() throws {
        var stack = ClosedTabStack()
        #expect(stack.isEmpty)
        for index in 1...12 { stack.push(record("\(index)")) }
        #expect(names(stack) == (3...12).reversed().map(String.init))
        let newest = stack.takeNewest()
        let first = try #require(newest)
        #expect(first.location.url.lastPathComponent == "12")
        #expect(first.currentItemID == "a.png" && first.viewMode == .browser)
        #expect(names(stack).first == "11" && stack.records.count == 9)
    }

    @Test("A record that is dropped or taken lets go of its access")
    func releasesAccess() {
        var stack = ClosedTabStack()
        weak var oldest: Grant?
        weak var newest: Grant?
        do {
            let (first, last) = (Grant(), Grant())
            (oldest, newest) = (first, last)
            stack.push(record("first", grant: first))
            for index in 1...8 { stack.push(record("\(index)")) }
            stack.push(record("last", grant: last))
        }
        #expect(oldest != nil && newest != nil)
        stack.push(record("eleventh"))
        #expect(oldest == nil && newest != nil)
        _ = stack.takeNewest()
        _ = stack.takeNewest()
        #expect(newest == nil)
    }

    @Test("A record that is kept becomes the oldest one, and never drops a newer one (T114)")
    func keeping() throws {
        var stack = ClosedTabStack()
        #expect(stack.takeNewest() == nil)
        for name in ["1", "2", "far"] { stack.push(record(name)) }
        let far = stack.takeNewest()
        stack.keepAsOldest(try #require(far))
        #expect(names(stack) == ["2", "1", "far"])
        for index in 3...12 { stack.push(record("\(index)")) }
        let full = names(stack)
        stack.keepAsOldest(record("late"))
        #expect(names(stack) == full && full.count == ClosedTabStack.limit)
    }

    @Test("Folders, archives, and files opened alone are looked up on disk by their own kind, and one that cannot be read is told apart (T114)")
    func states() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("iv-closed-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (zip, image) = (root.appendingPathComponent("book.cbz"), root.appendingPathComponent("a.png"))
        for file in [zip, image] { try Data([1]).write(to: file) }
        func single(_ name: String) -> ClosedTabRecord {
            ClosedTabRecord(location: .folder(root), currentItemID: name, viewMode: .singleImage, openedAsSingleFile: true)
        }
        func plain(_ location: ContainerLocation) -> ClosedTabRecord { ClosedTabRecord(location: location, currentItemID: nil, viewMode: .browser) }
        func state(_ record: ClosedTabRecord) -> LocationState { .of(record.url, isFolder: record.kind == .folder) }
        let tabs = [plain(.folder(folder)), plain(.archive(zip, parentFolder: root)), single("a.png")]
        #expect(tabs.map(state) == [.available, .available, .available] && tabs.map(\.kind) == [.folder, .archive, .file])
        #expect(state(single("b.png")) == .notFound && single("a.png").url.path == image.path)
        // A file that took the name of a folder, and a folder with the name of an archive, are not the tab's location.
        #expect(state(plain(.folder(image))) == .notFound && state(plain(.archive(folder, parentFolder: root))) == .notFound)
        #expect(state(single("folder")) == .notFound)
        #expect(state(plain(.folder(URL(fileURLWithPath: "/Volumes/iv-none-\(UUID().uuidString)/x")))) == .noAnswer)
        for url in [folder, zip, image] { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path) }
        #expect(tabs.map(state) == [.unreadable, .unreadable, .unreadable])
    }

    @Test("A record holds nothing beyond place, item, mode, and access")
    func holdsNoSecret() {
        let labels = Set(Mirror(reflecting: record("a")).children.compactMap(\.label))
        #expect(labels == ["location", "currentItemID", "viewMode", "grant", "openedAsSingleFile"])
    }

    @Test("Peeking the newest record lets that exact record be removed later even after another tab closes (027 T021)")
    func peekAndRemoveByID() throws {
        var stack = ClosedTabStack()
        #expect(stack.newestEntry == nil)
        stack.push(record("first"))
        stack.push(record("second"))

        let peeked = try #require(stack.newestEntry)
        #expect(peeked.record.location.url.lastPathComponent == "second")
        // Peeking does not remove the record.
        #expect(names(stack) == ["second", "first"])

        // Another tab closes while the caller is looking at `second`.
        stack.push(record("third"))
        #expect(names(stack) == ["third", "second", "first"])

        // Removing the peeked ID removes `second`, leaving `third` and `first` untouched.
        let maybeRemoved = stack.remove(id: peeked.id)
        let removed = try #require(maybeRemoved)
        #expect(removed.location.url.lastPathComponent == "second")
        #expect(names(stack) == ["third", "first"])
        let secondRemove = stack.remove(id: peeked.id)
        #expect(secondRemove == nil)

        // Evicting a peeked record by exceeding the limit causes remove(id:) to return nil.
        let third = try #require(stack.newestEntry)
        for index in 1...ClosedTabStack.limit {
            stack.push(record("overflow-\(index)"))
        }
        let afterEvict = stack.remove(id: third.id)
        #expect(afterEvict == nil)
    }
}
