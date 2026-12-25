import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 First screen performance (T062, SC-006)", .serialized)
struct FirstScreenPerfTests {
    @Test("Listing, sorting and laying out a 10,000-entry folder takes <= 1 s")
    func firstScreen() throws {
        let fixture = try LargeFolderFixture(totalEntries: 10_000)
        defer { fixture.tearDown() }
        let clock = ContinuousClock()
        var items: [BrowserItem] = []
        let elapsed = try clock.measure {
            items = try ContainerScanner().scanFolder(fixture.root, recursive: false, sortMode: .windowsCompatible)
            items = BrowserSorter.sort(items, key: .name, ascending: true, naturalSortMode: .windowsCompatible)
            _ = BrowserLayoutFrames.frames(
                style: .justified,
                aspectRatios: items.map { $0.aspectRatio ?? 1 },
                containerWidth: 1280, cardSize: 180, spacing: 10
            )
        }
        let scanTime = try clock.measure { _ = try ContainerScanner().scanFolder(fixture.root, recursive: false, sortMode: .windowsCompatible) }
        let sortTime = clock.measure { _ = BrowserSorter.sort(items, key: .name, ascending: true, naturalSortMode: .windowsCompatible) }
        print("[perf] first screen scan \(scanTime), sort \(sortTime)")
        let limit = PerfBudget.scaled(.seconds(1))
        PerfBudget.report("first screen of 10,000 entries", elapsed, limit: limit)
        #expect(items.count == fixture.totalEntries)
        #expect(elapsed <= limit, "first screen: \(elapsed)")
    }
}
