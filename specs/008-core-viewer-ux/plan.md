# Implementation Plan: Core macOS Viewer UX & Interaction Completion

**Branch**: `008-core-viewer-ux` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## Summary

Complete the everyday native macOS image-viewer experience on top of merged `007-macos-native-refactor` (`main` @ `372df32`, Constitution `v4.1.0`) with **zero external Swift package dependencies**: trackpad pinch zoom/pan/fit/actual-size/fullscreen, safe in-window drag-and-drop (`singleFile` vs `folder`, multi-file first-only, `-psn_*` ignore, running `openURLs` re-delivery), EXIF auto-orientation (`1`–`8`) plus view-only 90° rotation (`0°`/`fitToWindow` reset on image switch), toggleable Info HUD (`⌘I`, sanitized basename only) & lazy folder file list sidebar (`⌘L`, both hidden on launch), native CoreAnimation slideshow transitions (consistent seconds, live apply, non-repeating `random`, instant manual switch), wrapped bilingual Settings/About with fork source link, and `otool -L` non-system dylib verification in `assert-macos-bundle.sh`.

## Technical Context

**Language/Version**: Swift 6 (`swift-tools-version: 6.0`, strict concurrency; tested on `Mac17,5` `Apple A18 Pro`, `macOS 27.3`, `Swift 6.4.4`, and CI `macos-15`/`macos-26`)

**Primary Dependencies**: Zero external Swift packages (Apple system frameworks only: `AppKit`, `SwiftUI`, `ImageIO`, `CoreGraphics`, `QuartzCore`, `Metal`, `MetalKit`, `MetalPerformanceShaders`)

**Storage**: Backward-compatible `AppSettings` JSON (`schemaVersion = 1`, `<= 64 KB`, atomic, symlink-rejected) adding optional slideshow transition fields; Info HUD/sidebar visibility not persisted

**Testing**: `Swift Testing` (`import Testing`) + `ContinuousClock`, isolated `--scratch-path .build-tsan` / `.build-asan`, `assert-macos-bundle.sh` (`otool -L`), `launch-check.sh` (`open -a`), `verify-repo-governance.py`

**Target Platform**: Apple Silicon (`arm64`) `macOS 15 (Sequoia)+`; `iOS` remains lower priority / pending verification; XPC isolation deferred to `009-*`

**Project Type**: Native macOS desktop app + shared `ImageViewerCore` SwiftPM library

**Performance Goals**: Instant manual navigation (zero transition), smooth `CALayer` zoom/pan/slideshow transitions, lazy `LazyVStack` sidebar for large folders

**Constraints**: Least-privilege App Sandbox (`user-selected.read-only`, `bookmarks.app-scope`, zero `network.client`), Hardened Runtime, concrete leaf-UTI `ImageIO`, `kCGImageSourceShouldCache: false`, zero non-system dylibs, `window(_:willUseFullScreenPresentationOptions:)` for fullscreen chrome, `viewDidChangeBackingProperties()`/`contentsScale` sync, Metal linear-light mipmap + `MPSImageLanczosScale` primary renderer (with graceful `CALayer` fallback when `MTLCreateSystemDefaultDevice()` is `nil` on headless CI), drop provider cap (`<= 64`), and shared `ViewportGeometry` helper in `ImageViewerCore` for landscape/portrait rotation fitting

**Scale/Scope**: 5 user stories (`US1`–`US5`), 16 functional requirements (`FR-001`–`FR-016` including real-user feedback `U2`–`U6`: manga screentone resampling, Display P3/sRGB color management, two-phase fast network-folder enumeration, Mos wheel debouncing, IINA-style immersive fullscreen), 7 success criteria (`SC-001`–`SC-007`)

## Constitution Check

*GATE: Must pass before Phase 0 and after Phase 1.*

| Principle | Status | Notes |
|-----------|--------|-------|
| I. Korean Comm & Bilingual Docs | PASS | Replies/commits Korean; root docs & `ko`/`en` strings kept in parity |
| II. English Specs & Code | PASS | All `specs/008-*`, Swift code, tests, doc comments in English |
| III. TDD (NON-NEGOTIABLE) | PASS | Failing tests precede implementation across `ImageViewerCoreTests` & `ImageViewerMacAppTests` |
| IV. Zero Hardcoding / Mocking / Bypass | PASS | Pure value-type domain logic, strict Swift 6 concurrency, zero `#if DEBUG` bypasses |
| V. Evidence-Based | PASS | Grounded in `007` baseline, upstream public release notes `v2.1.0`–`v2.2.3`, and CLT/macOS host reality |
| VI. Skeptical Verification | PASS | Hostile drop, NaN/Inf deltas, malformed EXIF, aspect-ratio bleed, TSan/ASan, honest `iOS` pending |
| VII. Zero Trust Security | PASS | Read-only sandbox, path redaction in Info HUD, non-file drop rejection, `otool -L` dylib check |
| VIII. GPLv3 & Independent Fork | PASS | Zero code copied from upstream; source link targets `Ezenitac-AiService/ImageViewer` exclusively |

*Post-Design Re-Check*: **PASS**

## Project Structure

### Documentation (`specs/008-core-viewer-ux/`)
- `spec.md`, `plan.md`, `research.md`, `data-model.md`, `quickstart.md`, `contracts/viewer-ux-contracts.md`, `checklists/requirements.md`, `tasks.md` (next: `/speckit-tasks`)

### Modified / New Source & Test Files
```text
Sources/ImageViewerCore/
├── Domain/CoreTypes.swift               # ExifOrientation, FitMode, ImageMetadata.exifOrientation
├── Domain/ViewTransform.swift           # ViewTransform (zoom/pan/fit/quarterTurns)
├── Domain/ImageInfoSnapshot.swift       # Sanitized metadata snapshot (basename only)
├── Domain/SlideshowTransition.swift     # SlideshowTransitionEffect, SlideshowTransitionSettings, selector
├── Domain/ViewportGeometry.swift        # Pure landscape/portrait viewport x rotation fit & pan clamping helper
├── Media/ImageIODecoder.swift           # Extract kCGImagePropertyOrientation -> ExifOrientation, color management, resampling
├── Persistence/SettingsStore.swift      # Backward-compatible optional transition fields (schemaVersion = 1)
├── Session/DirectoryEnumerator.swift    # Two-phase extension pre-filter (zero remote header reads during listing)
├── Session/ViewerSession.swift          # ViewTransform, reset on image switch, info/sidebar toggles
└── Session/WheelNavigationDebouncer.swift # Mos-safe precise-scroll coalescing & momentum ignore

Sources/ImageViewerMacApp/
├── App/ImageViewerApp.swift             # -psn_* filter, shortcuts, fullscreen, drop, Info HUD, Sidebar, Settings/About link
├── Rendering/ImageCanvasView.swift      # Pinch/drag/scroll gestures, rotation transform, Metal/CALayer canvas host
├── Rendering/MetalImageRenderer.swift   # Metal (MTKView/CAMetalLayer) linear-light mipmap + MPSImageLanczosScale renderer (CALayer fallback)
└── Resources/{ko,en}.lproj/Localizable.strings

Tests/
├── ImageViewerCoreTests/Domain/ViewerUXCoreTests.swift           # ExifOrientation, ViewTransform, ImageInfoSnapshot, Transitions
├── ImageViewerCoreTests/Media/ImageIODecoderTests.swift          # EXIF 1-8, color management, resampling
├── ImageViewerCoreTests/Session/CacheAndGenerationTests.swift    # LRU, generation tokens, WheelNavigationDebouncer
├── ImageViewerCoreTests/Session/DirectoryAndBookmarkTests.swift  # Two-phase DirectoryEnumerator, symlink skip
└── ImageViewerMacAppTests/MacViewerModelTests.swift              # Reset-on-switch, rotation, HUD/sidebar defaults, drop rules

packaging/verify/assert-macos-bundle.sh  # Add otool -L non-system dylib gate
```

## Complexity Tracking

> No constitutional violations require exceptions.
