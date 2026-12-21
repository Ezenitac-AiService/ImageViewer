# Phase 0 Research: Persistent Bottom Thumbnail Strip (`010-thumbnail-strip`)

**Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md) | **Constitution**: `v4.2.0`

## 1. Thumbnail Decoding Strategy (Security & Low Memory)
- **Decision**: Extend `ImageViewerDecoderXPCProtocol` with a dedicated `decodeThumbnail(generationID:fileHandle:maxPixelSize:maxCompressedBytes:maxOutputBytes:reply:)` method (`maxPixelSize = 160 px`) inside `DecoderService.xpc`, invoked via a **separate `IsolatedDecoderClient` instance** dedicated solely to thumbnails.
- **Rationale**:
  - Preserves Zero-Trust out-of-process isolation (`FR-006`).
  - Prevents a corrupt thumbnail from invalidating or stalling the active main-image XPC connection (`T1`).
  - Produces `~100 KB` thumbnails (`160×160×4`), keeping the `64`-entry LRU cache around **`~6.4 MB`**.
  - Reuses all `009` invariants inside `IsolatedImageDecoder`: `MagicByteSniffer`, concrete leaf UTIs, `kCGImageSourceShouldCache: false`, `kCGImageSourceCreateThumbnailWithTransform: true` (EXIF `1`–`8`), `effectiveCS` (`model == .rgb ? ... : CGColorSpace.sRGB`), and `64`-byte aligned `IOSurface` stride.

## 2. Lazy Loading, Concurrency Cap & Bounded Idle Prefetch
- **Decision**:
  - Visible/nearby thumbnails loaded lazily via `LazyHStack` `.onAppear` / `.onDisappear` with **max `2` concurrent requests** (`FR-005`).
  - Bounded idle lookahead prefetch: **`±6` entries** around `currentIndex`, **max `1` concurrent task at `.utility` priority**, **ONLY when `url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocalKey == true`** (`nil` or `false` disables prefetch fail-closed, per `P1`).
  - Any image navigation, scrolling, or folder change immediately cancels pending prefetch tasks.

## 3. Visibility Modes & Backward-Compatible Persistence
- **Decision**:
  - `ThumbnailStripMode` enum (`alwaysShow` default, `autoHide`, `hidden`), cycled via **`⌥⌘T`** and selectable in Settings.
  - Persisted in `AppSettings` (`schemaVersion = 1`) as optional string-decoded field `thumbnailStripMode`, safely falling back to `.alwaysShow` for legacy JSON (`007`–`009`) or unknown strings.
  - Strip height: **`84 pt`** (`64×64 pt` thumbnails, padding, active highlight ring, bottom-edge `12 pt` hover reveal strip when `autoHide` is active).

## 4. Layout Bounds Verification (No `XCUITest`/TCC)
- **Decision**: Verify `ThumbnailStripView` inside `NSHostingView` calling `layoutSubtreeIfNeeded()` + `fittingSize` across both **landscape (`1280 pt`)** and **narrow portrait (`640 pt`, including `220 pt` sidebar offset)** widths per Constitution Principle III.
