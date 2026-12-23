import Foundation
import Testing
@testable import ImageViewerCore

@Suite("018 Bulk session edits (T081)")
struct ViewerSessionBulkTests {
    private func session(_ ids: String, current: Int) -> ViewerSession {
        ViewerSession(
            accessMode: .folder(rootURL: URL(fileURLWithPath: "/r"), bookmarkState: .none),
            entries: ids.map { ImageEntry(id: String($0), url: URL(fileURLWithPath: "/r/\($0)"), detectedFormat: nil, fileSizeBytes: 1) },
            currentIndex: current
        )
    }

    private func ids(_ session: ViewerSession) -> String { session.entries.map(\.id).joined() }

    @Test("Removing keeps the current entry when it survives, else selects the next survivor", arguments: [
        ("abcdef", 4, "ac", "bdef", "e"), ("abcdef", 1, "bc", "adef", "d"),
        ("abcdef", 5, "ef", "abcd", "d"), ("ab", 0, "ab", "", ""),
    ])
    func remove(all: String, current: Int, removed: String, left: String, selected: String) {
        var s = session(all, current: current)
        let result = s.removeEntries(ids: Set(removed.map(String.init)))
        #expect(ids(s) == left)
        #expect((s.currentEntry?.id ?? "") == selected)
        #expect(result.map(\.entry.id).joined() == removed)
        #expect(result.map(\.index) == removed.map { c in all.distance(from: all.startIndex, to: all.firstIndex(of: c)!) })
    }

    @Test("Removed entries go back to exactly the same order", arguments: ["abc", "ace", "f", "abcdef", "bdf"])
    func roundTrip(removed: String) {
        var s = session("abcdef", current: 0)
        let result = s.removeEntries(ids: Set(removed.map(String.init)))
        s.insertRestoredEntries(result.reversed())
        #expect(ids(s) == "abcdef")
        #expect(s.currentEntry?.id == String(removed.first!))
    }

    @Test("Listed entries are not duplicated, and an index past the end appends")
    func insertEdges() {
        var s = session("ab", current: 1)
        let extra = ImageEntry(id: "z", url: URL(fileURLWithPath: "/r/z"), detectedFormat: nil, fileSizeBytes: 1)
        s.insertRestoredEntries([(s.entries[0], 0), (extra, 99)])
        #expect(ids(s) == "abz")
        #expect(s.currentEntry?.id == "z")
        #expect(s.removeEntries(ids: ["missing"]).isEmpty)
    }
}
