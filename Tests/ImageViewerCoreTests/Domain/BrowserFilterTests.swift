import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 BrowserFilter (T007)")
struct BrowserFilterTests {
    private let items: [BrowserItem] = [
        BrowserItem(id: "Café", kind: .folder, name: "Café", url: URL(fileURLWithPath: "/Café")),
        BrowserItem(id: "beach.cbz", kind: .archive(.cbz), name: "beach.cbz", url: URL(fileURLWithPath: "/beach.cbz")),
        BrowserItem(id: "Beach1.png", kind: .image, name: "Beach1.png", url: URL(fileURLWithPath: "/Beach1.png"), tags: [.red]),
        BrowserItem(id: "beach2.mp4", kind: .video, name: "beach2.mp4", url: URL(fileURLWithPath: "/beach2.mp4")),
        BrowserItem(id: "city.png", kind: .image, name: "city.png", url: URL(fileURLWithPath: "/city.png"), tags: [.blue]),
    ]

    @Test("Inactive filter returns every item in order")
    func inactivePassThrough() {
        #expect(BrowserFilter().apply(items).map(\.id) == items.map(\.id))
        #expect(!BrowserFilter().isActive)
    }

    @Test("Text matches case-, diacritic- and width-insensitively")
    func foldedText() {
        #expect(BrowserFilter(text: "CAFE").apply(items).map(\.id) == ["Café"])
        #expect(BrowserFilter(text: "ＢＥＡＣＨ").apply(items).map(\.id) == ["beach.cbz", "Beach1.png", "beach2.mp4"])
    }

    @Test("Tag and kind filters apply to media only; containers match by name (Q20)")
    func mediaOnlyPredicates() {
        let tagOnly = BrowserFilter(tags: TagFilterState(selectedColors: [.red]))
        #expect(tagOnly.apply(items).map(\.id) == ["Café", "beach.cbz", "Beach1.png"])
        let videos = BrowserFilter(text: "beach", kind: .videos)
        #expect(videos.apply(items).map(\.id) == ["beach.cbz", "beach2.mp4"])
        let images = BrowserFilter(kind: .images)
        #expect(images.apply(items).map(\.id) == ["Café", "beach.cbz", "Beach1.png", "city.png"])
    }

    @Test("Untagged filter keeps media without tags")
    func untagged() {
        let filter = BrowserFilter(tags: TagFilterState(includeUntagged: true))
        #expect(filter.apply(items).filter { !$0.kind.isContainer }.map(\.id) == ["beach2.mp4"])
    }
}
