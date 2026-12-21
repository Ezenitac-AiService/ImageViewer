import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 SiblingContainerNavigator (T017, Q8)")
struct SiblingContainerNavigatorTests {
    private func folder(_ url: URL, _ root: URL) -> ContainerLocation { ContainerLocation.folder(url, authorizedRoot: root)! }
    private func archive(_ url: URL, _ root: URL) -> ContainerLocation { ContainerLocation.archive(url, authorizedRoot: root)! }

    @Test("Next from A visits B.zip, then encrypted C.cbz, then F — skipping empty D, corrupt E and symlink S")
    func forwardTraversal() async throws {
        let t = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: t.root) }
        let nav = SiblingContainerNavigator(qualifier: InProcessArchiveQualifier())

        let fromA = await nav.adjacent(from: folder(t.folderA, t.root), root: t.root, direction: .next, naturalSortMode: .windowsCompatible)
        #expect(fromA == archive(t.archiveB, t.root))
        let fromB = await nav.adjacent(from: archive(t.archiveB, t.root), root: t.root, direction: .next, naturalSortMode: .windowsCompatible)
        #expect(fromB == archive(t.archiveC, t.root))
        let fromC = await nav.adjacent(from: archive(t.archiveC, t.root), root: t.root, direction: .next, naturalSortMode: .windowsCompatible)
        #expect(fromC == folder(t.folderF, t.root))
        let fromF = await nav.adjacent(from: folder(t.folderF, t.root), root: t.root, direction: .next, naturalSortMode: .windowsCompatible)
        #expect(fromF == nil)
    }

    @Test("Previous from F skips E and D and lands on C.cbz")
    func backwardTraversal() async throws {
        let t = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: t.root) }
        let nav = SiblingContainerNavigator(qualifier: InProcessArchiveQualifier())
        let prev = await nav.adjacent(from: folder(t.folderF, t.root), root: t.root, direction: .previous, naturalSortMode: .windowsCompatible)
        #expect(prev == archive(t.archiveC, t.root))
        let first = await nav.adjacent(from: folder(t.folderA, t.root), root: t.root, direction: .previous, naturalSortMode: .windowsCompatible)
        #expect(first == nil)
    }

    @Test("A corrupt verdict is cached for the session (no retry storm)")
    func corruptVerdictCached() async throws {
        let t = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: t.root) }
        let qualifier = InProcessArchiveQualifier()
        let nav = SiblingContainerNavigator(qualifier: qualifier)
        for _ in 0..<3 {
            _ = await nav.adjacent(from: archive(t.archiveC, t.root), root: t.root, direction: .next, naturalSortMode: .windowsCompatible)
        }
        #expect(qualifier.callCount(for: t.archiveE) == 1)
        #expect(await nav.cache.verdict(for: t.archiveE) == .corrupt)
    }

    @Test("Nothing at or above the authorized root is ever returned (CWE-22)")
    func neverEscapesRoot() async throws {
        let t = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: t.root) }
        let nav = SiblingContainerNavigator(qualifier: InProcessArchiveQualifier())
        // `parent` is the root itself: its siblings live outside the authorized root.
        let atRoot = await nav.adjacent(from: folder(t.parent, t.parent), root: t.parent, direction: .next, naturalSortMode: .windowsCompatible)
        #expect(atRoot == nil)
        // Siblings of `A` when the root is `A` itself are never listed either.
        let rootA = await nav.adjacent(from: folder(t.folderA, t.folderA), root: t.folderA, direction: .next, naturalSortMode: .windowsCompatible)
        #expect(rootA == nil)
    }

    @Test("Folder qualification requires a direct supported image or video")
    func folderQualification() throws {
        let t = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: t.root) }
        #expect(SiblingContainerNavigator.folderQualifies(t.folderA))
        #expect(SiblingContainerNavigator.folderQualifies(t.folderF))
        #expect(!SiblingContainerNavigator.folderQualifies(t.folderD))
        // Media only in a nested subfolder does not qualify.
        let nested = try GalleryFixtureBuilder.makeFolder("deep", in: t.folderD)
        try GalleryFixtureBuilder.writeImage("x.png", in: nested)
        #expect(!SiblingContainerNavigator.folderQualifies(t.folderD))
    }

    @Test("Archive qualification maps empty, encrypted, and normal archives")
    func archiveQualification() async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let q = InProcessArchiveQualifier()
        let ok = try GalleryFixtureBuilder.writeArchive("ok.zip", in: root, data: GalleryFixtureBuilder.imageZip())
        let enc = try GalleryFixtureBuilder.writeArchive("enc.zip", in: root, data: GalleryFixtureBuilder.imageZip(encrypted: true))
        let empty = try GalleryFixtureBuilder.writeArchive("empty.zip", in: root, data: GalleryFixtureBuilder.emptyZip())
        #expect(await q.qualify(archiveURL: ok) == .hasImages)
        #expect(await q.qualify(archiveURL: enc) == .encrypted)
        #expect(await q.qualify(archiveURL: empty) == .empty)
        #expect(ArchiveQualification.encrypted.qualifies)
        #expect(!ArchiveQualification.empty.qualifies)
        #expect(!ArchiveQualification.transientFailure.isCacheable)
    }
}
