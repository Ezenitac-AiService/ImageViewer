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
    func newestFirst() {
        var stack = ClosedTabStack()
        #expect(stack.isEmpty)
        for index in 1...12 { stack.push(record("\(index)")) }
        #expect(names(stack) == (3...12).reversed().map(String.init))
        guard case .available(let first)? = stack.popFirstAvailable(isAvailable: { _ in true }) else { return #expect(Bool(false)) }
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
        _ = stack.popFirstAvailable { _ in true }
        _ = stack.popFirstAvailable { _ in true }
        #expect(newest == nil)
    }

    @Test("Locations that are gone are reported one by one, never skipped silently")
    func unavailable() {
        var stack = ClosedTabStack()
        for name in ["there", "gone 1", "gone 2"] { stack.push(record(name)) }
        var reported: [String] = []
        for _ in 0..<2 {
            guard case .unavailable(let gone)? = stack.popFirstAvailable(isAvailable: { $0.location.url.lastPathComponent == "there" }) else {
                return #expect(Bool(false))
            }
            reported.append(gone.location.url.lastPathComponent)
        }
        #expect(reported == ["gone 2", "gone 1"])
        guard case .available(let left)? = stack.popFirstAvailable(isAvailable: { _ in true }) else { return #expect(Bool(false)) }
        #expect(left.location.url.lastPathComponent == "there")
        #expect(stack.isEmpty && stack.popFirstAvailable(isAvailable: { _ in true }) == nil)
    }

    @Test("Folders, archives, and files opened alone are looked up on disk by their own kind")
    func existence() throws {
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
        #expect(ClosedTabStack.exists(plain(.folder(folder))) && ClosedTabStack.exists(plain(.archive(zip, parentFolder: root))))
        #expect(ClosedTabStack.exists(single("a.png")) && !ClosedTabStack.exists(single("b.png")))
        #expect(single("a.png").url.path == image.path)
        // A file that took the name of a folder, and a folder with the name of an archive, are not the tab's location.
        #expect(!ClosedTabStack.exists(plain(.folder(image))) && !ClosedTabStack.exists(plain(.archive(folder, parentFolder: root))))
        #expect(!ClosedTabStack.exists(single("folder")))
    }

    @Test("A record holds nothing beyond place, item, mode, and access")
    func holdsNoSecret() {
        let labels = Set(Mirror(reflecting: record("a")).children.compactMap(\.label))
        #expect(labels == ["location", "currentItemID", "viewMode", "grant", "openedAsSingleFile"])
    }
}
