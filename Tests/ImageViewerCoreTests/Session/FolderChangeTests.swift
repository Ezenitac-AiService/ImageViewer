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

    private func apply(_ change: FolderChange, to entries: [ImageEntry], currentIndex: Int?, root: String) -> FolderChange.Result {
        change.apply(to: entries, currentIndex: currentIndex, gone: change.goneItems(in: root))
    }

    private func change(removed: Set<String> = [], renamed: [String: String] = [:], added: Set<String> = []) -> FolderChange {
        FolderChange(removed: removed, renamed: renamed, added: added, origin: UUID())
    }

    @Test("A removed file leaves; the current image stays")
    func removal() {
        let result = apply(change(removed: ["/r/A/a.png"]), to: entries("a.png", "b.png", "c.png"), currentIndex: 2, root: root)
        #expect(result.entries.map(\.id) == ["b.png", "c.png"])
        #expect(result.currentIndex == 1)
        #expect(result.current == .unchanged)
        #expect(result.removedIDs == ["a.png"])
    }

    @Test("A removed current image moves to its neighbor, or to nothing",
          arguments: [(1, 1), (2, 1)])
    func currentRemoved(index: Int, expected: Int) {
        let list = entries("a.png", "b.png", "c.png")
        let result = apply(change(removed: ["/r/A/\(list[index].id)"]), to: list, currentIndex: index, root: root)
        #expect(result.currentIndex == expected)
        #expect(result.current == .replaced)
        let last = apply(change(removed: ["/r/A/a.png"]), to: entries("a.png"), currentIndex: 0, root: root)
        #expect(last.entries.isEmpty)
        #expect(last.currentIndex == nil)
        #expect(last.current == .replaced)
    }

    @Test("The current image follows its rename and keeps its place")
    func rename() {
        let result = apply(change(renamed: ["/r/A/b.png": "/r/A/z.png"]), to: entries("a.png", "b.png"), currentIndex: 1, root: root)
        #expect(result.entries.map(\.id) == ["a.png", "z.png"])
        #expect(result.entries[1].url.path == "/r/A/z.png")
        #expect(result.currentIndex == 1)
        #expect(result.current == .renamed)
        #expect(result.renamedIDs == ["b.png": "z.png"])
    }

    @Test("Equal names in other folders are untouched; recursive IDs match by path")
    func scope() {
        let list = entries("a.png", "sub/a.png", "sub/deep/c.png")
        #expect(apply(change(removed: ["/r/B/a.png"]), to: list, currentIndex: 0, root: root).entries == list)
        #expect(apply(change(removed: ["/r/A/sub/a.png"]), to: list, currentIndex: 0, root: root).entries.map(\.id) == ["a.png", "sub/deep/c.png"])
        // A removed folder takes everything below it, but not a folder with a longer name.
        #expect(apply(change(removed: ["/r/A/sub"]), to: list, currentIndex: 0, root: root).entries.map(\.id) == ["a.png"])
        #expect(apply(change(removed: ["/r/A/su"]), to: list, currentIndex: 0, root: root).entries == list)
        let renamed = apply(change(renamed: ["/r/A/sub/a.png": "/r/A/sub/b.png"]), to: list, currentIndex: 0, root: root)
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
    }

    /// The plain rule, path by path: what `goneItems` has to agree with.
    private func plainIDs(_ change: FolderChange, _ ids: [String], root: String) -> [String?] {
        ids.map { id in
            let path = FolderChange.join(root, id)
            if FolderChange.covers(path, change.removed.contains) { return nil }
            return change.renamed[path].map { FolderChange.relative($0, to: root) } ?? id
        }
    }

    @Test("Any mix of removed files, folders, and renames gives the result of the plain rule, for every root")
    func sameAsPlainRule() {
        var random = SystemRandomNumberGenerator()
        let names = ["a", "ab", "b", "가", "é", "e\u{301}x"]
        func path(_ depth: Int) -> String { (0..<depth).map { _ in names.randomElement(using: &random)! }.joined(separator: "/") }
        var kept = 0
        var gone = 0
        for _ in 0..<2_000 {
            let root = ["/", "/r", "/r/A", "/r/A/a", "/r/é", "/r/e\u{301}"].randomElement(using: &random)!
            let base = ["/", "/r", "/r/A", "/r/B", "/r/é"].randomElement(using: &random)!
            let ids = Array(Set((0..<12).map { _ in path(Int.random(in: 1...3, using: &random)) })).sorted()
            var removed = Set((0..<Int.random(in: 0...4, using: &random)).map { _ in FolderChange.join(base, path(Int.random(in: 1...3, using: &random))) })
            if Int.random(in: 0..<20, using: &random) == 0 { removed.insert("/r") }
            var renamed: [String: String] = [:]
            if let id = ids.randomElement(using: &random), Bool.random(using: &random) {
                let old = FolderChange.join(root, id)
                renamed[old] = FolderChange.join(FolderChange.parent(of: old), "new")
            }
            let change = change(removed: removed, renamed: renamed)
            let items = change.goneItems(in: root)
            let expected = plainIDs(change, ids, root: root)
            #expect(change.updatedIDs(ids, gone: items) == expected, "\(root) \(removed) \(renamed)")
            let list = ids.map { ImageEntry(id: $0, url: URL(fileURLWithPath: FolderChange.join(root, $0)), detectedFormat: nil, fileSizeBytes: 1) }
            let result = change.apply(to: list, currentIndex: 0, gone: items)
            #expect(result.entries.count == expected.compactMap { $0 }.count)
            #expect(result.removedIDs == Set(zip(ids, expected).filter { $0.1 == nil }.map(\.0)))
            kept += result.entries.count
            gone += result.removedIDs.count
        }
        #expect(kept > 1_000 && gone > 1_000)
    }
}
