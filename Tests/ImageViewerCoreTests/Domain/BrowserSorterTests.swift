import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 BrowserSorter (T006)")
struct BrowserSorterTests {
    private func item(
        _ name: String,
        _ kind: ItemKind = .image,
        size: Int64? = nil,
        modified: Date? = nil,
        capture: Date? = nil,
        tags: Set<FinderColorTag> = []
    ) -> BrowserItem {
        BrowserItem(
            id: name, kind: kind, name: name, url: URL(fileURLWithPath: "/tmp/\(name)"),
            fileSize: size, modifiedAt: modified, tags: tags, captureDate: capture
        )
    }

    private let mixed: [BrowserItem] = [
        BrowserItem(id: "z10.png", kind: .image, name: "z10.png", url: URL(fileURLWithPath: "/z10.png"), fileSize: 1),
        BrowserItem(id: "vol10", kind: .folder, name: "vol10", url: URL(fileURLWithPath: "/vol10")),
        BrowserItem(id: "z2.png", kind: .image, name: "z2.png", url: URL(fileURLWithPath: "/z2.png"), fileSize: 9),
        BrowserItem(id: "vol2.cbz", kind: .archive(.cbz), name: "vol2.cbz", url: URL(fileURLWithPath: "/vol2.cbz")),
    ]

    @Test("Containers always precede media in natural order for every key and direction", arguments: BrowserSortKey.allCases)
    func containersFirst(key: BrowserSortKey) {
        for ascending in [true, false] {
            let sorted = BrowserSorter.sort(mixed, key: key, ascending: ascending, naturalSortMode: .windowsCompatible)
            #expect(Array(sorted.prefix(2).map(\.name)) == ["vol2.cbz", "vol10"])
        }
    }

    @Test("Name sort uses the Windows-compatible comparator and flips on descending")
    func nameSort() {
        let items = [item("img10.png"), item("img2.png"), item("img1.png")]
        #expect(BrowserSorter.sort(items, key: .name, ascending: true, naturalSortMode: .windowsCompatible).map(\.name)
                == ["img1.png", "img2.png", "img10.png"])
        #expect(BrowserSorter.sort(items, key: .name, ascending: false, naturalSortMode: .windowsCompatible).map(\.name)
                == ["img10.png", "img2.png", "img1.png"])
    }

    @Test("Size and date sorts break ties by natural name")
    func tieBreaks() {
        let d = Date(timeIntervalSince1970: 1_000)
        let items = [item("b10.png", size: 5, modified: d), item("b2.png", size: 5, modified: d), item("a.png", size: 1, modified: d.addingTimeInterval(-10))]
        #expect(BrowserSorter.sort(items, key: .fileSize, ascending: true, naturalSortMode: .windowsCompatible).map(\.name)
                == ["a.png", "b2.png", "b10.png"])
        #expect(BrowserSorter.sort(items, key: .fileSize, ascending: false, naturalSortMode: .windowsCompatible).map(\.name)
                == ["b2.png", "b10.png", "a.png"])
        #expect(BrowserSorter.sort(items, key: .dateModified, ascending: true, naturalSortMode: .windowsCompatible).map(\.name)
                == ["a.png", "b2.png", "b10.png"])
    }

    @Test("EXIF sort falls back to the modification date when no capture date exists")
    func exifFallback() {
        let base = Date(timeIntervalSince1970: 10_000)
        let items = [
            item("late.png", modified: base, capture: base.addingTimeInterval(500)),
            item("nodate.png", modified: base.addingTimeInterval(100)),
            item("early.png", modified: base.addingTimeInterval(900), capture: base.addingTimeInterval(-500)),
        ]
        #expect(BrowserSorter.sort(items, key: .exifDate, ascending: true, naturalSortMode: .windowsCompatible).map(\.name)
                == ["early.png", "nodate.png", "late.png"])
    }

    @Test("Finder tag sort: earliest color, then more tags, then name; untagged last (Q27)")
    func finderTagSort() {
        let items = [
            item("none.png"),
            item("blue.png", tags: [.blue]),
            item("red.png", tags: [.red]),
            item("redgreen.png", tags: [.red, .green]),
            item("gray.png", tags: [.gray]),
        ]
        #expect(BrowserSorter.sort(items, key: .finderTag, ascending: true, naturalSortMode: .windowsCompatible).map(\.name)
                == ["redgreen.png", "red.png", "blue.png", "gray.png", "none.png"])
        #expect(BrowserSorter.sort(items, key: .finderTag, ascending: false, naturalSortMode: .windowsCompatible).last?.name
                == "none.png")
    }

    @Test("Inside an archive only Name sort applies (Q11)")
    func archiveForcesName() {
        let items = [item("p10.png", size: 1), item("p2.png", size: 9)]
        let sorted = BrowserSorter.sort(items, key: .fileSize, ascending: false, naturalSortMode: .windowsCompatible, insideArchive: true)
        #expect(sorted.map(\.name) == ["p2.png", "p10.png"])
    }

    @Test("FR-011/SC-007: default natural sort mode stays windowsCompatible")
    func defaultSortModeRegression() {
        #expect(AppSettings.default.naturalSortMode == .windowsCompatible)
        #expect(AppSettings.default.browserSortKey == .name)
        #expect(AppSettings.default.browserSortAscending)
    }
}
