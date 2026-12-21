import Foundation
import Testing
@testable import ImageViewerCore

@Suite("DirectoryEnumerator & Fault-Injection Tests")
struct DirectoryAndBookmarkTests {
    @Test("Enumerates regular image files deterministically and skips symlinks")
    func skipsSymlinksAndSorts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("iv-enum-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let pngHeader = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try pngHeader.write(to: root.appendingPathComponent("img2.png"))
        try pngHeader.write(to: root.appendingPathComponent("img10.png"))
        try pngHeader.write(to: root.appendingPathComponent("img1.png"))
        try Data("not an image".utf8).write(to: root.appendingPathComponent("notes.txt"))
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("sym.png"),
            withDestinationURL: root.appendingPathComponent("img1.png")
        )

        let enumerator = DirectoryEnumerator()
        let entries = try enumerator.enumerateImages(in: root)
        #expect(entries.map(\.id) == ["img1.png", "img2.png", "img10.png"])
        // Two-phase fast enumeration leaves detectedFormat nil until selected/verified (UX-C2 / FR-015).
        #expect(entries.allSatisfy { $0.detectedFormat == nil })
    }

    @Test("ViewerSession singleFile mode disables sibling navigation")
    func singleFileDisablesSiblings() {
        var session = ViewerSession(accessMode: .singleFile(url: URL(fileURLWithPath: "/only.png")))
        #expect(!session.canNavigateSiblings)
        let movedNext = session.nextImage()
        let movedPrev = session.previousImage()
        #expect(!movedNext)
        #expect(!movedPrev)
    }
}
