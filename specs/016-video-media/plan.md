# Implementation Plan: Native Video Thumbnails & Playback (`016-video-media`)

**Branch**: `016-video-media` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## Summary

Deliver Step 5 (final stage) of the 5-stage macOS-native roadmap: zero-dependency native Apple `AVFoundation`/`AVKit` video thumbnailing (async `image(at:)`, `V1`) and inline playback (clean-room `IINA`-inspired UX methodology, explicit `teardown()`, `V2`, `Q6`) for `.mp4`, `.mov`, and `.m4v` (`Q1: A`), defaulting to muted autoplay + loop (`Q2: A`), strictly excluded from `.zip`/`.cbz` archives (`Q3: A`, `V4`), plus the `⌘O` (`menu.open`) `.zip`/`.cbz` routing bug fix (`FR-008`, `Q4`) and context-sensitive `Space` play/pause (`Q5: A`, `W2`).

## Technical Context

**Language/Version**: Swift 6 (`swift-tools-version: 6.0`, strict concurrency; Apple Silicon `arm64`, `macOS 15.0+` only)

**Primary Dependencies**: Zero external Swift packages (Apple `Foundation`, `AppKit`, `AVFoundation`, `AVKit`, `SwiftUI` only)

**Storage**: Backward-compatible `AppSettings` (`schemaVersion = 1`) adding `videoAutoplayEnabled`, `videoMutedByDefault`, `videoLoopEnabled` (all default `true`)

**Testing**: `Swift Testing`, isolated `--scratch-path .build-tsan` / `.build-asan`, `NSHostingView` layout tests, `assert-macos-bundle.sh`, `launch-check.sh`, `verify-repo-governance.py`

## Constitution Check (`v4.4.0`)

| Principle | Status | Notes |
|-----------|--------|-------|
| I–VI | PASS | Korean replies/commits, English specs/code/tests, TDD, honest manual video disclosures |
| VII | PASS | Local regular file URLs only, zero network entitlement, `VideoMagicByteSniffer` pre-check, `DecoderService.xpc` untouched |
| VIII | PASS | Zero external deps, `IINA` clean-room UX methodology only (zero code copied, no `mpv`/`libmpv`) |

*Post-Design Re-Check*: **PASS**

## Project Structure

```text
Sources/
├── ImageViewerCore/
│   ├── Domain/VideoMediaModels.swift               # MediaKind, VideoFormat, VideoMagicByteSniffer (V3)
│   ├── Domain/ViewerModels.swift                   # Add mediaKind: MediaKind = .image to ImageEntry (W3)
│   ├── Session/DirectoryEnumerator.swift           # Add separate videoExtensions (V4)
│   └── Persistence/SettingsStore.swift             # Add videoAutoplayEnabled/Muted/Loop (default true)
└── ImageViewerMacApp/
    ├── Rendering/VideoPlayerController.swift       # AVQueuePlayer/AVPlayerLooper + explicit teardown() (V2)
    ├── Rendering/VideoCanvasView.swift             # AVPlayerView wrapper + dismantleNSView cleanup (V2)
    ├── Rendering/ThumbnailCoordinator.swift        # Async AVAssetImageGenerator.image(at:) (V1)
    ├── App/ThumbnailStripView.swift                # Play badge overlay on video entries
    ├── App/ThumbnailBrowserView.swift              # Play badge overlay on video entries
    ├── App/ImageViewerApp.swift                    # Unified openSelectedURL (FR-008), Space dispatch (W2), Settings
    └── Resources/{ko,en}.lproj/Localizable.strings

packaging/macos/Info.plist.in                       # Add public.mpeg-4, quicktime-movie, m4v-video (Alternate)
Tests/
├── ImageViewerCoreTests/Domain/VideoMediaModelsTests.swift
└── ImageViewerMacAppTests/VideoMediaFlowTests.swift
```

## Complexity Tracking

> Zero constitutional violations require exceptions.
