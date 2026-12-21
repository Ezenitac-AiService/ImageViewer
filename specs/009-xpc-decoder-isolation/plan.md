# Implementation Plan: Out-of-Process Decoder Isolation (`009-xpc-decoder-isolation`)

**Branch**: `009-xpc-decoder-isolation` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## Summary

Isolate untrusted image parsing and decoding into an embedded, standalone-sandboxed macOS XPC helper (`Contents/XPCServices/DecoderService.xpc`, `app-sandbox = true` **only**, **no** `com.apple.security.inherit`) communicating via **`NSXPCConnection`** + read-only `FileHandle` + **`IOSurface` zero-CPU-copy transfer** (`IOSurfaceCreateXPCObject` / `IOSurfaceLookupFromXPCObject`). Preserve full `008` parity (EXIF `1`–`8`, wide-gamut `Display P3` / ICC `<= 1 MB`, adaptive `8-bit`/`bgr10a2Unorm`/`rgba16Float <= 512 MB`, GPU-side mipmap generation + `MPSImageLanczosScale`, animated playback, `ko`/`en` diagnostics) with a `15 s` per-request timeout, `0` automatic retries on the same crashing file, automatic respawn on the next image selection, and **zero silent in-process fallback in production**.

## Technical Context

**Language/Version**: Swift 6 (`swift-tools-version: 6.0`, strict concurrency; Apple Silicon `arm64`, `macOS 15.0+`)

**Primary Dependencies**: Zero external Swift packages (Apple system frameworks only: `Foundation`, `ImageIO`, `CoreGraphics`, `IOSurface`, `CoreVideo`, `Metal`, `MetalKit`, `MetalPerformanceShaders`, `AppKit`, `SwiftUI`)

**Storage**: Existing `SettingsStore` (`schemaVersion = 1`, `<= 64 KB`, atomic, symlink-rejected) unchanged

**Testing**: `Swift Testing` (`import Testing`) + `ContinuousClock`, isolated `--scratch-path .build-tsan` / `.build-asan`, `NSHostingView` layout-bounds checks, `assert-macos-bundle.sh` (main app + `.xpc` helper entitlements & `otool -L`), `launch-check.sh`, `verify-repo-governance.py`

**Target Platform**: Apple Silicon (`arm64`) `macOS 15 (Sequoia)+`; `iOS` pending verification

**Project Type**: Native macOS desktop app + embedded `DecoderService.xpc` helper + shared `ImageViewerCore` SwiftPM library

**Performance Goals**: Zero CPU pixel copy across IPC (`IOSurface`), GPU-side mipmap generation, reusable persistent worker during normal browsing

**Constraints**: Standalone minimal helper sandbox (`app-sandbox = true` only, zero `inherit`/`network`/`write`/`bookmarks`), Hardened Runtime, one-shot leaf-UTI `CGImageSourceSetAllowableTypes` inside helper, `kCGImageSourceShouldCache: false`, `150 MP`/`512 MB`/`<= 1 MB` ICC/`15 s` timeout/`0` same-file retries, zero silent production fallback, no `#if DEBUG` bypasses

**Scale/Scope**: 4 user stories (`US1`–`US4`), 10 functional requirements (`FR-001`–`FR-010`), 5 success criteria (`SC-001`–`SC-005`)

## Constitution Check (`v4.2.0`)

| Principle | Status | Notes |
|-----------|--------|-------|
| I. Korean Comm & Bilingual Docs | PASS | Korean replies/commits; `ko`/`en` diagnostics synced |
| II. English Specs & Code | PASS | All `specs/009-*`, Swift targets, tests, doc comments in English |
| III. TDD (NON-NEGOTIABLE) | PASS | Red-first unit/fault-injection/security tests + `NSHostingView` checks |
| IV. Zero Hardcoding / Mocking / Bypass | PASS | Narrow IPC protocol for fault tests; zero `#if DEBUG` security bypasses |
| V. Evidence-Based | PASS | Grounded in Apple docs (`NSXPCConnection`, `IOSurface`, QA1773) in `research.md` |
| VI. Skeptical Verification | PASS | `IOSurface` kernel cross-check, crash/timeout/ad-hoc limits honestly disclosed |
| VII. Zero Trust Security | PASS | Standalone helper sandbox (no `inherit`), `0` same-file retries, no silent fallback |
| VIII. GPLv3 & Independent Fork | PASS | Zero external packages; `com.ezenitac.imageviewer.DecoderService` |

*Post-Design Re-Check*: **PASS**

## Project Structure

### Documentation (`specs/009-xpc-decoder-isolation/`)
- `spec.md`, `plan.md`, `research.md`, `data-model.md`, `quickstart.md`, `contracts/xpc-decoder-contracts.md`, `checklists/requirements.md` (next: `/speckit-tasks`)

### Modified / New Source, Packaging & Test Files
```text
Package.swift                                          # Add ImageViewerDecoderService executable target

Sources/
├── ImageViewerCore/
│   ├── IPC/DecoderIPCModels.swift                     # ColorSpacePayload, SurfacePixelFormat, HelperHealthState, DecoderBoundaryMetrics
│   ├── IPC/IOSurfaceValidator.swift                   # Kernel-property cross-check (width/height/allocSize<=512MB/OSType allowlist)
│   └── IPC/DecoderXPCProtocol.swift                   # @objc ImageViewerDecoderXPCProtocol (FileHandle + xpc_object_t + bounded JSON)
├── ImageViewerDecoderService/
│   ├── main.swift                                     # NSXPCListener.service() bootstrap + one-shot CGImageSourceSetAllowableTypes
│   └── IsolatedImageDecoder.swift                     # Sandboxed ImageIO decode -> IOSurface allocation + ICC/EXIF extraction
└── ImageViewerMacApp/
    ├── IPC/IsolatedDecoderClient.swift                # Reusable NSXPCConnection, 15 s timeout, invalidate/respawn, 0 same-file retries
    ├── Rendering/MetalImageRenderer.swift             # Add IOSurface-backed MTLTexture import + GPU blit mipmap generation
    ├── App/ImageViewerApp.swift                       # Route decode through IsolatedDecoderClient (no silent in-process fallback)
    └── Resources/{ko,en}.lproj/Localizable.strings    # Redacted helper crash/timeout/unavailable diagnostics

packaging/macos/
├── DecoderService.entitlements                        # app-sandbox = true ONLY (NO inherit, NO network, NO write, NO bookmarks)
├── DecoderService.Info.plist.in                       # XPCService bundle metadata (arm64, macOS 15.0+)
└── package-macos.sh                                   # Build, embed Contents/XPCServices/DecoderService.xpc, inside-out codesign

packaging/verify/
└── assert-macos-bundle.sh                             # Verify DecoderService.xpc entitlements, arch, minOS, codesign, otool -L

Tests/
├── ImageViewerCoreTests/IPC/IOSurfaceValidatorTests.swift     # Format/dimension/allocSize/ICC cap negative tests
└── ImageViewerMacAppTests/IsolatedDecoderClientTests.swift    # Crash, timeout, malformed reply, 0 retries, respawn, stale drop
```

## Complexity Tracking

> No constitutional violations require exceptions.
