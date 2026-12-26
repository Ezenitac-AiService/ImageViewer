import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// Measures how long the main actor is blocked while `body` runs: the largest gap between two
/// wake-ups of a 1 ms heartbeat (`018` T081/T095, Constitution: Responsiveness at scale).
@MainActor
enum MainActorProbe {
    private final class Beat {
        var last = ContinuousClock.now
        var longest: Duration = .zero
        func tick() {
            let now = ContinuousClock.now
            longest = max(longest, last.duration(to: now))
            last = now
        }
    }

    static func longestBlock(during body: @MainActor () async throws -> Void) async rethrows -> Duration {
        let beat = Beat()
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                beat.tick()
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
        // Let the heartbeat start before measuring.
        try? await Task.sleep(for: .milliseconds(20))
        beat.last = .now
        beat.longest = .zero
        defer { heartbeat.cancel() }
        try await body()
        beat.tick()
        return beat.longest
    }

    /// Waits until tests of other suites leave the main actor alone, so that a measurement shows the
    /// app's own work. Gives up after `limit`; the measurement then runs anyway.
    static func waitForQuiet(limit: Duration = .seconds(45)) async {
        let end = ContinuousClock.now + limit
        while .now < end { if await isQuiet() { return } }
    }

    static func isQuiet() async -> Bool {
        await longestBlock { try? await Task.sleep(for: .milliseconds(500)) } < .milliseconds(15)
    }

    /// Calls `attempt` with its number until it is within its limits, three times at most. An attempt that is
    /// too slow while tests of other suites still keep the main actor busy says nothing about the app, so it does
    /// not count. Code that is too slow by itself is so in a quiet process as well, and fails after three attempts.
    static func attempts(giveUpAfter limit: Duration = .seconds(300), _ attempt: @MainActor (Int) async throws -> Bool) async rethrows {
        let end = ContinuousClock.now + limit
        var number = 1
        while number <= 3 {
            await waitForQuiet()
            if try await attempt(number) { return }
            if .now < end, await !isQuiet() {
                print("TIMING attempt \(number) does not count: other tests are running")
            } else {
                number += 1
            }
        }
    }
}

/// Lets the timing suites take turns. Swift Testing runs suites side by side in one process, and `.serialized`
/// only orders the tests of one suite. Without this, a measurement also contains the 10,000 files that
/// another timing test prepares on the main actor.
struct TimingTurn: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    /// Swift Testing can apply the trait of a suite more than once to the same test.
    @TaskLocal private static var isMine = false
    @MainActor private static var isTaken = false
    @MainActor private static var waiting: [CheckedContinuation<Void, Never>] = []

    @MainActor private static func take() async {
        guard isTaken else { isTaken = true; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    @MainActor private static func pass() {
        if waiting.isEmpty { isTaken = false } else { waiting.removeFirst().resume() }
    }

    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        guard testCase != nil, !Self.isMine else { return try await function() }
        await Self.take()
        do { try await Self.$isMine.withValue(true) { try await function() } } catch {
            await Self.pass()
            throw error
        }
        await Self.pass()
    }
}

extension Trait where Self == TimingTurn {
    static var takesTurns: TimingTurn { TimingTurn() }
}

/// The shortest of up to three measurements for each name. A shared machine can stall for a moment and only
/// make a run look slower; a limit that the code itself breaks is broken every time.
@MainActor
final class BlockTimings {
    private(set) var best: [String: Duration] = [:]
    private(set) var attempts = 0
    private let limit: Duration
    private let reports: Bool

    private init(limit: Duration, reports: Bool) { (self.limit, self.reports) = (limit, reports) }

    /// Every name must be used once per attempt, otherwise the slower of its values would be lost.
    func measure(_ name: String, _ body: @MainActor () async throws -> Void) async rethrows {
        let blocked = try await MainActorProbe.longestBlock(during: body)
        if reports { PerfBudget.report("main actor blocked, 10,000 items: \(name)", blocked, limit: limit, attempt: attempts) }
        best[name] = min(best[name] ?? blocked, blocked)
    }

    /// Runs the whole scenario, with new files, until every name is within `limit`, at most three times.
    static func run(limit: Duration, reports: Bool = true, _ scenario: @MainActor (BlockTimings) async throws -> Void) async throws -> BlockTimings {
        let timings = BlockTimings(limit: limit, reports: reports)
        try await MainActorProbe.attempts { number in
            timings.attempts = number
            try await scenario(timings)
            return timings.best.values.allSatisfy { $0 <= limit }
        }
        return timings
    }
}

@MainActor
extension MacViewerModel {
    /// The shown message, except the ones the test transport causes: it cannot decode pixels, so a
    /// decoder message can arrive at any time after an image becomes current.
    var fileActionMessage: String? {
        let decoder = [ViewerError.helperUnavailable, .helperCrashed, .helperTimedOut]
            .map { LocalizedStrings.message(for: $0, locale: settings.locale) }
        return diagnosticMessage.flatMap { decoder.contains($0) ? nil : $0 }
    }

    /// Presses `⌘Z` and waits until the Undo (which may run off the main actor) has finished.
    func undoAndWait() async {
        undoLastAction()
        _ = await waitUntil(timeout: .seconds(120)) { !self.batchRunner.isRunning }
    }

    /// Toggles a tag and waits until every file has been written.
    func tagAndWait(_ color: FinderColorTag, _ items: [BrowserItem]) async {
        toggleColorTag(color, forItems: items)
        _ = await waitUntil(timeout: .seconds(120)) { !self.batchRunner.isRunning }
    }
}
