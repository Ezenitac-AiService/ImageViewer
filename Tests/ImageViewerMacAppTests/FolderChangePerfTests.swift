import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T021 (contract C4, FR-004): 10,000 items reach a second window within 1 s and never block
/// the main actor for more than 100 ms.
/// Nested so that it never runs beside the other main-actor measurements.
extension SelectionPerfTests {
@Suite("019 Folder change budget Perf (T021)", .serialized, .takesTurns)
@MainActor
struct FolderChangePerfTests {
    @Test("Removing half of 10,000 items, and listing them again")
    func budget() async throws {
        let tree = try SelectionFixtureBuilder.buildFlat(count: 10_000)
        defer { tree.cleanUp() }
        let context = ViewerAppContext(settingsStore: SettingsStore(fileURL: tree.root.appendingPathComponent("s.json")), locationAccess: .direct)
        let client = IsolatedDecoderClient(transportFactory: { InProcessArchiveTransport() })
        let model = MacViewerModel(context: context, isolatedDecoderClient: client)
        await model.openFolderAndWait(url: tree.folder, persistBookmark: false)
        #expect(model.session.entries.count == 10_000)
        let origin = MacViewerModel(context: context, isolatedDecoderClient: client)
        let half = tree.images.prefix(5_000)
        let moved = tree.root.appendingPathComponent("moved")
        try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: false)
        // Tests of other suites share this process and its main actor, and can only make a run look
        // slower. A budget that the code itself breaks is broken in every attempt.
        let limits = (block: PerfBudget.scaled(.milliseconds(100)), relist: PerfBudget.scaled(.seconds(1)))
        var best: (removal: Duration, relist: Duration, stall: Duration)?
        try await MainActorProbe.attempts { attempt in
            for url in half { try FileManager.default.moveItem(at: url, to: moved.appendingPathComponent(url.lastPathComponent)) }
            let removal = await MainActorProbe.longestBlock { origin.publishChange(removed: Array(half)) }
            #expect(model.session.entries.count == 5_000)

            for url in half { try FileManager.default.moveItem(at: moved.appendingPathComponent(url.lastPathComponent), to: url) }
            var relist = Duration.zero
            let stall = await MainActorProbe.longestBlock {
                let start = ContinuousClock.now
                origin.publishChange(added: Array(half))
                #expect(await waitUntil { model.session.entries.count == 10_000 })
                relist = start.duration(to: .now)
            }
            PerfBudget.report("main actor blocked, removal of 5,000 items", removal, limit: limits.block, attempt: attempt)
            PerfBudget.report("5,000 items listed again", relist, limit: limits.relist, attempt: attempt)
            PerfBudget.report("main actor blocked, 5,000 items listed again", stall, limit: limits.block, attempt: attempt)
            best = (min(best?.removal ?? removal, removal), min(best?.relist ?? relist, relist), min(best?.stall ?? stall, stall))
            return best.map { $0.removal <= limits.block && $0.stall <= limits.block && $0.relist <= limits.relist } ?? false
        }
        let measured = try #require(best)
        #expect(measured.removal <= limits.block)
        #expect(measured.relist <= limits.relist)
        #expect(measured.stall <= limits.block)
    }

    /// The best of up to three runs, see `budget()`.
    private func expectBlock(_ name: String, _ run: () async throws -> Duration) async rethrows {
        let limit = PerfBudget.scaled(.milliseconds(100))
        var best: Duration?
        try await MainActorProbe.attempts { attempt in
            let block = try await run()
            PerfBudget.report("main actor blocked, \(name)", block, limit: limit, attempt: attempt)
            best = min(best ?? block, block)
            return best.map { $0 <= limit } ?? false
        }
        #expect(try! #require(best) <= limit, "\(name)")
    }

    private func sessions(_ tree: SelectionFixtureBuilder.Tree, count: Int) async -> [MacViewerModel] {
        let context = ViewerAppContext(settingsStore: SettingsStore(fileURL: tree.root.appendingPathComponent("s.json")), locationAccess: .direct)
        let client = IsolatedDecoderClient(transportFactory: { InProcessArchiveTransport() })
        var models: [MacViewerModel] = []
        for _ in 0..<count {
            let model = MacViewerModel(context: context, isolatedDecoderClient: client)
            await model.openFolderAndWait(url: tree.folder, persistBookmark: false)
            model.viewMode = .browser
            models.append(model)
        }
        return models
    }

    @Test("Removing 10,000 selected items (T103)")
    func selection() async throws {
        let tree = try SelectionFixtureBuilder.buildFlat(count: 10_000)
        defer { tree.cleanUp() }
        let both = await sessions(tree, count: 2)
        let (model, origin) = (both[0], both[1])
        await expectBlock("removal of a selection") {
            await model.openFolderAndWait(url: tree.folder, persistBookmark: false)
            model.browserSelection.selectAll(model.session.entries.map(\.id))
            let block = await MainActorProbe.longestBlock { origin.publishChange(removed: tree.images) }
            #expect(model.browserSelection.isEmpty && model.session.entries.isEmpty)
            return block
        }
    }

    @Test("A change of 10,000 items reaches an open confirmation and an Undo step (T100)")
    func watches() async throws {
        let tree = try SelectionFixtureBuilder.buildFlat(count: 10_000)
        defer { tree.cleanUp() }
        let both = await sessions(tree, count: 2)
        let (model, origin) = (both[0], both[1])
        let entries = model.session.entries
        let records = entries.enumerated().map {
            UndoableActionRecord.move(entry: $1, originalIndex: $0, originalURL: tree.root.appendingPathComponent($1.id), movedURL: $1.url)
        }
        await expectBlock("change with a prompt and an Undo step") {
            await model.openFolderAndWait(url: tree.folder, persistBookmark: false)
            model.setUndoableAction(.batch(records))
            await model.requestBatchTrash(model.browserItems)
            #expect(model.batchTrashConfirmation?.count == 10_000 && model.promptFiles.areAllPresent && model.undoFiles.areAllPresent)
            let block = await MainActorProbe.longestBlock { origin.publishChange(removed: tree.images) }
            #expect(model.promptFiles.present.isEmpty && model.undoFiles.present.isEmpty)
            model.cancelBatchTrash()
            return block
        }
    }

    @Test("Changing the subfolder option with 3 windows on 10,000 files each (T097)")
    func subfolderOption() async throws {
        // A list holds at most 10,000 files, so the subfolder has the last one.
        let tree = try SelectionFixtureBuilder.buildFlat(count: 9_999)
        defer { tree.cleanUp() }
        let sub = try GalleryFixtureBuilder.makeFolder("sub", in: tree.folder)
        try GalleryFixtureBuilder.writeImage("inner.png", in: sub)
        let models = await sessions(tree, count: 3)
        for model in models { model.selectEntry(at: 5_000) }
        await expectBlock("subfolder option") {
            await MainActorProbe.longestBlock {
                for (on, count) in [(true, 10_000), (false, 9_999)] {
                    models[0].context.settings.update { $0.recursiveSubfoldersEnabled = on }
                    #expect(await waitUntil { models.allSatisfy { $0.relistTask == nil && $0.session.entries.count == count } })
                }
            }
        }
        for model in models { #expect(model.session.currentIndex == 5_000) }
    }

    @Test("The window's own batch and its Undo with 10,000 selected items (T104)")
    func ownBatch() async throws {
        let tree = try SelectionFixtureBuilder.buildFlat(count: 10_000)
        defer { tree.cleanUp() }
        let trash = FolderTrashOperator(trash: try GalleryFixtureBuilder.makeFolder("FakeTrash", in: tree.root))
        let context = ViewerAppContext(settingsStore: SettingsStore(fileURL: tree.root.appendingPathComponent("s.json")), locationAccess: .direct)
        let model = MacViewerModel(context: context, isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { InProcessArchiveTransport() }),
                                   trashOperator: trash)
        await model.openFolderAndWait(url: tree.folder, persistBookmark: false)
        model.viewMode = .browser
        await expectBlock("own batch with a selection") {
            model.browserSelection.selectAll(model.session.entries.map(\.id))
            model.browserSelectedID = "img00001.png"
            let items = model.browserItems
            let block = await MainActorProbe.longestBlock {
                await model.runBatchTrash(items)
                #expect(model.browserSelection.isEmpty && model.browserSelectedID == nil && model.session.entries.isEmpty)
                await model.undoAndWait()
            }
            #expect(model.session.entries.count == 10_000)
            return block
        }
    }

    @Test("Undo of 10,000 files moved into a listed subfolder (T106)")
    func undoFromSubfolder() async throws {
        let tree = try SelectionFixtureBuilder.buildFlat(count: 10_000)
        defer { tree.cleanUp() }
        let sub = try GalleryFixtureBuilder.makeFolder("sub", in: tree.folder)
        let model = await sessions(tree, count: 1)[0]
        model.context.settings.update { $0.recursiveSubfoldersEnabled = true }
        #expect(await waitUntil { model.relistTask == nil })
        await expectBlock("Undo from a listed subfolder") {
            await model.moveItems(model.browserItems, to: sub)
            #expect(await waitUntil { model.relistTask == nil && model.session.entries.count == 10_000 })
            #expect(model.session.entries.allSatisfy { $0.id.hasPrefix("sub/") })
            let block = await MainActorProbe.longestBlock {
                await model.undoAndWait()
                #expect(await waitUntil { model.relistTask == nil })
            }
            #expect(model.session.entries.count == 10_000 && !model.session.entries.contains { $0.id.hasPrefix("sub/") })
            return block
        }
    }

    @Test("The tag filter on 10,000 files, and a change of 5,000 of them (T109)")
    func tagFilter() async throws {
        let tree = try SelectionFixtureBuilder.buildFlat(count: 10_000)
        defer { tree.cleanUp() }
        let both = await sessions(tree, count: 2)
        let (model, origin) = (both[0], both[1])
        let ids = model.session.entries.map(\.id)
        await expectBlock("tag filter and a change") {
            await model.openFolderAndWait(url: tree.folder, persistBookmark: false)
            model.entryTags = Dictionary(uniqueKeysWithValues: ids.map { ($0, [FinderColorTag.red]) })
            model.foldedNameCache = [:]  // the first use counts
            let filter = await MainActorProbe.longestBlock {
                model.toggleTagFilter(.red)
                #expect(model.filteredEntries.count == 10_000)
            }
            let text = await MainActorProbe.longestBlock {
                model.filterText = "img"
                #expect(model.filteredEntries.count == 10_000)
            }
            model.filterText = ""
            let change = await MainActorProbe.longestBlock { origin.publishChange(removed: Array(tree.images.prefix(5_000))) }
            #expect(model.filteredEntries.count == 5_000 && model.entryTags.count == 5_000)
            model.clearTagFilter()
            return max(filter, text, change)
        }
    }
}
}
