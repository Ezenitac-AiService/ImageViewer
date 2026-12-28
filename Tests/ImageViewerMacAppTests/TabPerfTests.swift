import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T044 (SC-002, SC-003, FR-004, Constitution "Responsiveness at scale").
@Suite("019 Tab budgets (T044)", .serialized, .takesTurns)
@MainActor
struct TabPerfTests {
    /// The memory that macOS charges to this process, as Activity Monitor shows it.
    private func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    private func largeImage(_ url: URL) throws {
        let context = try #require(CGContext(data: nil, width: 6_000, height: 4_000, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 5_000, height: 3_000))
        let image = try #require(context.makeImage())
        let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [:]))
        try data.write(to: url)
    }

    @Test("Ten tabs on large images: a switch shows a picture within 200 ms, and they need at most 150 MB more than one")
    func switchAndMemory() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let transport = CountingDecodeTransport()
        let folders = try (0..<10).map { try GalleryFixtureBuilder.makeFolder("large\($0)", in: f.root) }
        for folder in folders { try largeImage(folder.appendingPathComponent("photo.jpg")) }
        func tab(_ folder: URL) async -> MacViewerModel {
            let model = MacViewerModel(context: f.context, isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { transport }), trashOperator: f.trash)
            await model.openFolderAndWait(url: folder, persistBookmark: false, acquireSecurityScope: false)
            _ = await waitUntil { model.currentSurface != nil }
            return model
        }
        var tabs = [await tab(folders[0])]
        try await Task.sleep(for: .milliseconds(300))
        let one = footprint()
        let onePicture = transport.livePictureBytes
        #expect(onePicture >= 6_000 * 4_000 * 4)
        for folder in folders.dropFirst() {
            tabs[tabs.count - 1].hideTab()
            tabs.append(await tab(folder))
        }
        var slowest = Duration.zero
        for _ in 0..<3 {
            for index in tabs.indices {
                let previous = tabs[(index + tabs.count - 1) % tabs.count]
                #expect(await waitUntil { previous.currentSurface != nil })
                previous.hideTab()
                #expect(await waitUntil { previous.whileHidden.preview != nil })
                let start = ContinuousClock.now
                tabs[index].showTab()
                while tabs[index].currentImage == nil, tabs[index].currentSurface == nil { try await Task.sleep(for: .milliseconds(1)) }
                slowest = max(slowest, start.duration(to: .now))
            }
        }
        let limit = PerfBudget.scaled(.milliseconds(200))
        PerfBudget.report("slowest switch between 10 tabs", slowest, limit: limit)
        #expect(slowest <= limit, "\(slowest)")
        #expect(await waitUntil { tabs[9].currentSurface != nil })
        #expect(tabs.dropLast().allSatisfy { $0.isTabHidden && $0.currentSurface == nil })
        // Counts the pictures of these tabs only. The footprint of the process also contains what other tests
        // use at the same time, so it is printed, and SC-003 is measured with it in the packaged app.
        func extra() -> Int {
            let previews = tabs.compactMap(\.whileHidden.preview).reduce(0) { $0 + $1.bytesPerRow * $1.height }
            return transport.livePictureBytes + previews - onePicture
        }
        let fits = await waitUntil { extra() <= 150_000_000 }
        PerfBudget.report("pictures of 10 tabs, more than of one", Double(extra()) / 1_000_000, limit: 150, unit: "MB")
        print("10 tabs: the process needs \((footprint() - one) / 1_000_000) MB more than with one")
        #expect(fits, "\(extra()) bytes")
    }

    @Test("Five hidden tabs with 10,000 selected items take a change, and one returns to its folder, without blocking")
    func tenThousandItems() async throws {
        let limit = PerfBudget.scaled(.milliseconds(100))
        let timings = try await BlockTimings.run(limit: limit) { timings in
            let tree = try SelectionFixtureBuilder.buildFlat(count: 10_000)
            defer { tree.cleanUp() }
            let context = ViewerAppContext(settingsStore: SettingsStore(fileURL: tree.root.appendingPathComponent("s.json")), locationAccess: .direct)
            let client = IsolatedDecoderClient(transportFactory: { InProcessArchiveTransport() })
            @MainActor func session() async -> MacViewerModel {
                let model = MacViewerModel(context: context, isolatedDecoderClient: client, trashOperator: FolderTrashOperator(trash: tree.trash))
                await model.openFolderAndWait(url: tree.folder, persistBookmark: false, acquireSecurityScope: false)
                model.viewMode = .browser
                return model
            }
            let front = await session()
            let hidden = await session()
            // Every further tab on the folder has the same work to do (SC-010).
            var others: [MacViewerModel] = []
            for _ in 0..<4 { others.append(await session()) }
            for tab in [hidden] + others {
                #expect(tab.selectAllBrowserItems())
                tab.hideTab()
            }
            await front.requestBatchTrash(front.browserItems)
            await timings.measure("change with 5 hidden tabs") { await front.confirmBatchTrash() }
            #expect(([hidden] + others).allSatisfy { $0.session.entries.isEmpty && $0.browserSelection.isEmpty })
            await front.undoAndWait()
            #expect(hidden.session.entries.isEmpty && hidden.isListStale)
            await timings.measure("return of a hidden tab") {
                hidden.showTab()
                _ = await waitUntil { !hidden.isCatchingUp }
            }
            #expect(hidden.session.entries.count == 10_000)
        }
        for (name, blocked) in timings.best { #expect(blocked <= limit, "\(name): \(blocked)") }
    }
}
