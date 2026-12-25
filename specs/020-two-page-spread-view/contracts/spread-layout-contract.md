# Contracts: Two-Page Spread View

**Feature**: `020-two-page-spread-view`
**Date**: 2026-12-26

## C1. `SpreadPlanner` Contract (`ImageViewerCore/Domain/PageSpread.swift`)

All functions MUST be pure, deterministic, and side-effect free:

1. `isViewportWide(width: Double, height: Double) -> Bool`
   - Returns `true` iff `width.isFinite && height.isFinite && height > 0 && (width / height) >= 1.2`.
2. `buildSpreads(items: [SpreadItemDescriptor], configuration: SpreadConfiguration, viewportSize: CGSize, quarterTurns: Int) -> [PageSpread]`
   - If `items.isEmpty`, returns `[]`.
   - If `configuration.layoutMode == .single`, `items.count == 1`, or (`configuration.layoutMode == .autoWhenWide && !isViewportWide(...)`), returns `items.map { .solo(index: $0.index) }`.
   - Otherwise partitions `0..<items.count` sequentially:
     - If `configuration.pairingOffset == .shiftedEvenOdd` and item `0` is not already forced solo, emits `.solo(index: 0)` and starts pairing at index `1`.
     - For each position `i`:
       - If item `i` is solo-required (`mediaKind != .image`, `frameCount > 1`, or `isWideMergedSpread`), emits `.solo(index: i)` and advances `i += 1`.
       - Else if `i + 1 < count` and item `i + 1` is NOT solo-required, emits `.pair(leftIndex: rightIndex: anchorIndex: i)`:
         - `.leftToRight`: `leftIndex = i`, `rightIndex = i + 1`
         - `.rightToLeft`: `leftIndex = i + 1`, `rightIndex = i`
         and advances `i += 2`.
       - Else emits `.solo(index: i)` and advances `i += 1`.
3. `resolveSpread(forAnchor anchor: Int, ...) -> PageSpread?`
   - Clamps/validates `anchor` in `0..<items.count`; returns the unique `PageSpread` in `buildSpreads(...)` containing `anchor` (with `anchorIndex` set to `anchor` when paired).
4. `nextAnchor(from anchor: Int, ...) -> Int?`
   - Returns the `anchorIndex` of the spread immediately following the spread containing `anchor`, or `nil` at the final spread (allowing existing sibling-container boundary behavior to trigger).
5. `previousAnchor(from anchor: Int, ...) -> Int?`
   - Returns the `anchorIndex` of the spread immediately preceding the spread containing `anchor`, or `nil` at the first spread.
6. `displayLabel(for spread: PageSpread, totalCount: Int) -> String`
   - `.solo(i)` → `"\(i + 1) / \(totalCount)"`
   - `.pair(l, r, _)` → `"\(l + 1)–\(r + 1) / \(totalCount)"` (LTR example: `"1–2 / 10"`, RTL example: `"2–1 / 10"`).

## C2. Directional Input Contracts

### Horizontal Navigation (`←` / `→`, Outer Edge Clicks, Horizontal Scroll Wheel)
| Input | LTR (`leftToRight`) | RTL (`rightToLeft`) |
|-------|---------------------|---------------------|
| `←` key | Previous spread | Next spread |
| `→` key | Next spread | Previous spread |
| Left outer 15% click (at fit zoom, enabled) | Previous spread | Next spread |
| Right outer 15% click (at fit zoom, enabled) | Next spread | Previous spread |
| Horizontal wheel left (`deltaX < 0` / scroll left) | Previous spread | Next spread |
| Horizontal wheel right (`deltaX > 0` / scroll right) | Next spread | Previous spread |

### Vertical Navigation (`↑` / `↓`, Vertical Scroll Wheel)
- When `viewMode == .singleImage` and **not** zoomed beyond fit (`!isZoomedBeyondFit`):
  - `↑` / scroll up → **Previous spread** (both LTR and RTL).
  - `↓` / scroll down → **Next spread** (both LTR and RTL).
- When zoomed beyond fit (`isZoomedBeyondFit == true`):
  - `↑` / `↓` preserve existing vertical pan (`panUp` / `panDown`).
- When in browser mode (`viewMode == .browser`):
  - `↑` / `↓` preserve existing `rowUp` / `rowDown`.

## C3. Rendering & Decode Safety Contract

- Single/solo spreads MUST use the existing `ImageCanvasView` / `VideoCanvasView` path unchanged.
- Paired spreads MUST display both pages side-by-side (`spacing: 0`) scaled proportionally to equal shared viewport height with zero cropping, distortion, or overlap, horizontally centered together.
- Concurrent dual-page decode tasks MUST carry `session.generation`; completions where `completionGeneration != session.generation` MUST be discarded.
- Decoded cache MUST remain bounded at `<= 8` entries (`ResourceLimits.maxAllowedDecodedCacheEntries`).
- Every new user-facing string MUST exist in both `ko.lproj/Localizable.strings` and `en.lproj/Localizable.strings`, and active spread page numbers/controls MUST be exposed to VoiceOver.

## C4. Persistence Contract

- New `AppSettings` keys (`pageLayoutMode`, `readingDirection`, `spreadPairingOffset`) MUST decode with `decodeIfPresent ?? default` (`single`, `leftToRight`, `oddEven`) so legacy settings files never fail validation.
- All three options live in `SessionViewOptions` so multiple tabs/windows maintain independent view state.
