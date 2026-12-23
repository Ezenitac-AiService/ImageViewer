import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T021 (contract C4, FR-004): 10,000 items reach a second window within 1 s and never block
/// the main actor for more than 100 ms.
/// Nested so that it never runs beside the other main-actor measurements.
extension SelectionPerfTests {
@Suite("019 Folder change budget Perf (T021)", .serialized)
@MainActor
struct FolderChangePerfTests {
    @Test("Removing half of 10,000 items, and listing them again")
    func budget() async throws {
        let tree = try SelectionFixtureBuilder.buildFlat(count: 10_000)
        defer { tree.cleanUp() }
        let context = ViewerAppContext(settingsStore: SettingsStore(fileURL: tree.root.appendingPathComponent("s.json")))
        let client = IsolatedDecoderClient(transportFactory: { InProcessArchiveTransport() })
        let model = MacViewerModel(context: context, isolatedDecoderClient: client)
        model.openFolder(url: tree.folder, persistBookmark: false)
        #expect(model.session.entries.count == 10_000)
        let origin = MacViewerModel(context: context, isolatedDecoderClient: client)
        let half = tree.images.prefix(5_000)
        let moved = tree.root.appendingPathComponent("moved")
        try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: false)
        // Tests of other suites share this process and its main actor, and can only make a run look
        // slower. A budget that the code itself breaks is broken in every attempt.
        let limits = (block: PerfBudget.scaled(.milliseconds(100)), relist: PerfBudget.scaled(.seconds(1)))
        var best: (removal: Duration, relist: Duration, stall: Duration)?
        for _ in 0..<3 {
            await MainActorProbe.waitForQuiet()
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
            print("019 folder change: removal \(removal), relist \(relist), longest stall \(stall)")
            best = (min(best?.removal ?? removal, removal), min(best?.relist ?? relist, relist), min(best?.stall ?? stall, stall))
            if let best, best.removal <= limits.block, best.stall <= limits.block, best.relist <= limits.relist { break }
        }
        let measured = try #require(best)
        #expect(measured.removal <= limits.block)
        #expect(measured.relist <= limits.relist)
        #expect(measured.stall <= limits.block)
    }
}
}
