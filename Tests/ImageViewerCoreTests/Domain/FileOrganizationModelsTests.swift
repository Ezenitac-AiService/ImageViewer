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

@Suite("018 UndoableActionRecord batch and group (T042)")
struct UndoableBatchRecordTests {
    private func entry(_ name: String) -> ImageEntry {
        ImageEntry(id: name, url: URL(fileURLWithPath: "/tmp/\(name)"), detectedFormat: .png, fileSizeBytes: 1)
    }

    @Test("A batch replays in reverse order")
    func batchReverse() {
        let records: [UndoableActionRecord] = (0..<3).map { i in
            .move(entry: entry("f\(i)"), originalIndex: i, originalURL: URL(fileURLWithPath: "/a/f\(i)"), movedURL: URL(fileURLWithPath: "/b/f\(i)"))
        }
        let batch = UndoableActionRecord.batch(records)
        #expect(batch.undoReplayOrder == Array(records.reversed()))
        #expect(batch.itemCount == 3)
    }

    @Test("A group record keeps every original and moved URL")
    func groupKeepsURLs() {
        let moves = (0..<4).map { i in
            GroupedMove(entry: entry("g\(i)"), originalIndex: i,
                        originalURL: URL(fileURLWithPath: "/w/g\(i)"), movedURL: URL(fileURLWithPath: "/w/New/g\(i)"))
        }
        let record = UndoableActionRecord.groupIntoFolder(folderURL: URL(fileURLWithPath: "/w/New"), moves: moves)
        guard case .groupIntoFolder(let folder, let kept) = record else {
            Issue.record("wrong case")
            return
        }
        #expect(folder.lastPathComponent == "New")
        #expect(kept.map(\.originalURL) == moves.map(\.originalURL))
        #expect(kept.map(\.movedURL) == moves.map(\.movedURL))
        #expect(record.itemCount == 4)
    }

    @Test("Existing single-item cases are unchanged")
    func existingCases() {
        let trash = UndoableActionRecord.trash(entry: entry("t"), originalIndex: 0, originalURL: URL(fileURLWithPath: "/t"),
                                               trashedURL: URL(fileURLWithPath: "/T/t"), isSingleFileMode: false)
        #expect(trash.undoReplayOrder == [trash])
        #expect(trash.itemCount == 1)
        #expect(trash.originalURL == URL(fileURLWithPath: "/t"))
    }
}

