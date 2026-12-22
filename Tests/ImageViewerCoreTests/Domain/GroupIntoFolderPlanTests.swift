import Foundation
import Testing
@testable import ImageViewerCore

@Suite("018 GroupIntoFolderPlan (T041, contract C8)")
struct GroupIntoFolderPlanTests {
    let folder = URL(fileURLWithPath: "/tmp/work")

    private func item(_ name: String, kind: ItemKind = .image, symlink: Bool = false, volume: String? = "v1") -> GroupIntoFolderPlan.Item {
        .init(url: folder.appendingPathComponent(name), kind: kind, isSymlink: symlink, volumeID: volume)
    }

    private func validate(_ items: [GroupIntoFolderPlan.Item], archive: Bool = false, writable: Bool = true) -> GroupIntoFolderPlan.Validation {
        GroupIntoFolderPlan.validate(items: items, isInsideArchive: archive, isFolderWritable: writable, folderVolumeID: "v1")
    }

    @Test("Each disabled reason")
    func reasons() {
        #expect(validate([item("a.png")]) == .ok)
        #expect(validate([item("a.png"), item("b.mp4", kind: .video)]) == .ok)
        #expect(validate([item("a.png")], archive: true) == .disabled(.insideArchive))
        #expect(validate([]) == .disabled(.empty))
        #expect(validate([item("a.png"), item("sub", kind: .folder)]) == .disabled(.containsFolderOrArchive))
        #expect(validate([item("a.png"), item("b.cbz", kind: .archive(.cbz))]) == .disabled(.containsFolderOrArchive))
        #expect(validate([item("a.png", volume: "v2")]) == .disabled(.crossVolume))
        #expect(validate([item("a.png")], writable: false) == .disabled(.readOnlyLocation))
        #expect(validate([item("link.png", symlink: true)]) == .disabled(.symlink))
    }

    @Test("Unique names follow the rename rules and add ' 2', ' 3' suffixes")
    func uniqueNames() {
        #expect(GroupIntoFolderPlan.uniqueFolderName(base: "New Folder", existing: []) == "New Folder")
        #expect(GroupIntoFolderPlan.uniqueFolderName(base: "New Folder", existing: ["new folder"]) == "New Folder 2")
        #expect(GroupIntoFolderPlan.uniqueFolderName(base: "New Folder", existing: ["New Folder", "New Folder 2"]) == "New Folder 3")
        #expect(GroupIntoFolderPlan.isValidFolderName("Trip"))
        for bad in ["", "  ", ".hidden", "a/b", "a:b", "..", "x..y"] {
            #expect(!GroupIntoFolderPlan.isValidFolderName(bad))
        }
    }

    @Test("Names over the file-system limit (255 UTF-16 units) are rejected (T077)")
    func overLengthNames() {
        #expect(GroupIntoFolderPlan.isValidFolderName(String(repeating: "a", count: 255)))
        #expect(!GroupIntoFolderPlan.isValidFolderName(String(repeating: "a", count: 256)))
        // 765 UTF-8 bytes, but APFS accepts it.
        #expect(GroupIntoFolderPlan.isValidFolderName(String(repeating: "가", count: 255)))
        #expect(!GroupIntoFolderPlan.isValidFolderName(String(repeating: "😀", count: 128)))
    }
}
