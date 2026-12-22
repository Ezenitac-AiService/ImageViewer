import Foundation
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
