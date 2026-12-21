# Contracts: Persistent Bottom Thumbnail Strip (`010-thumbnail-strip`)

**Feature**: `010-thumbnail-strip` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## 1. XPC Extension (`ImageViewerDecoderXPCProtocol`)
```swift
func decodeThumbnail(
    generationID: UInt64,
    fileHandle: FileHandle,
    maxPixelSize: Int,
    maxCompressedBytes: Int64,
    maxOutputBytes: Int64,
    reply: @escaping (IOSurface?, Data?, NSNumber?) -> Void
)
```
- Registered identically in `DecoderXPCInterface.make()` with `setClasses([IOSurface.self], for: ..., argumentIndex: 0, ofReply: true)`.
- Uses `kCGImageSourceCreateThumbnailFromImageAlways: true`, `kCGImageSourceCreateThumbnailWithTransform: true`, `kCGImageSourceShouldCache: false`, `kCGImageSourceThumbnailMaxPixelSize: min(256, max(32, maxPixelSize))`.
- Enforces `effectiveCS` (`model == .rgb ? ... : CGColorSpace.sRGB`) and `64`-byte aligned `IOSurface` stride.

## 2. Independent Fault-Isolation Contract (`ThumbnailCoordinator`)
- Owns its **own** `IsolatedDecoderClient` instance (never shares/invalidates the main-image connection).
- Caps visible thumbnail loads at **max `2` concurrent** requests.
- Performs bounded idle prefetch (`±6` entries around `currentIndex`, **max `1` concurrent at `.utility`**) **only when `volumeIsLocalKey == true`** (`nil` / `false` = OFF).
- Any corrupt/disguised/failed entry transitions to `.failedPlaceholder` without affecting the main canvas.
