import Dispatch
import Foundation
import Synchronization
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `028` T013 (contract C2, FR-005–FR-009, R5).
@Suite("028 FileCommandExecutor (T013)")
struct FileCommandExecutorTests {
    private struct SampleError: Error, Equatable {}

    /// Thread-safe manual clock + instant sleep gate for deterministic timeout tests.
    private final class DeterministicClock: MonotonicClock, @unchecked Sendable {
        private let state = Mutex(ContinuousClock.now)

        func now() -> ContinuousClock.Instant {
            state.withLock { $0 }
        }

        func advance(by duration: Duration) {
            state.withLock { $0 = $0.advanced(by: duration) }
        }
    }

    /// Reusable latch backed by `DispatchSemaphore` for controlled blocking OS calls.
    private final class BlockingGate: Sendable {
        private let started = DispatchSemaphore(value: 0)
        private let release = DispatchSemaphore(value: 0)
        private let startedCount = Mutex(0)

        func enter() {
            startedCount.withLock { $0 += 1 }
            started.signal()
            release.wait()
        }

        func waitUntilStarted(count: Int, timeout: DispatchTimeInterval = .seconds(5)) -> Bool {
            for _ in 0..<count {
                if started.wait(timeout: .now() + timeout) != .success {
                    return false
                }
            }
            return true
        }

        func releaseAll(count: Int) {
            for _ in 0..<count {
                release.signal()
            }
        }

        var currentStartedCount: Int {
            startedCount.withLock { $0 }
        }
    }

    private func waitUntil(
        timeout: Duration = .seconds(5),
        pollInterval: Duration = .milliseconds(5),
        condition: @Sendable () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: pollInterval)
        }
        return condition()
    }

    @Test("Default limits and timeout match the contract")
    func defaultConstants() {
        #expect(FileCommandExecutor.maxStandingPerVolume == 8)
        #expect(FileCommandExecutor.maxStandingGlobal == 16)
        #expect(FileCommandExecutor.defaultTimeout == .seconds(30))
    }

    @Test("Returns operation value and releases standing slot on success")
    func returnsValueAndReleasesSlot() async throws {
        let executor = FileCommandExecutor()
        let value = try await executor.run(volumeKey: "vol-a") { 42 }
        #expect(value == 42)
        #expect(executor.standingCount(on: "vol-a") == 0)
        #expect(executor.totalStandingCount == 0)
    }

    @Test("Propagates thrown operation error and releases standing slot")
    func propagatesErrorAndReleasesSlot() async {
        let executor = FileCommandExecutor()
        await #expect(throws: SampleError.self) {
            try await executor.run(volumeKey: "vol-a") { () -> Int in
                throw SampleError()
            }
        }
        #expect(executor.standingCount(on: "vol-a") == 0)
        #expect(executor.totalStandingCount == 0)
    }

    @Test("Times out deterministically with injectable clock and sleep without real 30s wait")
    func deterministicTimeout() async throws {
        let clock = DeterministicClock()
        let recordedSleeps = Mutex<[Duration]>([])
        let gate = BlockingGate()

        let executor = FileCommandExecutor(
            clock: clock,
            sleep: { duration in
                recordedSleeps.withLock { $0.append(duration) }
                clock.advance(by: duration)
            }
        )

        let startedWall = ContinuousClock.now
        await #expect(throws: FileCommandError.timedOutUnverified) {
            try await executor.run(volumeKey: "silent-vol") { () -> Int in
                gate.enter()
                return 99
            }
        }
        let elapsedWall = startedWall.duration(to: .now)
        #expect(elapsedWall < .seconds(2))

        let sleeps = recordedSleeps.withLock { $0 }
        #expect(sleeps.first == .seconds(30))

        // Unreturned blocking OS call still holds its standing slot.
        #expect(gate.waitUntilStarted(count: 1))
        #expect(executor.standingCount(on: "silent-vol") == 1)
        #expect(executor.totalStandingCount == 1)

        // Once the late OS call finishes, the standing slot is released cleanly.
        gate.releaseAll(count: 1)
        #expect(await waitUntil { executor.totalStandingCount == 0 })
        #expect(executor.standingCount(on: "silent-vol") == 0)
    }

    @Test("Per-call timeout overrides the executor default")
    func perCallTimeoutOverride() async {
        let clock = DeterministicClock()
        let recordedSleeps = Mutex<[Duration]>([])
        let gate = BlockingGate()

        let executor = FileCommandExecutor(
            clock: clock,
            timeout: .seconds(30),
            sleep: { duration in
                recordedSleeps.withLock { $0.append(duration) }
                clock.advance(by: duration)
            }
        )

        await #expect(throws: FileCommandError.timedOutUnverified) {
            try await executor.run(volumeKey: "silent-vol", timeout: .seconds(2)) { () -> Void in
                gate.enter()
            }
        }
        #expect(recordedSleeps.withLock { $0.first } == .seconds(2))
        #expect(gate.waitUntilStarted(count: 1))
        gate.releaseAll(count: 1)
        #expect(await waitUntil { executor.totalStandingCount == 0 })
    }

    @Test("Rejects immediately with tooManyWaiting when a single volume hits 8 standing calls")
    func perVolumeLimitAndHealthyIsolation() async throws {
        let gate = BlockingGate()
        let executor = FileCommandExecutor(
            sleep: { _ in
                // Keep calls standing until released by the test.
                try await Task.sleep(for: .seconds(60))
            }
        )

        let tasks = (0..<FileCommandExecutor.maxStandingPerVolume).map { _ in
            Task {
                try await executor.run(volumeKey: "vol-a") { () -> Void in
                    gate.enter()
                }
            }
        }

        #expect(gate.waitUntilStarted(count: FileCommandExecutor.maxStandingPerVolume))
        #expect(executor.standingCount(on: "vol-a") == 8)
        #expect(executor.totalStandingCount == 8)

        // 9th call on saturated volume A fails immediately.
        await #expect(throws: FileCommandError.tooManyWaiting) {
            try await executor.run(volumeKey: "vol-a") { 1 }
        }

        // Healthy volume B still executes and returns immediately.
        let healthyResult = try await executor.run(volumeKey: "vol-b") { "ok" }
        #expect(healthyResult == "ok")
        #expect(executor.standingCount(on: "vol-b") == 0)

        gate.releaseAll(count: FileCommandExecutor.maxStandingPerVolume)
        for task in tasks {
            try await task.value
        }
        #expect(executor.standingCount(on: "vol-a") == 0)
        #expect(executor.totalStandingCount == 0)
    }

    @Test("Rejects immediately with tooManyWaiting when global standing count hits 16")
    func globalLimit() async throws {
        let gate = BlockingGate()
        let executor = FileCommandExecutor(
            sleep: { _ in
                try await Task.sleep(for: .seconds(60))
            }
        )

        var tasks: [Task<Void, Error>] = []
        for index in 0..<FileCommandExecutor.maxStandingGlobal {
            let volumeKey = index < 8 ? "vol-a" : "vol-b"
            tasks.append(Task {
                try await executor.run(volumeKey: volumeKey) { () -> Void in
                    gate.enter()
                }
            })
        }

        #expect(gate.waitUntilStarted(count: FileCommandExecutor.maxStandingGlobal))
        #expect(executor.standingCount(on: "vol-a") == 8)
        #expect(executor.standingCount(on: "vol-b") == 8)
        #expect(executor.totalStandingCount == 16)

        // 17th call even on a brand-new volume fails immediately.
        await #expect(throws: FileCommandError.tooManyWaiting) {
            try await executor.run(volumeKey: "vol-c") { 1 }
        }

        gate.releaseAll(count: FileCommandExecutor.maxStandingGlobal)
        for task in tasks {
            try await task.value
        }
        #expect(executor.totalStandingCount == 0)
    }

    @Test("Late completion of timed-out call releases slot so new calls succeed on that volume")
    func lateCompletionReleasesSlotAfterSaturation() async throws {
        let clock = DeterministicClock()
        let gate = BlockingGate()
        let failImmediately = Mutex(true)
        let executor = FileCommandExecutor(
            clock: clock,
            sleep: { duration in
                if failImmediately.withLock({ $0 }) {
                    clock.advance(by: duration)
                } else {
                    try await Task.sleep(for: .seconds(60))
                }
            }
        )

        // Saturate volume A with 8 timed-out blocking calls.
        for _ in 0..<FileCommandExecutor.maxStandingPerVolume {
            await #expect(throws: FileCommandError.timedOutUnverified) {
                try await executor.run(volumeKey: "vol-a") { () -> Void in
                    gate.enter()
                }
            }
        }
        #expect(gate.waitUntilStarted(count: FileCommandExecutor.maxStandingPerVolume))
        #expect(executor.standingCount(on: "vol-a") == 8)

        // Saturated volume rejects new calls while all 8 OS calls remain blocked.
        await #expect(throws: FileCommandError.tooManyWaiting) {
            try await executor.run(volumeKey: "vol-a") { 123 }
        }

        // Release 1 late OS call; one slot opens up and a new call succeeds.
        gate.releaseAll(count: 1)
        #expect(await waitUntil { executor.standingCount(on: "vol-a") == 7 })

        failImmediately.withLock { $0 = false }
        let recovered = try await executor.run(volumeKey: "vol-a") { "recovered" }
        #expect(recovered == "recovered")
        #expect(executor.standingCount(on: "vol-a") == 7)

        // Release the remaining 7 calls and confirm everything drains to zero.
        gate.releaseAll(count: 7)
        #expect(await waitUntil { executor.totalStandingCount == 0 })
        #expect(executor.standingCount(on: "vol-a") == 0)
    }
}
