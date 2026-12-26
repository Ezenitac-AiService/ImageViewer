# Data Model: Two-Page Spread View

**Feature**: `020-two-page-spread-view`
**Date**: 2026-12-26

## 1. Core Enums (`ImageViewerCore/Domain/PageSpread.swift`)

### `PageLayoutMode`
```swift
public enum PageLayoutMode: String, Codable, CaseIterable, Equatable, Sendable {
    case single        // default
    case twoPage       // always attempt 2-page pairing
    case autoWhenWide  // pair when viewportWidth / viewportHeight >= 1.2
}
```
- **JSON key in `AppSettings`**: `"pageLayoutMode"` (missing/unknown → `.single`).

### `ReadingDirection`
```swift
public enum ReadingDirection: String, Codable, CaseIterable, Equatable, Sendable {
    case leftToRight   // default: [earlier | later]
    case rightToLeft   // manga:   [later | earlier]
}
```
- **JSON key in `AppSettings`**: `"readingDirection"` (missing/unknown → `.leftToRight`).

### `SpreadPairingOffset`
```swift
public enum SpreadPairingOffset: String, Codable, CaseIterable, Equatable, Sendable {
    case oddEven         // default (offset 0): (1,2), (3,4), (5,6)
    case shiftedEvenOdd  // offset 1: [1 solo], (2,3), (4,5), (6,7)
}
```
- **JSON key in `AppSettings`**: `"spreadPairingOffset"` (missing/unknown → `.oddEven`).
- Helper: `public var toggled: SpreadPairingOffset` returns the opposite case.

## 2. Configuration & Item Metadata

### `SpreadConfiguration`
```swift
public struct SpreadConfiguration: Equatable, Sendable {
    public var layoutMode: PageLayoutMode
    public var readingDirection: ReadingDirection
    public var pairingOffset: SpreadPairingOffset
    public static let autoWideAspectThreshold: Double = 1.2
    public static let wideMergedAspectMultiplier: Double = 1.35
}
```

### `SpreadItemDescriptor`
Lightweight pure descriptor extracted from `ViewerSession.entries` + known metadata/dimensions:
| Field | Type | Description |
|-------|------|-------------|
| `index` | `Int` | 0-based position in `ViewerSession.entries` |
| `mediaKind` | `MediaKind` | `.image` or `.video` |
| `frameCount` | `Int` | `1` for static images; `> 1` forces solo display |
| `pixelWidth` | `Int?` | Known raw pixel width, or `nil` if not yet measured |
| `pixelHeight` | `Int?` | Known raw pixel height, or `nil` if not yet measured |
| `exifOrientation` | `ExifOrientation` | Used with `quarterTurns` to compute effective display aspect |

**Effective aspect ratio rule**:
- Swaps `pixelWidth` and `pixelHeight` when total quarter-turns (EXIF 90°/270° + view-only `quarterTurns`) is odd.
- Returns `Double(displayWidth) / Double(displayHeight)` when both are positive; otherwise `nil`.

## 3. Spread Result

### `PageSpread`
```swift
public enum PageSpread: Equatable, Sendable {
    case solo(index: Int)
    case pair(leftIndex: Int, rightIndex: Int, anchorIndex: Int)
}
```
Computed properties:
- `anchorIndex: Int`: `index` for `.solo`, `anchorIndex` for `.pair`.
- `indices: [Int]`: `[index]` for `.solo`, `[leftIndex, rightIndex]` in visual left-to-right order for `.pair`.
- `contains(_ index: Int) -> Bool`: whether `index` is currently visible in this spread.
- `isPaired: Bool`: `true` for `.pair`, `false` for `.solo`.

## 4. State Transitions

### Pairing Offset Toggle ("Shift Page Pairing")
- Precondition: any valid `anchorIndex` in `0..<items.count`.
- Transition: `pairingOffset = pairingOffset.toggled`, re-resolve spread for the **same** `anchorIndex`.
- Postcondition: `newSpread.contains(anchorIndex) == true`.

### Reading Direction Toggle
- Precondition: any valid `PageSpread`.
- Transition: `readingDirection` swaps `.leftToRight` ↔ `.rightToLeft`, re-resolve spread for the **same** `anchorIndex`.
- Postcondition: if paired, `leftIndex` and `rightIndex` swap; `anchorIndex` remains visible.

### Auto When Wide Viewport Resize
- Input: `(viewportWidth, viewportHeight)`.
- Active condition: `viewportHeight > 0 && viewportWidth.isFinite && viewportHeight.isFinite && (viewportWidth / viewportHeight) >= 1.2`.
- Transition: crossing `< 1.2` → `.solo(anchorIndex)`; crossing `>= 1.2` → paired spread containing `anchorIndex` (unless solo-required). Settings (`readingDirection`, `pairingOffset`) are never mutated by resize.

## 5. Extensions to Existing Entities

### `SessionViewOptions`
Add 3 per-window/tab fields:
- `public var pageLayoutMode: PageLayoutMode`
- `public var readingDirection: ReadingDirection`
- `public var spreadPairingOffset: SpreadPairingOffset`

Updated in `init(defaults:)`, `overlay(on:)`, and `adopt(changesFrom:to:)`.

### `AppSettings`
Add 3 default fields with `decodeIfPresent ?? default`:
- `pageLayoutMode` → `.single`
- `readingDirection` → `.leftToRight`
- `spreadPairingOffset` → `.oddEven`

Size impact: ~75 bytes JSON (well within `ResourceLimits.defaultMaxSettingsBytes == 65_536`).
