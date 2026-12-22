import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `018` T047 perf budgets (in the MacApp test target because they use app-layer types).
@Suite("018 Show Info and New Folder from Selection perf (T047, SC-007, SC-008)", .serialized)
@MainActor
struct SelectionPerfTests {
    @Test("Show Info over 1,000 files completes in ≤ 1 s (SC-007)")
    func showInfo1000() async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot("iv-018-perf-info")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try GalleryFixtureBuilder.makeFolder("big", in: root)
        for i in 0..<1_000 { try Data(count: 64).write(to: folder.appendingPathComponent("f\(i).png")) }
        let items = (0..<1_000).map { SelectionInfoSummary.Item(name: "f\($0).png", kind: .image, fileSize: 64) }
        let start = ContinuousClock.now
        var summary = SelectionInfoSummary(items: items + [.init(name: "big", kind: .folder, fileSize: nil)], isInsideArchive: false)
        let result = try await FolderSizeCalculator.sum([folder], root: root)
        summary.updateFolderBytes(.complete(result.bytes))
        let elapsed = start.duration(to: .now)
        #expect(summary.totalBytes == 64_000 + result.bytes)
        #expect(elapsed <= PerfBudget.scaled(.seconds(1)), "Show Info: \(elapsed)")
    }

    @Test("New Folder from Selection with 500 files: no loss, one Undo restores all (SC-008)")
    func group500() async throws {
        let tree = try SelectionFixtureBuilder.build(imageCount: 500)
        defer { tree.cleanUp() }
        let trash = FolderTrashOperator(trash: tree.trash)
        let model = await SelectionTestModel.make(tree: tree, trash: trash)
        let items = model.browserItems.filter { $0.entry != nil }
        #expect(items.count == 500)
        for item in items { model.browserSelection.toggle(item.id) }
        model.requestNewFolderFromSelection(model.selectedBrowserItems)
        model.newFolderPrompt?.name = "All"
        let start = ContinuousClock.now
        let folder = try #require(await model.confirmNewFolder())
        let elapsed = start.duration(to: .now)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 500)
        model.undoLastAction()
        for url in tree.images { #expect(FileManager.default.fileExists(atPath: url.path)) }
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(elapsed <= PerfBudget.scaled(.seconds(5)), "group 500: \(elapsed)")
    }
}
