import Foundation
import Testing
@testable import ImageViewerCore

/// `019` T015 (data-model §1 `FolderChange`, FR-004, R5).
@Suite("019 FolderChange (T015)")
struct FolderChangeTests {
    private let root = "/r/A"

    private func entries(_ ids: String...) -> [ImageEntry] {
        ids.map { ImageEntry(id: $0, url: URL(fileURLWithPath: "/r/A/\($0)"), detectedFormat: nil, fileSizeBytes: 1) }
    }

    private func change(removed: Set<String> = [], renamed: [String: String] = [:], added: Set<String> = []) -> FolderChange {
        FolderChange(removed: removed, renamed: renamed, added: added, origin: UUID())
    }

    @Test("A removed file leaves; the current image stays")
    func removal() {
        let result = change(removed: ["/r/A/a.png"]).apply(to: entries("a.png", "b.png", "c.png"), currentIndex: 2, root: root)
        #expect(result.entries.map(\.id) == ["b.png", "c.png"])
        #expect(result.currentIndex == 1)
        #expect(result.current == .unchanged)
        #expect(result.removedIDs == ["a.png"])
    }

    @Test("A removed current image moves to its neighbor, or to nothing",
          arguments: [(1, 1), (2, 1)])
    func currentRemoved(index: Int, expected: Int) {
        let list = entries("a.png", "b.png", "c.png")
        let result = change(removed: ["/r/A/\(list[index].id)"]).apply(to: list, currentIndex: index, root: root)
        #expect(result.currentIndex == expected)
        #expect(result.current == .replaced)
        let last = change(removed: ["/r/A/a.png"]).apply(to: entries("a.png"), currentIndex: 0, root: root)
        #expect(last.entries.isEmpty)
        #expect(last.currentIndex == nil)
        #expect(last.current == .replaced)
    }

    @Test("The current image follows its rename and keeps its place")
    func rename() {
        let result = change(renamed: ["/r/A/b.png": "/r/A/z.png"]).apply(to: entries("a.png", "b.png"), currentIndex: 1, root: root)
        #expect(result.entries.map(\.id) == ["a.png", "z.png"])
        #expect(result.entries[1].url.path == "/r/A/z.png")
        #expect(result.currentIndex == 1)
        #expect(result.current == .renamed)
        #expect(result.renamedIDs == ["b.png": "z.png"])
    }

    @Test("Equal names in other folders are untouched; recursive IDs match by path")
    func scope() {
        let list = entries("a.png", "sub/a.png", "sub/deep/c.png")
        #expect(change(removed: ["/r/B/a.png"]).apply(to: list, currentIndex: 0, root: root).entries == list)
        #expect(change(removed: ["/r/A/sub/a.png"]).apply(to: list, currentIndex: 0, root: root).entries.map(\.id) == ["a.png", "sub/deep/c.png"])
        // A removed folder takes everything below it, but not a folder with a longer name.
        #expect(change(removed: ["/r/A/sub"]).apply(to: list, currentIndex: 0, root: root).entries.map(\.id) == ["a.png"])
        #expect(change(removed: ["/r/A/su"]).apply(to: list, currentIndex: 0, root: root).entries == list)
        let renamed = change(renamed: ["/r/A/sub/a.png": "/r/A/sub/b.png"]).apply(to: list, currentIndex: 0, root: root)
        #expect(renamed.entries.map(\.id) == ["a.png", "sub/b.png", "sub/deep/c.png"])
    }

    @Test("Added files ask for a new listing of the folders that show them")
    func additions() {
        let added = change(added: ["/r/A/new.png", "/r/A/sub/x.png"])
        #expect(added.needsRelisting(root: "/r/A", recursive: false))
        #expect(added.needsRelisting(root: "/r/A/sub", recursive: false))
        #expect(!added.needsRelisting(root: "/r", recursive: false))
        #expect(added.needsRelisting(root: "/r", recursive: true))
        #expect(!added.needsRelisting(root: "/r/A/su", recursive: true))
        #expect(!change(removed: ["/r/A/a.png"]).needsRelisting(root: "/r/A", recursive: false))
    }

    @Test("A removed or restored location is recognized, also through its parent")
    func locations() {
        #expect(change(removed: ["/r/A"]).removes("/r/A"))
        #expect(change(removed: ["/r"]).removes("/r/A"))
        #expect(!change(removed: ["/r/A/a.png"]).removes("/r/A"))
        #expect(!change(removed: ["/r/A"]).removes("/r/AB"))
        #expect(change(added: ["/r"]).restores("/r/A"))
        #expect(!change(added: ["/r/B"]).restores("/r/A"))
    }
}
