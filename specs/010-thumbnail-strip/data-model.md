# Data Model: Persistent Bottom Thumbnail Strip (`010-thumbnail-strip`)

**Feature**: `010-thumbnail-strip` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## 1. `ThumbnailStripMode` (enum, `String`, `CaseIterable`, `Codable`, `Sendable`)
- `alwaysShow` *(default on launch, legacy fallback, and unknown raw string fallback)*
- `autoHide` *(reveals on `12 pt` bottom-edge hover)*
- `hidden`

Helper: `nextMode()` cycles `alwaysShow` → `autoHide` → `hidden` → `alwaysShow`.

## 2. `ThumbnailCacheKey` (struct, `Hashable`, `Sendable`)
| Field | Type | Constraints |
|-------|------|-------------|
| `entryID` | `String` | Entry ID exactly as listed (relative path in a recursive listing), so equal file names in different subfolders stay separate; printing the key yields only the sanitized basename (zero raw host paths) |
| `maxPixelSize` | `Int` | Clamped `32...256` (default `160`) |

## 3. `ThumbnailItemState` (enum, `Equatable`, `Sendable`)
- `idle`
- `loading`
- `ready`
- `failedPlaceholder` *(safe neutral placeholder; zero crash, zero raw path)*

## 4. `ThumbnailLRUCache` (struct, bounded LRU in `ImageViewerCore`)
| Constraint | Value |
|------------|-------|
| `maxEntries` | `<= 64` (default `64`, clamped `1...64`) |
| `maxTotalBytes` | `<= 16_777_216` (`16 MB`, `~6.4 MB` typical for `64 × 160×160×4`) |
| Isolation | Strictly separate from main full-resolution `LRUDecodedCache` (`<= 8`) |

## 5. `AppSettings` Extension (`schemaVersion = 1`)
- Adds `thumbnailStripMode: ThumbnailStripMode` (default `.alwaysShow`; missing key in legacy `007`–`009` JSON or unknown raw string safely falls back to `.alwaysShow`).
