import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `018` T047 perf budgets (in the MacApp test target because they use app-layer types).
@Suite("018 Show Info and New Folder from Selection perf (T047, SC-007, SC-008)", .serialized, .takesTurns)
@MainActor
struct SelectionPerfTests {
    @Test("Show Info over 1,000 files completes in ≤ 1 s (SC-007)")
    func showInfo1000() async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot("iv-018-perf-info")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try GalleryFixtureBuilder.makeFolder("big", in: root)
        for i in 0..<1_000 { try Data(count: 64).write(to: folder.appendingPathComponent("f\(i).png")) }
        let items = (0..<1_000).map { SelectionInfoSummary.Item(name: "f\($0).png", kind: .image, fileSize: 64) }
        // Timed inside one background task: the suites share a process, so a hop back to the main actor
        // would also time whatever other tests are doing there.
        let (summary, result, elapsed) = try await Task.detached {
            let start = ContinuousClock.now
            var summary = SelectionInfoSummary(items: items + [.init(name: "big", kind: .folder, fileSize: nil)], isInsideArchive: false)
            let result = try FolderSizeCalculator.sumSync([folder], root: root)
            summary.updateFolderBytes(.complete(result.bytes))
            return (summary, result, start.duration(to: .now))
        }.value
        let limit = PerfBudget.scaled(.seconds(1))
        PerfBudget.report("Show Info of 1,000 files", elapsed, limit: limit)
        #expect(try await FolderSizeCalculator.sum([folder], root: root) == result)
        #expect(summary.totalBytes == 64_000 + result.bytes)
        #expect(elapsed <= limit, "Show Info: \(elapsed)")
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
        let limit = PerfBudget.scaled(.seconds(5))
        PerfBudget.report("New Folder from 500 files", elapsed, limit: limit)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 500)
        await model.undoAndWait()
        for url in tree.images { #expect(FileManager.default.fileExists(atPath: url.path)) }
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(elapsed <= limit, "group 500: \(elapsed)")
    }

    @Test("Range selection and batch lookup over 10,000 items stay within 100 ms each (T080)")
    func tenThousandItems() throws {
        let root = try GalleryFixtureBuilder.makeTempRoot("iv-018-perf-10k")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: root.appendingPathComponent("s.json")))
        let entries = (0..<10_000).map { i in
            ImageEntry(id: "Vacation/IMG_\(i).jpeg", url: root.appendingPathComponent("IMG_\(i).jpeg"), detectedFormat: nil, fileSizeBytes: 1)
        }
        model.session = ViewerSession(accessMode: .folder(rootURL: root, bookmarkState: .none), entries: entries, currentIndex: 0)
        let items = entries.map { BrowserItem(id: $0.id, kind: .image, name: $0.id, url: $0.url, entry: $0) }
        let order = entries.map(\.id)

        var selection = BrowserSelection()
        selection.toggle(order[0])
        var start = ContinuousClock.now
        selection.extend(to: order[9_999], in: order)
        selection.extend(to: order[9_998], in: order)
        let extend = start.duration(to: .now) / 2
        let limit = PerfBudget.scaled(.milliseconds(100))
        PerfBudget.report("range selection of 10,000 items", extend, limit: limit)
        #expect(selection.count == 10_000)
        #expect(extend <= limit, "extend: \(extend)")

        start = ContinuousClock.now
        let found = model.mediaEntries(items)
        let lookup = start.duration(to: .now)
        PerfBudget.report("lookup of 10,000 items", lookup, limit: limit)
        #expect(found.count == 10_000)
        #expect(found.last?.index == 9_999)
        #expect(lookup <= limit, "lookup: \(lookup)")
    }

    // MARK: T081, T095 — 10,000 selected items never block the main actor for more than 100 ms

    private static let scale = 10_000

    private func scaleModel(_ tree: SelectionFixtureBuilder.Tree, clipboard: ClipboardAndFinderPresenting? = nil) async throws -> (MacViewerModel, [BrowserItem]) {
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash), clipboard: clipboard)
        #expect(model.selectAllBrowserItems())
        let items = model.selectedBrowserItems
        try #require(items.count == Self.scale)
        return (model, items)
    }

    /// Every check inside runs in each attempt; only the timing is the best of up to three.
    private func expectResponsive(_ scenario: @MainActor (BlockTimings) async throws -> Void) async throws {
        let limit = PerfBudget.scaled(.milliseconds(100))
        for (name, blocked) in try await BlockTimings.run(limit: limit, scenario).best {
            #expect(blocked <= limit, "\(name): \(blocked)")
        }
    }

    @Test("One stall of the machine does not break a budget, a block in every attempt does")
    func timingsOfAttempts() async throws {
        PerfBudget.reportNothing("checks the measuring itself")
        let limit = Duration.milliseconds(40)
        func hold(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }
        let once = try await BlockTimings.run(limit: limit, reports: false) { timings in
            await timings.measure("one stall") { hold(timings.attempts == 1 ? 0.12 : 0) }
        }
        #expect(once.attempts > 1)
        let always = try await BlockTimings.run(limit: limit, reports: false) { timings in
            await timings.measure("slow") { hold(0.12) }
            await timings.measure("fast") {}
        }
        #expect(always.attempts == 3)
        #expect(try #require(always.best["slow"]) > limit)
    }

    @Test("A slow attempt beside other busy tests does not count, and one in a quiet process does")
    func attemptsBesideOtherTests() async throws {
        PerfBudget.reportNothing("checks the measuring itself")
        func hold() { Thread.sleep(forTimeInterval: 0.06) }
        var numbers: [Int] = []
        await MainActorProbe.attempts { number in
            numbers.append(number)
            if numbers.count == 1 {
                // Another test starts now, and holds the main actor for 60 ms again and again.
                let end = ContinuousClock.now + .seconds(2)
                Task { @MainActor in while .now < end { hold(); try? await Task.sleep(for: .milliseconds(20)) } }
            }
            return false
        }
        // The suites beside this one can cause more attempts that do not count.
        #expect(numbers.starts(with: [1, 1]) && numbers.last == 3 && Set(numbers) == [1, 2, 3], "\(numbers)")
    }

    @Test("10,000 items: batch Trash, Undo, and color tags keep the main actor free (T081, T095)")
    func scaleTrashUndoTags() async throws {
        try await expectResponsive { timings in
            let tree = try SelectionFixtureBuilder.buildFlat(count: Self.scale)
            defer { tree.cleanUp() }
            let (model, items) = try await scaleModel(tree)
            await timings.measure("tags") { await model.tagAndWait(.green, items) }
            #expect(model.entryTags.count == Self.scale)
            await timings.measure("group validation") { #expect(model.groupValidation(for: items) == .ok) }
            await model.requestBatchTrash(items)
            await timings.measure("trash") { await model.confirmBatchTrash() }
            #expect(model.session.entries.isEmpty)
            await timings.measure("undo") { await model.undoAndWait() }
            #expect(model.session.entries.map(\.url.lastPathComponent) == tree.images.map(\.lastPathComponent))
            #expect(model.fileActionMessage == nil)
        }
    }

    @Test("10,000 items: batch Move keeps the main actor free (T095)")
    func scaleMove() async throws {
        try await expectResponsive { timings in
            let tree = try SelectionFixtureBuilder.buildFlat(count: Self.scale)
            defer { tree.cleanUp() }
            let destination = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
            let (model, items) = try await scaleModel(tree)
            await timings.measure("move") { await model.moveItems(items, to: destination) }
            #expect(model.session.entries.isEmpty)
            #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).count == Self.scale)
        }
    }

    @Test("10,000 items: batch Copy keeps the main actor free (T095)")
    func scaleCopy() async throws {
        try await expectResponsive { timings in
            let tree = try SelectionFixtureBuilder.buildFlat(count: Self.scale)
            defer { tree.cleanUp() }
            let destination = try GalleryFixtureBuilder.makeFolder("dest", in: tree.root)
            let (model, items) = try await scaleModel(tree)
            await timings.measure("copy") { await model.copyItems(items, to: destination) }
            #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).count == Self.scale)
        }
    }

    @Test("10,000 items: New Folder from Selection and its Undo keep the main actor free (T095)")
    func scaleNewFolder() async throws {
        try await expectResponsive { timings in
            let tree = try SelectionFixtureBuilder.buildFlat(count: Self.scale)
            defer { tree.cleanUp() }
            let (model, items) = try await scaleModel(tree)
            await timings.measure("new folder prompt") { model.requestNewFolderFromSelection(items) }
            try #require(model.newFolderPrompt != nil)
            var folder: URL?
            await timings.measure("new folder") { folder = await model.confirmNewFolder() }
            #expect(try FileManager.default.contentsOfDirectory(atPath: #require(folder).path).count == Self.scale)
            await timings.measure("new folder undo") { await model.undoAndWait() }
            #expect(model.session.entries.count == Self.scale)
            #expect(!FileManager.default.fileExists(atPath: try #require(folder).path))
        }
    }

    @Test("10,000 items: Copy File keeps the main actor free (T100)")
    func scaleCopyFile() async throws {
        try await expectResponsive { timings in
            // A private pasteboard: the user's clipboard is never touched.
            let name = NSPasteboard.Name("iv-test-\(UUID().uuidString)")
            defer { NSPasteboard(name: name).releaseGlobally() }
            let presenter = SystemClipboardAndFinderPresenter(pasteboardName: name)
            let urls = (0..<Self.scale).map { URL(fileURLWithPath: "/tmp/iv-none/img\($0).png") }
            var copied = false
            await timings.measure("copy file") { copied = await presenter.copyFileReferences(urls: urls) }
            #expect(copied)
            let items = try #require(NSPasteboard(name: name).pasteboardItems)
            #expect(items.count == Self.scale)
            #expect(items.last?.string(forType: .fileURL) == urls.last?.absoluteString)
        }
    }

    @Test("Copies that overlap leave exactly the newest one on the clipboard (T111)")
    func overlappingCopies() async throws {
        try await expectResponsive { timings in
            let image = try #require(CGContext(
                data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.makeImage())
            let many = (0..<Self.scale).map { URL(fileURLWithPath: "/tmp/iv-none/old\($0).png") }
            let few = (0..<10).map { URL(fileURLWithPath: "/tmp/iv-none/new\($0).png") }
            for delay in [0, 20, 100] {
                for copiesImage in [false, true] {
                    let name = NSPasteboard.Name("iv-test-\(UUID().uuidString)")
                    defer { NSPasteboard(name: name).releaseGlobally() }
                    let presenter = SystemClipboardAndFinderPresenter(pasteboardName: name)
                    var results: [Bool] = []
                    await timings.measure("overlapping copies, \(copiesImage ? "image" : "files") after \(delay) ms") {
                        let first = Task { await presenter.copyFileReferences(urls: many) }
                        try? await Task.sleep(for: .milliseconds(delay))
                        await Task.yield()
                        results.append(copiesImage ? await presenter.copyImage(image) : await presenter.copyFileReferences(urls: few))
                        results.append(await first.value)
                    }
                    #expect(results == [true, true])
                    let items = NSPasteboard(name: name).pasteboardItems ?? []
                    if copiesImage {
                        #expect(items.count == 1)
                        #expect(items.first?.types.contains(.png) == true)
                    } else {
                        #expect(items.map { $0.string(forType: .fileURL) } == few.map(\.absoluteString))
                    }
                }
            }
        }
    }

    @Test("10,000 items: Show Info, Reveal, and menu enablement keep the main actor free (T095)")
    func scaleInfoRevealMenus() async throws {
        try await expectResponsive { timings in
            let tree = try SelectionFixtureBuilder.buildFlat(count: Self.scale)
            defer { tree.cleanUp() }
            let finder = RevealRecorder()
            let (model, items) = try await scaleModel(tree, clipboard: finder)
            await timings.measure("show info") { model.showInfo(for: items) }
            #expect(model.selectionInfo?.count == Self.scale)
            await timings.measure("reveal") { model.revealItems(items) }
            #expect(finder.reveals.map(\.count) == [Self.scale])
            await timings.measure("menus") { for command in FileCommand.allCases { _ = model.canPerform(command) } }
            await timings.measure("menu trash") { await model.perform(.trash) }
            #expect(model.batchTrashConfirmation?.count == Self.scale)
        }
    }
}
