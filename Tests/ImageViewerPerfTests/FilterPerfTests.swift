import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 Filter performance (T062, SC-003)")
struct FilterPerfTests {
    @Test("Filtering 10,000 items with text, tags and kind takes <= 100 ms")
    func filterTenThousand() {
        let url = URL(fileURLWithPath: "/tmp/perf")
        let items = (0..<10_000).map { i in
            BrowserItem(
                id: "img-\(i).png", kind: i % 20 == 0 ? .video : .image, name: "Ünïcode Photo \(i).png", url: url,
                tags: i % 3 == 0 ? [.red] : []
            )
        }
        var filter = BrowserFilter(text: "photo 9", tags: TagFilterState(selectedColors: [.red]), kind: .images)
        let clock = ContinuousClock()
        var result: [BrowserItem] = []
        let elapsed = clock.measure {
            for text in ["p", "ph", "pho", "photo", "photo 9"] {
                filter.text = text
                result = filter.apply(items)
            }
        }
        let limit = PerfBudget.scaled(.milliseconds(100))
        PerfBudget.report("filter 10,000 items, per keystroke", elapsed / 5, limit: limit)
        #expect(!result.isEmpty)
        #expect(elapsed / 5 <= limit, "per keystroke: \(elapsed / 5)")
    }
}
