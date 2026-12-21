import Foundation
import Testing
@testable import ImageViewerCore

@Suite("015 Finder Color Tags, Filter, Rename Validator & Undo Models")
struct FileOrganizationModelsTests {
    @Test("Maps exact macOS English and Korean Finder color tag names (F1)")
    func mapsExactMacOSFinderColorAliases() {
        #expect(FinderColorTag.canonical(for: "Red") == .red)
        #expect(FinderColorTag.canonical(for: "빨간색") == .red)
        #expect(FinderColorTag.canonical(for: "빨강") == .red)
        #expect(FinderColorTag.canonical(for: "Orange") == .orange)
        #expect(FinderColorTag.canonical(for: "주황색") == .orange)
        #expect(FinderColorTag.canonical(for: "Yellow") == .yellow)
        #expect(FinderColorTag.canonical(for: "노란색") == .yellow)
        #expect(FinderColorTag.canonical(for: "Green") == .green)
        #expect(FinderColorTag.canonical(for: "녹색") == .green)
        #expect(FinderColorTag.canonical(for: "초록") == .green)
        #expect(FinderColorTag.canonical(for: "Blue") == .blue)
        #expect(FinderColorTag.canonical(for: "파란색") == .blue)
        #expect(FinderColorTag.canonical(for: "Purple") == .purple)
        #expect(FinderColorTag.canonical(for: "보라색") == .purple)
        #expect(FinderColorTag.canonical(for: "Gray") == .gray)
        #expect(FinderColorTag.canonical(for: "Grey") == .gray)
        #expect(FinderColorTag.canonical(for: "회색") == .gray)
        #expect(FinderColorTag.canonical(for: "여행") == nil)
    }

    @Test("Preserves unrelated custom Finder tags when toggling a color tag (Q7: A)")
    func preservesCustomTagsOnToggle() {
        let existing = ["여행", "빨간색", "Work"]
        let removed = FinderColorTag.toggleTag(.red, in: existing, preferredName: "빨간색")
        #expect(removed == ["여행", "Work"])

        let added = FinderColorTag.toggleTag(.blue, in: removed, preferredName: "파란색")
        #expect(added == ["여행", "Work", "파란색"])
    }

    @Test("TagFilterState uses OR matching semantics and optional untagged inclusion (Q5: A)")
    func tagFilterMatchesUsingOR() {
        var filter = TagFilterState()
        #expect(filter.matches(entryTags: []))
        #expect(filter.matches(entryTags: [.red]))

        filter.selectedColors = [.red, .yellow]
        #expect(filter.matches(entryTags: [.red]))
        #expect(filter.matches(entryTags: [.yellow]))
        #expect(filter.matches(entryTags: [.red, .blue]))
        #expect(!filter.matches(entryTags: [.blue]))
        #expect(!filter.matches(entryTags: []))

        filter.includeUntagged = true
        #expect(filter.matches(entryTags: []))
        #expect(!filter.matches(entryTags: [.green]))
    }

    @Test("RenameFilenameValidator preserves extension (Q6: A), rejects invalid names, allows APFS case-only rename (F4)")
    func validatesRenameBaseNames() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("iv-rename-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let orig = dir.appendingPathComponent("photo.jpg")
        let other = dir.appendingPathComponent("taken.jpg")
        try Data("a".utf8).write(to: orig)
        try Data("b".utf8).write(to: other)

        // Valid rename preserves extension
        let valid = try RenameFilenameValidator.buildRenamedURL(for: orig, newBaseName: "vacation_01")
        #expect(valid.lastPathComponent == "vacation_01.jpg")

        // Case-only rename on same directory must NOT falsely report collision (F4)
        let cased = try RenameFilenameValidator.buildRenamedURL(for: orig, newBaseName: "Photo")
        #expect(cased.lastPathComponent == "Photo.jpg")

        // Collision with another file fails closed
        #expect(throws: FileOrganizationError.nameCollision) {
            _ = try RenameFilenameValidator.buildRenamedURL(for: orig, newBaseName: "taken")
        }

        // Invalid names rejected
        for bad in ["", "   ", ".hidden", "a/b", "a:b", "a..b", "bad\0name"] {
            #expect(throws: FileOrganizationError.invalidFileName) {
                _ = try RenameFilenameValidator.buildRenamedURL(for: orig, newBaseName: bad)
            }
        }
    }

    @Test("UndoableActionRecord stores unified single-slot Undo variants (Q4: A)")
    func undoableActionRecordVariants() {
        let urlA = URL(fileURLWithPath: "/tmp/a.jpg")
        let urlB = URL(fileURLWithPath: "/tmp/b.jpg")
        let rename = UndoableActionRecord.rename(entryID: "a.jpg", originalURL: urlA, renamedURL: urlB)
        #expect(rename == .rename(entryID: "a.jpg", originalURL: urlA, renamedURL: urlB))
    }
}
