import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `015` SC-003, F5, the time limit of the tag filter.
@Suite("015 Tag filter, time limit", .serialized, .takesTurns)
@MainActor
struct TagFilterPerfTests {
    @Test("Filtering 1,000 entries by two tags takes less than 100 ms")
    func orFilter() throws {
        let dir = try GalleryFixtureBuilder.makeTempRoot("iv-015-tag-filter")
        defer { try? FileManager.default.removeItem(at: dir) }
        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: dir.appendingPathComponent("settings.json")))
        var entries: [ImageEntry] = []
        for i in 0..<1_000 {
            let id = "img_\(i).jpg"
            entries.append(ImageEntry(id: id, url: dir.appendingPathComponent(id), detectedFormat: nil, fileSizeBytes: 1))
            if i % 3 == 0 {
                model.entryTags[id] = [.red]
            } else if i % 5 == 0 {
                model.entryTags[id] = [.yellow]
            }
        }
        model.session = ViewerSession(accessMode: .folder(rootURL: dir, bookmarkState: .none), entries: entries, currentIndex: 0)
        model.toggleTagFilter(.red)
        model.toggleTagFilter(.yellow)

        let clock = ContinuousClock()
        var count = 0
        let elapsed = clock.measure { count = model.filteredEntries.count }
        let limit = PerfBudget.scaled(.milliseconds(100))
        PerfBudget.report("tag filter on 1,000 entries", elapsed, limit: limit)
        #expect(count > 0)
        #expect(elapsed < limit, "OR filter: \(elapsed)")
    }
}
