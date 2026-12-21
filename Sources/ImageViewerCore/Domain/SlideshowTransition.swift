import Foundation

/// Native CoreAnimation slideshow transition effects.
public enum SlideshowTransitionEffect: String, CaseIterable, Codable, Sendable {
    case none
    case crossfade
    case push
    case wipe
    case zoomFade
    case centerOpen
    case iris
    case random
}

/// Validated slideshow transition configuration (`0.2...2.0 s`, default `crossfade`, `0.6 s`).
public struct SlideshowTransitionSettings: Codable, Equatable, Sendable {
    public static let minDuration: Double = 0.2
    public static let maxDuration: Double = 2.0
    public static let defaultDuration: Double = 0.6

    public var effect: SlideshowTransitionEffect
    public var durationSeconds: Double

    public static let `default` = SlideshowTransitionSettings()

    public init(
        effect: SlideshowTransitionEffect = .crossfade,
        durationSeconds: Double = SlideshowTransitionSettings.defaultDuration
    ) {
        self.effect = effect
        if durationSeconds.isFinite {
            self.durationSeconds = min(max(durationSeconds, Self.minDuration), Self.maxDuration)
        } else {
            self.durationSeconds = Self.defaultDuration
        }
    }
}

/// Deterministic selector guaranteeing `.random` never repeats the immediately preceding effect.
public enum SlideshowTransitionSelector {
    private static let randomCandidates: [SlideshowTransitionEffect] = [
        .crossfade, .push, .wipe, .zoomFade, .centerOpen, .iris,
    ]

    public static func nextEffect(
        configured: SlideshowTransitionEffect,
        previous: SlideshowTransitionEffect?,
        seed: UInt64
    ) -> SlideshowTransitionEffect {
        guard configured == .random else { return configured }
        let pool = randomCandidates.filter { $0 != previous }
        guard !pool.isEmpty else { return .crossfade }
        let index = Int(seed % UInt64(pool.count))
        return pool[index]
    }
}
