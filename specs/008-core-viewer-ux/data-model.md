# Data Model: Core macOS Viewer UX & Interaction Completion

**Feature**: `008-core-viewer-ux` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## 1. `ExifOrientation` (enum, `Int`, `CaseIterable`, `Codable`, `Sendable`)
Maps raw EXIF orientation tag values `1...8` to upright display semantics:
- `up = 1` (default fallback for any missing/invalid/out-of-range value)
- `upMirrored = 2`
- `down = 3`
- `downMirrored = 4`
- `leftMirrored = 5`
- `right = 6`
- `rightMirrored = 7`
- `left = 8`

Helper: `ExifOrientation.from(rawTag: Int?) -> ExifOrientation` (never throws; invalid values map to `.up`).

## 2. `FitMode` (enum, `String`, `Codable`, `Sendable`)
- `fitToWindow` (default on launch and on every image switch)
- `actualSize` (`100%` pixel scale)
- `manual` (set by pinch/shortcut zoom or drag/scroll pan)

## 3. `ViewTransform` (struct, `Equatable`, `Sendable`)
| Field | Type | Default | Constraints |
|-------|------|---------|-------------|
| `zoomScale` | `Double` | `1.0` | Finite, clamped to `0.1...32.0` |
| `panOffset` | `CGPoint` | `.zero` | Finite, clamped to `\|x\|, \|y\| <= 100_000` |
| `fitMode` | `FitMode` | `.fitToWindow` | Enum value |
| `quarterTurns` | `Int` | `0` | Normalized modulo 4 (`0`, `1`, `2`, `3`); reset to `0` on image switch (`FR-005`) |

## 4. `SlideshowTransitionEffect` (enum, `String`, `CaseIterable`, `Codable`, `Sendable`)
- `none`, `crossfade` (default), `push`, `wipe`, `zoomFade`, `centerOpen`, `iris`, `random`

Helper: `SlideshowTransitionSelector.nextEffect(configured: SlideshowTransitionEffect, previous: SlideshowTransitionEffect?, seed: UInt64) -> SlideshowTransitionEffect` — when `configured == .random`, never returns `previous` or `.random` or `.none`.

## 5. `SlideshowTransitionSettings` (struct, `Codable`, `Equatable`, `Sendable`)
| Field | Type | Default | Constraints |
|-------|------|---------|-------------|
| `effect` | `SlideshowTransitionEffect` | `.crossfade` | Enum value |
| `durationSeconds` | `Double` | `0.6` | Finite, clamped to `0.2...2.0` (displayed consistently in seconds) |

## 6. `ImageInfoSnapshot` (struct, `Equatable`, `Sendable`)
Sanitized, UI-ready metadata snapshot with **zero raw host directory paths**:
| Field | Type | Rule |
|-------|------|------|
| `basename` | `String` | Filename only (via `LogRedactor` / `lastPathComponent`) |
| `format` | `ImageFormat` | Detected concrete leaf format |
| `pixelWidth` | `Int` | `>= 0` |
| `pixelHeight` | `Int` | `>= 0` |
| `fileSizeBytes` | `Int64` | `>= 0` |
| `frameCount` | `Int` | `>= 1` |
| `exifOrientation` | `ExifOrientation` | `.up` fallback on malformed tags |
| `zoomPercent` | `Int` | Rounded `zoomScale * 100` |

## 7. `AppSettings` (Backward-Compatible Extension — `schemaVersion = 1`)
Optional fields decoded with defaults so existing `007` `settings.json` files continue loading seamlessly:
- `slideshowTransitionEffect: SlideshowTransitionEffect` (default `.crossfade`; unknown raw string values safely fall back to `.crossfade` without rejecting the file)
- `slideshowTransitionDurationSeconds: Double` (default `0.6`, clamped `0.2...2.0`)
- Info HUD (`⌘I`) and sidebar (`⌘L`) visibility are **not persisted** (always start hidden on launch per clarification).

## 8. Updated `ImageMetadata` (`ImageDecoding` Contract)
- Adds `exifOrientation: ExifOrientation` (default `.up`) so `ImageInfoSnapshot` and future XPC helper (`009-*`) share a single stable contract.
