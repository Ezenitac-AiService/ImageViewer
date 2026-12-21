# Implementation Plan: Persistent Bottom Thumbnail Strip (`010-thumbnail-strip`)

**Branch**: `010-thumbnail-strip` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## Summary

Add an `84 pt` horizontal bottom thumbnail strip (`64×64 pt` thumbnails) defaulting to **`alwaysShow`** (fixing real user complaint `U8` regarding unwanted auto-hide), with **`⌥⌘T`** cycling `alwaysShow` → `autoHide` → `hidden` persisted atomically in `AppSettings` (`schemaVersion = 1`). Thumbnails decode lazily (`<= 2` concurrent) plus bounded idle prefetch (`±6` entries, `<= 1` concurrent `.utility`, **`volumeIsLocalKey == true` only**) via a **dedicated `decodeThumbnail(maxPixelSize: 160)` XPC method** inside `DecoderService.xpc` with an **isolated fault boundary** (never disturbing the main-image connection), stored in a separate bounded LRU cache (`<= 64` entries / `<= 16 MB`).

## Technical Context

**Language/Version**: Swift 6 (`swift-tools-version: 6.0`, strict concurrency; Apple Silicon `arm64`, `macOS 15.0+`)

**Primary Dependencies**: Zero external Swift packages (Apple system frameworks only)

**Storage**: Backward-compatible `AppSettings` (`schemaVersion = 1`) adding optional `thumbnailStripMode` (defaults to `.alwaysShow`)

**Testing**: `Swift Testing`, isolated `--scratch-path .build-tsan` / `.build-asan`, `NSHostingView` layout-bounds tests (landscape + narrow portrait), `assert-macos-bundle.sh`, `launch-check.sh`, `verify-repo-governance.py`

**Constraints**: Constitution `v4.2.0` (`read-only` App Sandbox, standalone `DecoderService.xpc` without `inherit`, `64`-byte aligned `IOSurface`, `effectiveCS` `sRGB` fallback for non-RGB, zero non-system dylibs, `ko`/`en` 100% parity)

**Scale/Scope**: 3 user stories (`US1`–`US3`), 10 functional requirements (`FR-001`–`FR-010`), 5 success criteria (`SC-001`–`SC-005`)

## Constitution Check (`v4.2.0`)

| Principle | Status | Notes |
|-----------|--------|-------|
| I. Korean Comm & Bilingual Docs | PASS | Korean replies/commits; `ko`/`en` strings synced |
| II. English Specs & Code | PASS | All `specs/010-*`, Swift code, tests, doc comments in English |
| III. TDD & UI Layout Bounds | PASS | Red-first tests + `NSHostingView` `fittingSize` checks for landscape/portrait |
| IV. Zero Hardcoding / Bypass | PASS | Pure `Sendable` LRU cache & mode enum; zero `#if DEBUG` bypasses |
| V. Evidence-Based | PASS | Grounded in `009` runtime lessons (`64 B` stride, `effectiveCS`, `IOSurface`) |
| VI. Skeptical Verification | PASS | Isolated thumbnail fault boundary; `volumeIsLocalKey == true` fail-closed |
| VII. Zero Trust Security | PASS | Out-of-process `DecoderService.xpc` thumbnail request; `singleFile` isolation |
| VIII. GPLv3 & Independent Fork | PASS | Zero external packages |

*Post-Design Re-Check*: **PASS**

## Project Structure

```text
Sources/
├── ImageViewerCore/
│   ├── Domain/ThumbnailStrip.swift             # ThumbnailStripMode, ThumbnailCacheKey, ThumbnailItemState, ThumbnailLRUCache
│   ├── IPC/DecoderXPCProtocol.swift            # Add decodeThumbnail(...) + register IOSurface allowlist in DecoderXPCInterface.make()
│   └── Persistence/SettingsStore.swift         # Optional thumbnailStripMode (default .alwaysShow, schemaVersion = 1)
├── ImageViewerDecoderService/
│   └── IsolatedImageDecoder.swift              # Implement decodeThumbnail (160 px, EXIF transform, effectiveCS, 64 B aligned IOSurface)
└── ImageViewerMacApp/
    ├── IPC/IsolatedDecoderClient.swift         # Add decodeThumbnail(...) forwarding
    ├── Rendering/ThumbnailCoordinator.swift    # Isolated client, <= 2 visible concurrency, idle ±6 local-only prefetch, <= 64 LRU
    ├── App/ThumbnailStripView.swift            # 84 pt LazyHStack, 64x64 thumbnails, active scrollTo, autoHide 12 pt hover, failedPlaceholder
    ├── App/ImageViewerApp.swift                # Wire strip, ⌥⌘T cycle, Settings picker, singleFile boundary
    └── Resources/{ko,en}.lproj/Localizable.strings

Tests/
├── ImageViewerCoreTests/Domain/ThumbnailStripTests.swift
└── ImageViewerMacAppTests/MacViewerModelTests.swift
```

## Complexity Tracking

> No constitutional violations require exceptions.
