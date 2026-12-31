import ImageViewerCore
import SwiftUI

/// Hover/focus overlay transport bar for `.webm` playback (`022`, `C4`, `FR-014`).
///
/// Stays mounted with `opacity(isOverlayVisible ? 1 : 0)` during active playback phases
/// (`.readyPaused`, `.playing`, `.paused`, `.ended`) so keyboard users can always `Tab`-focus
/// controls. Removed from the hierarchy only during `.idle`, `.validating`, and `.failed`.
public struct WebMOverlayTransportBar: View {
    public let state: WebMPlaybackSessionState
    public let locale: AppLocale
    public let onTogglePlayPause: @MainActor () -> Void
    public let onSeek: @MainActor (Double) -> Void
    public let onScrubberFocusChanged: @MainActor (Bool) -> Void

    @FocusState private var isPlayButtonFocused: Bool
    @FocusState private var isScrubberFocused: Bool

    public init(
        state: WebMPlaybackSessionState,
        locale: AppLocale,
        onTogglePlayPause: @escaping @MainActor () -> Void,
        onSeek: @escaping @MainActor (Double) -> Void,
        onScrubberFocusChanged: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        self.state = state
        self.locale = locale
        self.onTogglePlayPause = onTogglePlayPause
        self.onSeek = onSeek
        self.onScrubberFocusChanged = onScrubberFocusChanged
    }

    /// Non-zero opacity when hidden so AppKit's key-view loop still includes transport controls under `-AppleKeyboardUIMode 3` (`022` PR 3, `Failure 6`).
    public static let hiddenOpacity: Double = 0.01

    public static func shouldMount(for phase: WebMPlaybackSessionState.Phase) -> Bool {
        switch phase {
        case .readyPaused, .playing, .paused, .ended:
            return true
        case .idle, .validating, .failed:
            return false
        }
    }

    private var effectiveVisible: Bool {
        state.isOverlayVisible || isPlayButtonFocused || isScrubberFocused
    }

    private func text(_ key: String) -> String {
        AppLanguage.text(key, in: locale)
    }

    public var body: some View {
        if Self.shouldMount(for: state.phase) {
            VStack(spacing: 6) {
                if state.showsNoCuesNotice {
                    Text(text("webm.notice.noSeekIndex"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 12) {
                    Button(action: onTogglePlayPause) {
                        Image(systemName: state.phase == .playing ? "pause.fill" : "play.fill")
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.borderless)
                    .focusable(true)
                    .focused($isPlayButtonFocused)
                    .accessibilityLabel(text(state.phase == .playing ? "webm.transport.pause" : "webm.transport.play"))

                    Text(ContainerScanCoordinator.durationText(state.currentTimeSeconds))
                        .font(.system(.caption, design: .monospaced))
                        .accessibilityLabel("\(text("webm.transport.elapsed")) \(ContainerScanCoordinator.durationText(state.currentTimeSeconds))")

                    if let duration = state.durationSeconds, duration > 0 {
                        Slider(
                            value: Binding(
                                get: { min(max(0, state.currentTimeSeconds), duration) },
                                set: { onSeek($0) }
                            ),
                            in: 0...duration
                        )
                        .disabled(!state.isSeekable)
                        .focused($isScrubberFocused)
                        .onChange(of: isScrubberFocused) { _, focused in
                            onScrubberFocusChanged(focused)
                        }
                        .onDisappear {
                            onScrubberFocusChanged(false)
                        }
                        .accessibilityLabel(text("webm.transport.timeline"))

                        Text(ContainerScanCoordinator.durationText(duration))
                            .font(.system(.caption, design: .monospaced))
                    }

                    if state.hasAudioTrack {
                        Image(systemName: "speaker.slash.fill")
                            .foregroundStyle(.secondary)
                            .help(text("webm.transport.mutedNoAudio"))
                            .accessibilityLabel(text("webm.transport.mutedNoAudio"))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            .frame(maxWidth: 560)
            .opacity(effectiveVisible ? 1 : Self.hiddenOpacity)
            .allowsHitTesting(effectiveVisible)
            .animation(.easeInOut(duration: 0.15), value: effectiveVisible)
        }
    }
}

/// Fail-closed localized error notice view for unsupported or invalid `.webm` files (`022`, `C4`, `SC-006`).
public struct WebMErrorNoticeView: View {
    public let failure: WebMPlaybackFailure
    public let locale: AppLocale

    public init(failure: WebMPlaybackFailure, locale: AppLocale) {
        self.failure = failure
        self.locale = locale
    }

    public var body: some View {
        let message = WebMPlayerController.errorMessage(for: failure, locale: locale)
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(message)
                .font(.body)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440)
        }
        .padding(20)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(message)
    }
}
