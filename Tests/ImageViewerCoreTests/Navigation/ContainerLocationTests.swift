import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 ContainerLocation & breadcrumbs (T004)")
struct ContainerLocationTests {
    @Test("Folder inside the authorized root is accepted; delimiter-confusable siblings are rejected (CWE-22)")
    func rootBoundaryUsesPathDelimiters() throws {
        let base = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: base) }
        let root = try GalleryFixtureBuilder.makeFolder("root", in: base)
        let inside = try GalleryFixtureBuilder.makeFolder("inside", in: root)
        let evil = try GalleryFixtureBuilder.makeFolder("root-evil", in: base)

        #expect(ContainerLocation.folder(inside, authorizedRoot: root) != nil)
        #expect(ContainerLocation.folder(root, authorizedRoot: root) != nil)
        #expect(ContainerLocation.folder(evil, authorizedRoot: root) == nil)
        #expect(ContainerLocation.folder(base, authorizedRoot: root) == nil)
    }

    @Test("Archive location requires zip/cbz extension and a parent folder inside the root")
    func archiveValidation() throws {
        let base = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: base) }
        let root = try GalleryFixtureBuilder.makeFolder("root", in: base)
        let zip = try GalleryFixtureBuilder.writeArchive("Vol1.CBZ", in: root, data: GalleryFixtureBuilder.imageZip())
        let txt = try GalleryFixtureBuilder.writeArchive("notes.txt", in: root, data: Data("x".utf8))
        let outside = try GalleryFixtureBuilder.writeArchive("out.zip", in: base, data: GalleryFixtureBuilder.imageZip())

        let location = try #require(ContainerLocation.archive(zip, authorizedRoot: root))
        #expect(location.isArchive)
        #expect(location.parentFolderURL?.path == root.path)
        #expect(ContainerLocation.archive(txt, authorizedRoot: root) == nil)
        #expect(ContainerLocation.archive(outside, authorizedRoot: root) == nil)
    }

    @Test("Breadcrumb locks segments above the root and ends with the archive segment")
    func breadcrumbLocksAncestors() throws {
        let base = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: base) }
        let root = try GalleryFixtureBuilder.makeFolder("Photos", in: base)
        let parent = try GalleryFixtureBuilder.makeFolder("Comics", in: root)
        let zip = try GalleryFixtureBuilder.writeArchive("Vol1.cbz", in: parent, data: GalleryFixtureBuilder.imageZip())
        let location = try #require(ContainerLocation.archive(zip, authorizedRoot: root))

        let crumbs = location.breadcrumb(authorizedRoot: root)
        let unlocked = crumbs.filter { !$0.isLocked }
        #expect(unlocked.map(\.name) == ["Photos", "Comics", "Vol1.cbz"])
        #expect(crumbs.filter(\.isLocked).allSatisfy { $0.location == nil })
        #expect(crumbs.last?.isCurrent == true)
        #expect(crumbs.contains { $0.isLocked })
        #expect(unlocked.first?.location == ContainerLocation.folder(root, authorizedRoot: root))
    }

    @Test("Go Up: archive → its folder, folder → parent, nil at the authorized root")
    func goUpStopsAtRoot() throws {
        let base = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: base) }
        let root = try GalleryFixtureBuilder.makeFolder("root", in: base)
        let child = try GalleryFixtureBuilder.makeFolder("child", in: root)
        let zip = try GalleryFixtureBuilder.writeArchive("a.zip", in: child, data: GalleryFixtureBuilder.imageZip())

        let archive = try #require(ContainerLocation.archive(zip, authorizedRoot: root))
        #expect(archive.parent(authorizedRoot: root) == ContainerLocation.folder(child, authorizedRoot: root))
        let folder = try #require(ContainerLocation.folder(child, authorizedRoot: root))
        #expect(folder.parent(authorizedRoot: root) == ContainerLocation.folder(root, authorizedRoot: root))
        let rootLocation = try #require(ContainerLocation.folder(root, authorizedRoot: root))
        #expect(rootLocation.parent(authorizedRoot: root) == nil)
    }

    @Test("Display names are redacted of control characters")
    func displayNameIsSanitized() throws {
        let base = try GalleryFixtureBuilder.makeTempRoot()
        defer { try? FileManager.default.removeItem(at: base) }
        let weird = try GalleryFixtureBuilder.makeFolder("bad\u{1B}[31mname", in: base)
        let location = try #require(ContainerLocation.folder(weird, authorizedRoot: base))
        #expect(!location.displayName.contains("\u{1B}"))
        #expect(location.displayName.contains("name"))
    }
}
