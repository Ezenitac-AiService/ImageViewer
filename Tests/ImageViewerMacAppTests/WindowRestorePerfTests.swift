import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T043 (SC-004a), the time limit of `WindowRestoreTests`.
@Suite("019 Restoring windows and tabs, time limit (T043)", .serialized, .takesTurns)
@MainActor
struct WindowRestorePerfTests {
    private let flow = WindowRestoreTests()

    @Test("Restoring 3 windows with 20 tabs delays the first image by at most 500 ms")
    func budget() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        for count in [7, 7, 6] {
            f.coordinator.open([f.files.b])
            await flow.waitOpened(f.coordinator)
            #expect(await f.shown())
            for _ in 1..<count { f.coordinator.openBackgroundTab(flow.place(f.files.nested)) }
        }
        f.coordinator.saveWindows()
        let list = try flow.savedList(f)
        func firstImage(_ next: WindowCoordinator, _ start: (WindowCoordinator) -> Void) async -> Duration {
            let began = ContinuousClock.now
            start(next)
            #expect(await waitUntil { next.front.model?.currentSurface != nil })
            return ContinuousClock.now - began
        }
        let (limit, blockLimit) = (PerfBudget.scaled(.milliseconds(500)), PerfBudget.scaled(.milliseconds(100)))
        var best = Duration.seconds(60)
        var bestBlock = Duration.seconds(60)
        for attempt in 1...3 where best > limit || bestBlock > blockLimit {
            try f.files.context.savedWindows?.erase()
            let plainRun = flow.nextRun(f)
            let plain = await firstImage(plainRun) { $0.open([f.files.b]) }
            flow.close(plainRun)
            try f.files.context.savedWindows?.save(list)
            let next = flow.nextRun(f)
            defer { flow.close(next) }
            var restored = Duration.seconds(60)
            let block = await MainActorProbe.longestBlock {
                restored = await firstImage(next) { $0.finishLaunching() }
                #expect(await waitUntil(timeout: .seconds(5)) { next.controllers.count == 20 })
            }
            best = min(best, restored - plain)
            bestBlock = min(bestBlock, block)
            PerfBudget.report("restoring 20 tabs delays the first image", restored - plain, limit: limit, attempt: attempt)
            PerfBudget.report("main actor blocked during restore and deferred tab creation", block, limit: blockLimit, attempt: attempt)
        }
        #expect(best <= limit)
        #expect(bestBlock <= blockLimit)
    }

    @Test("39 of 40 locations that never answer delay the first image by at most 500 ms, and the controls respond (T114)")
    func silentLocations() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update { $0.restoreWindowsAndTabs = true }
        // The front tab of the front window is silent as well; only that of the other window answers.
        f.coordinator.open([f.files.b])
        await flow.waitOpened(f.coordinator)
        #expect(await f.shown())
        for _ in 1..<20 { f.coordinator.openBackgroundTab(flow.place(f.files.nested)) }
        f.coordinator.open([f.files.a])
        await flow.waitOpened(f.coordinator)
        #expect(await f.shown())
        for _ in 1..<20 { f.coordinator.openBackgroundTab(flow.place(f.files.nested)) }
        f.coordinator.saveWindows()
        let list = try flow.savedList(f)
        #expect(list.tabCount == 40)
        func firstImage(_ next: WindowCoordinator, _ start: (WindowCoordinator) -> Void) async -> Duration {
            let began = ContinuousClock.now
            start(next)
            #expect(await waitUntil { next.sessions.contains { $0.currentSurface != nil } })
            return ContinuousClock.now - began
        }
        let (limit, blockLimit) = (PerfBudget.scaled(.milliseconds(500)), PerfBudget.scaled(.milliseconds(100)))
        var isMet = false
        for attempt in 1...3 where !isMet {
            try f.files.context.savedWindows?.erase()
            let plainRun = flow.nextRun(f)
            let plain = await firstImage(plainRun) { $0.open([f.files.b]) }
            flow.close(plainRun)
            try f.files.context.savedWindows?.save(list)
            let volume = SilentVolume(["A", "nested"])
            defer { volume.answer() }
            let next = flow.nextRun(f, locations: volume.access)
            defer { flow.close(next) }
            let delay = await firstImage(next) { $0.finishLaunching() } - plain
            #expect(await waitUntil { next.restoring == nil && next.pendingDeferredTabs == nil } && next.controllers.count == 40)
            let block = await MainActorProbe.longestBlock { try? await Task.sleep(for: .milliseconds(500)) }
            PerfBudget.report("39 silent locations delay the first image", delay, limit: limit, attempt: attempt)
            PerfBudget.report("main actor blocked beside 39 silent locations", block, limit: blockLimit, attempt: attempt)
            isMet = delay <= limit && block <= blockLimit
        }
        #expect(isMet)
    }
}
