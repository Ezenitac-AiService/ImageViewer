import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 ContainerScanner (T005)")
struct ContainerScannerTests {
    @Test("Direct listing classifies folders, archives, images, videos and skips symlinks")
    func classifiesDirectChildren() throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        try GalleryFixtureBuilder.writeImage("cover.png", in: tree.parent)
        try GalleryFixtureBuilder.writeVideo("intro.mov", in: tree.parent)
        try Data("x".utf8).write(to: tree.parent.appendingPathComponent("notes.txt"))

        let items = try ContainerScanner().scanFolder(tree.parent, recursive: false, sortMode: .windowsCompatible)
        let names = Set(items.map(\.name))
        #expect(!names.contains("S"))
        #expect(!names.contains("notes.txt"))
        #expect(items.first { $0.name == "A" }?.kind == .folder)
        #expect(items.first { $0.name == "B.zip" }?.kind == .archive(.zip))
        #expect(items.first { $0.name == "C.cbz" }?.kind == .archive(.cbz))
        #expect(items.first { $0.name == "cover.png" }?.kind == .image)
        #expect(items.first { $0.name == "intro.mov" }?.kind == .video)
        #expect(items.first { $0.name == "cover.png" }?.modifiedAt != nil)
        #expect(items.first { $0.name == "cover.png" }?.fileSize == Int64(GalleryFixtureBuilder.pngBytes.count))
        #expect(items.first { $0.name == "A" }?.aspectRatio == 1.0)
    }

    @Test("Search keys are folded once (case, diacritics, width)")
    func searchKeyIsFolded() {
        #expect(BrowserItem.foldedSearchKey("Café ＡＢＣ") == "cafe abc")
    }

    @Test("Finder color tags are read from .tagNamesKey")
    func readsFinderTags() throws {
        let root = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try GalleryFixtureBuilder.writeImage("tagged.png", in: root)
        try (url as NSURL).setResourceValue(["Red", "Project X", "Blue"], forKey: .tagNamesKey)

        let items = try ContainerScanner().scanFolder(root, recursive: false, sortMode: .windowsCompatible)
        #expect(items.first?.tags == [.red, .blue])
    }

    @Test("Recursive mode yields media only, with relative-path IDs (Q21)")
    func recursiveYieldsMediaOnly() throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let items = try ContainerScanner().scanFolder(tree.parent, recursive: true, sortMode: .windowsCompatible)
        #expect(items.allSatisfy { !$0.kind.isContainer })
        #expect(Set(items.map(\.id)) == ["A/a1.png", "A/a2.png", "F/clip.mp4"])
    }

    @Test("Containers come first in natural order, media follow in natural order")
    func naturalOrdering() throws {
        let root = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try GalleryFixtureBuilder.writeImage("img10.png", in: root)
        try GalleryFixtureBuilder.writeImage("img2.png", in: root)
        try GalleryFixtureBuilder.makeFolder("vol10", in: root)
        try GalleryFixtureBuilder.writeArchive("vol2.zip", in: root, data: GalleryFixtureBuilder.imageZip())
        let items = try ContainerScanner().scanFolder(root, recursive: false, sortMode: .windowsCompatible)
        #expect(items.map(\.name) == ["vol2.zip", "vol10", "img2.png", "img10.png"])
    }

    @Test("MediaSummary counts each kind; archive count omitted when recursive")
    func mediaSummaryCounts() throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let items = try ContainerScanner().scanFolder(tree.parent, recursive: false, sortMode: .windowsCompatible)
        let summary = MediaSummary(items: items, recursive: false)
        #expect(summary.folders == 3)
        #expect(summary.archives == 3)
        #expect(summary.images == 0)
        #expect(summary.videos == 0)

        let recursiveItems = try ContainerScanner().scanFolder(tree.parent, recursive: true, sortMode: .windowsCompatible)
        let recursiveSummary = MediaSummary(items: recursiveItems, recursive: true)
        #expect(recursiveSummary.archives == nil)
        #expect(recursiveSummary.images == 2)
        #expect(recursiveSummary.videos == 1)
        #expect(MediaSummary.counting.images == nil)
    }

    @Test("Archive index descriptors map to image BrowserItems")
    func archiveItems() throws {
        let root = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try GalleryFixtureBuilder.writeArchive("v.cbz", in: root, data: GalleryFixtureBuilder.imageZip())
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let index = try ZipArchiveReader.indexArchive(fileHandle: handle)
        let items = ContainerScanner.items(fromArchiveIndex: index, archiveURL: url)
        #expect(items.map(\.name) == ["p1.png", "p2.png", "p10.png"])
        #expect(items.allSatisfy { $0.kind == .image && $0.entry?.archiveDescriptor != nil })
    }
}
