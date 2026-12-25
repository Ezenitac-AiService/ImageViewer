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
            for _ in 1..<count { f.coordinator.openBackgroundTab(flow.place(f.files.nested)) }
        }
        f.coordinator.saveWindows()
        let list = try flow.savedList(f)
        func firstImage(_ start: (WindowCoordinator) -> Void) async -> Duration {
            let next = flow.nextRun(f)
            defer { flow.close(next) }
            let began = ContinuousClock.now
            start(next)
            #expect(await waitUntil { next.front.model?.currentSurface != nil })
            return ContinuousClock.now - began
        }
        let limit = PerfBudget.scaled(.milliseconds(500))
        var best = Duration.seconds(60)
        for attempt in 1...3 where best > limit {
            try f.files.context.savedWindows?.erase()
            let plain = await firstImage { $0.open([f.files.b]) }
            try f.files.context.savedWindows?.save(list)
            let restored = await firstImage { $0.finishLaunching() }
            best = min(best, restored - plain)
            PerfBudget.report("restoring 20 tabs delays the first image", restored - plain, limit: limit, attempt: attempt)
        }
        #expect(best <= limit)
    }
}
