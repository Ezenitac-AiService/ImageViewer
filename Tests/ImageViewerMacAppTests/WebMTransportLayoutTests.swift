import AppKit
import ImageViewerCore
import SwiftUI
import Testing
@testable import ImageViewerMacApp

@Suite("022 WebM transport bar and error notice layout bounds & localization tests (SC-006)")
struct WebMTransportLayoutTests {
    @Test("WebMOverlayTransportBar mounts only during active playback phases")
    func mountingRules() {
        #expect(!WebMOverlayTransportBar.shouldMount(for: .idle))
        #expect(!WebMOverlayTransportBar.shouldMount(for: .validating))
        #expect(!WebMOverlayTransportBar.shouldMount(for: .failed(.invalidContainer)))
        #expect(WebMOverlayTransportBar.shouldMount(for: .readyPaused))
        #expect(WebMOverlayTransportBar.shouldMount(for: .playing))
        #expect(WebMOverlayTransportBar.shouldMount(for: .paused))
        #expect(WebMOverlayTransportBar.shouldMount(for: .ended))
    }

    @Test("WebMOverlayTransportBar lays out cleanly in ko and en across seekable, no-Cues, no-Duration, and hasAudio states")
    @MainActor
    func transportBarLayouts() {
        let states: [WebMPlaybackSessionState] = [
            WebMPlaybackSessionState(phase: .playing, currentTimeSeconds: 1.5, durationSeconds: 12.0, isSeekable: true, hasAudioTrack: false, isOverlayVisible: true, showsNoCuesNotice: false),
            WebMPlaybackSessionState(phase: .paused, currentTimeSeconds: 2.0, durationSeconds: 12.0, isSeekable: false, hasAudioTrack: true, isOverlayVisible: true, showsNoCuesNotice: true),
            WebMPlaybackSessionState(phase: .readyPaused, currentTimeSeconds: 0.0, durationSeconds: nil, isSeekable: false, hasAudioTrack: true, isOverlayVisible: false, showsNoCuesNotice: false),
        ]

        for locale in [AppLocale.ko, AppLocale.en] {
            for state in states {
                let view = WebMOverlayTransportBar(
                    state: state,
                    locale: locale,
                    onTogglePlayPause: {},
                    onSeek: { _ in }
                )
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(x: 0, y: 0, width: 640, height: 120)
                host.layoutSubtreeIfNeeded()
                let fitting = host.fittingSize
                #expect(fitting.width > 0 && fitting.width <= 640)
                #expect(fitting.height > 0 && fitting.height <= 120)
            }
        }
    }

    @Test("WebMErrorNoticeView lays out cleanly without clipping in ko and en")
    @MainActor
    func errorNoticeLayouts() {
        let failures: [WebMPlaybackFailure] = [
            .unsupportedCodec("V_AV1"),
            .invalidContainer,
        ]
        for locale in [AppLocale.ko, AppLocale.en] {
            for failure in failures {
                let msg = WebMPlayerController.errorMessage(for: failure, locale: locale)
                #expect(!msg.isEmpty)
                let host = NSHostingView(rootView: WebMErrorNoticeView(failure: failure, locale: locale))
                host.frame = NSRect(x: 0, y: 0, width: 520, height: 200)
                host.layoutSubtreeIfNeeded()
                let fitting = host.fittingSize
                #expect(fitting.width > 0 && fitting.width <= 520)
                #expect(fitting.height > 0 && fitting.height <= 200)
            }
        }
    }

    @Test("PR3 Failure 6: WebMOverlayTransportBar stays mounted during .playing when hidden so AppKit key-view loop reaches controls")
    @MainActor
    func transportBarHiddenOpacityForTabFocus() {
        #expect(WebMOverlayTransportBar.hiddenOpacity > 0)
        #expect(WebMOverlayTransportBar.hiddenOpacity <= 0.02)

        let hiddenPlaying = WebMPlaybackSessionState(
            phase: .playing,
            currentTimeSeconds: 3.0,
            durationSeconds: 12.0,
            isSeekable: true,
            hasAudioTrack: true,
            isOverlayVisible: false,
            showsNoCuesNotice: false
        )
        #expect(WebMOverlayTransportBar.shouldMount(for: hiddenPlaying.phase))
        for locale in [AppLocale.ko, AppLocale.en] {
            let host = NSHostingView(rootView: WebMOverlayTransportBar(
                state: hiddenPlaying,
                locale: locale,
                onTogglePlayPause: {},
                onSeek: { _ in }
            ))
            host.frame = NSRect(x: 0, y: 0, width: 640, height: 120)
            host.layoutSubtreeIfNeeded()
            let fitting = host.fittingSize
            #expect(fitting.width > 0 && fitting.width <= 640)
            #expect(fitting.height > 0 && fitting.height <= 120)
        }
    }
}
