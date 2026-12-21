import Foundation
import Testing
@testable import ImageViewerCore

@Suite("013 Browser Models, Masonry, Sibling Folder Nav & Recursive Enum Tests")
struct BrowserAndFolderNavTests {
    @Test("MasonryColumnDistributor balances columns and clamps column counts")
    func masonryDistribution() {
        #expect(MasonryColumnDistributor.columnCount(forWidth: 1280) == 7)
        #expect(MasonryColumnDistributor.columnCount(forWidth: 640) == 3)
        #expect(MasonryColumnDistributor.columnCount(forWidth: 120) == 1)

        let entries = (1...4).map {
            ImageEntry(id: "\($0).jpg", url: URL(fileURLWithPath: "/tmp/\($0).jpg"), detectedFormat: nil, fileSizeBytes: 1)
        }
        let cols = MasonryColumnDistributor.distribute(
            entries: entries,
            aspectRatios: ["1.jpg": 0.5, "2.jpg": 2.0, "3.jpg": 1.0, "4.jpg": 1.0],
            columnCount: 2,
            columnWidth: 180
        )
        #expect(cols.count == 2)
        #expect(cols.flatMap { $0 }.count == 4)
        // Tall 1.jpg goes into col 0; wide 2.jpg goes into col 1; next items pack into shorter col 1.
        #expect(cols[0].map(\.id).contains("1.jpg"))
        #expect(cols[1].map(\.id).contains("2.jpg"))
    }

    @Test("Recursive DirectoryEnumerator sorts relative paths naturally and skips symlinks (P2)")
    func recursiveEnumerationSkipsSymlinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("rec-enum-\(UUID().uuidString)")
        let vol1 = root.appendingPathComponent("1권")
        let volExtra = root.appendingPathComponent("1권_외전")
        try FileManager.default.createDirectory(at: vol1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: volExtra, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try Data([1]).write(to: vol1.appendingPathComponent("001.jpg"))
        try Data([1]).write(to: volExtra.appendingPathComponent("001.jpg"))
        // Cyclic symlink pointing back to root must never be traversed.
        try FileManager.default.createSymbolicLink(at: vol1.appendingPathComponent("loop"), withDestinationURL: root)

        let entries = try DirectoryEnumerator().enumerateImages(in: root, sortMode: .windowsCompatible, recursive: true)
        #expect(entries.map(\.id) == ["1권/001.jpg", "1권_외전/001.jpg"])
    }

    @Test("SiblingFolderNavigator skips empty folders and refuses escaping authorizedRoot (R1)")
    func siblingFolderNavigationSafety() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sib-nav-\(UUID().uuidString)")
        let f1 = root.appendingPathComponent("album1")
        let empty = root.appendingPathComponent("album2_empty")
        let f3 = root.appendingPathComponent("album3")
        try FileManager.default.createDirectory(at: f1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: f3, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try Data([1]).write(to: f1.appendingPathComponent("a.png"))
        try Data([1]).write(to: f3.appendingPathComponent("b.png"))

        let next = SiblingFolderNavigator.adjacentImageFolder(from: f1, insideAuthorizedRoot: root, direction: .next)
        #expect(next?.lastPathComponent == "album3")

        let prev = SiblingFolderNavigator.adjacentImageFolder(from: f3, insideAuthorizedRoot: root, direction: .previous)
        #expect(prev?.lastPathComponent == "album1")

        // Cannot ascend above authorizedRoot (`R1`).
        let escaped = SiblingFolderNavigator.adjacentImageFolder(from: root, insideAuthorizedRoot: root, direction: .next)
        #expect(escaped == nil)
    }

    @Test("AppSettings loads legacy JSON without 013 fields as grid + non-recursive")
    func legacySettingsFallback() throws {
        let json = #"{"schemaVersion":1,"locale":"ko","maxPixelMegapixels":150,"slideshowIntervalSeconds":3.0}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(decoded.browserLayoutStyle == .grid)
        #expect(decoded.recursiveSubfoldersEnabled == false)
    }
}
