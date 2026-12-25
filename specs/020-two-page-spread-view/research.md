# Research & Architectural Decisions: Two-Page Spread View

**Feature**: `020-two-page-spread-view`
**Date**: 2026-12-26
**Method**: Direct codebase inspection of `Sources/ImageViewerCore/` and `Sources/ImageViewerMacApp/` (Constitution Principle V).

## D1. Spread Partitioning & Resume-After-Solo Algorithm

- **Decision**: Compute the canonical spread sequence `[PageSpread]` deterministically via a forward pass over `items` (`SpreadPlanner.buildSpreads`), respecting the active `SpreadPairingOffset` (`oddEven` or `shiftedEvenOdd`) and treating solo-required items (video, animated `frameCount > 1`, or wide/merged double-page spread) as `.solo(i)` before immediately resuming pairing at `i + 1`.
- **Rationale**: A single canonical partition guarantees that `nextAnchor` and `previousAnchor` are exact mathematical inverses (`prev(next(s)) == s`) with zero skipped pages and zero repeated adjacent pairs—even when a sequence contains arbitrary embedded double-page scans, videos, or animated GIFs. Re-running the partition when metadata updates (e.g., as image dimensions become known) is `O(n)` over integer structs (microseconds for thousands of items).
- **Alternatives considered**:
  - *Pure `O(1)` modulo parity only*: Cannot satisfy the clarified requirement (Q4) to resume pairing immediately after an unambiguous merged double-page spread without breaking backward navigation consistency.
  - *Stateful manual offset mutation on wide images*: Fragile when jumping to arbitrary pages or moving backward.

## D2. Merged Double-Page Spread Detection Heuristic

- **Decision**: Determine `isWideMergedSpread` using effective display dimensions (swapping width/height when combined EXIF orientation + view-only `quarterTurns` rotate by 90°/270°):
  1. If effective dimensions are unknown (`nil`), do **not** prematurely force solo; rely on the active pairing rule until dimensions arrive.
  2. When dimensions are known, compute `aspect = displayWidth / displayHeight`.
  3. An image is unambiguously a wide/merged spread if `aspect > 1.0` **and** either:
     - no portrait baseline exists yet among already-known neighboring items, OR
     - `aspect >= baselinePortraitAspect * 1.35` (where `baselinePortraitAspect` is the median aspect ratio of known portrait items `<= 1.0`, so a typical portrait page ~`0.7` yields threshold ~`0.95`, meaning any true merged double-page spread ~`1.4` comfortably clears it while slightly square pages do not false-trigger).
- **Rationale**: Uses zero extra decoding beyond metadata already retrieved by the XPC decoder / browser thumbnail scan, handles rotated scans properly, and avoids false positives on nearly-square single pages while unambiguously catching double-page comic/book spreads. Users retain manual `Shift Page Pairing` (`FR-007`) for any edge case.
- **Alternatives considered**:
  - *Always requiring full-folder scan before showing page 1*: Unacceptable latency and breaks single-file/large-folder startup performance.
  - *Hardcoded `aspect >= 1.5` only*: Misses double-page spreads scanned from wider-format books (e.g., `1.2`–`1.4` aspect ratio).

## D3. Dual-Page Rendering Composition

- **Decision**:
  - When `spread == .solo(index)`, keep the **exact existing** `ImageCanvasView` or `VideoCanvasView` path unchanged.
  - When `spread == .pair(leftIndex, rightIndex, _)`, render a new lightweight `SpreadCanvasView` that displays the two decoded pages side-by-side (`HStack(spacing: 0)`) at matched proportional display height inside a unified coordinate frame, applying shared `ViewTransform` (fit, zoom, pan, view-only rotation) and handling gestures, edge clicks, wheel events, and context menus over the **combined spread bounding rectangle**.
- **Rationale**: Zero regression risk for existing single-image, HDR, Metal, slideshow, and video paths. Avoids complex dual-texture Metal shader changes when two pages have different color spaces (e.g., sRGB left + Display P3 right) or different pixel dimensions. Reuses existing `ImageCanvasView` rendering fidelity and `CALayer` fallback on headless hosts.
- **Alternatives considered**:
  - *Composite both images into a single `MTLTexture` inside `MetalImageRenderer`*: Doubles memory temporarily during blit, breaks color-space isolation between differing source ICC profiles, and significantly increases complexity for `MPSImageLanczosScale` and rotation scratch buffers.

## D4. Concurrent Dual-Page Decoding & Bounded Cache Reuse

- **Decision**: Reuse `IsolatedDecoderClient` and `LRUDecodedCache` (existing cap `<= 8` entries, `ResourceLimits.maxAllowedDecodedCacheEntries`). Add secondary decoded image/surface state (`secondaryImage`, `secondarySurface`, `secondaryEntryID`) on `MacViewerModel`. Decode the anchor page and partner page concurrently inside the same session `generation`; drop any completion whose `generation != session.generation`.
- **Rationale**: Directly observed in `LRUDecodedCache.swift` (`capacity = 8`). Storing current spread (2) + next spread (2) + previous spread (2) uses 6 entries, leaving headroom within the existing cap without raising memory limits or changing XPC entitlements.
- **Alternatives considered**:
  - *Raising cache cap beyond 8*: Rejected because it violates existing `ResourceLimits.maxAllowedDecodedCacheEntries` governance.
  - *Sequential decode (anchor then wait then partner)*: Doubles perceived spread-turn latency.

## D5. Navigation Direction & Shortcut Mapping

- **Decision**:
  - Add `readingDirection: ReadingDirection = .leftToRight` parameter to `EdgeClickZone.action(...)` (preserving backward compatibility for existing callers/tests).
  - Add horizontal wheel helper (`WheelInputRouter.routeHorizontal(...)`) where LTR maps `deltaX < 0` (scroll left) / `deltaX > 0` (scroll right) to previous/next, and RTL reverses them; vertical `route(deltaY:...)` stays unchanged (`down = next, up = previous`).
  - Keep `←` / `→` in `ViewerCommands.swift` mapped via `model.navigateHorizontal(.left / .right)` (LTR: `←` prev, `→` next; RTL: `←` next, `→` prev).
  - Wire plain `↑` / `↓` in single/spread view at fit zoom (`!isZoomedBeyondFit`) to `model.navigateVertical(.up / .down)` (always `↑` prev spread, `↓` next spread). Preserve existing `panUp`/`panDown` when zoomed beyond fit and `rowUp`/`rowDown` in browser mode.
  - Add View submenu **"Page Spread"** with shortcut `⌥⌘P` for `Shift Page Pairing` (verified non-conflicting against `ViewerCommands.swift` where existing `⌘`/`⌥` combos are `o,t,z,f,[,],↑,l,i,+,-,0,1,r,e,k,g,←,→`, and will be asserted by `MenuShortcutUniquenessTests`).
- **Rationale**: Directly observed in `ShortcutGate.swift` (lines 95–108) and `ViewerCommands.swift` (lines 80–177). Matches every clarified user decision cleanly without disturbing existing shortcuts.

## D6. Persistence & Per-Tab View Options

- **Decision**: Add `pageLayoutMode: PageLayoutMode`, `readingDirection: ReadingDirection`, and `spreadPairingOffset: SpreadPairingOffset` to both `SessionViewOptions` (per-window/tab state) and `AppSettings` (defaults persisted atomically in JSON `<= 64 KB` using `decodeIfPresent ?? default`: `.single`, `.leftToRight`, `.oddEven`).
- **Rationale**: Directly matches `SessionViewOptions.swift` (`overlay(on:)`, `adopt(changesFrom:to:)`) and `SettingsStore.swift` backward-compatible decoding pattern established in features `017`–`019`.

## Observed Codebase Evidence

- `Sources/ImageViewerCore/Session/LRUDecodedCache.swift`: Bounded actor cache with `maxAllowedDecodedCacheEntries = 8`.
- `Sources/ImageViewerCore/Session/SessionViewOptions.swift`: Per-window/tab options struct with `init(defaults:)`, `overlay(on:)`, and `adopt(changesFrom:to:)`.
- `Sources/ImageViewerCore/Navigation/ShortcutGate.swift`: Single gate for `GalleryCommand`; `panUp`/`panDown` only allowed when `viewMode == .single && isZoomedBeyondFit`.
- `Sources/ImageViewerCore/Input/EdgeClickZone.swift`: Outer `15%` click zone, single view and fit zoom only.
- `Sources/ImageViewerCore/Input/WheelInputRouter.swift`: `deltaY`-only routing with `WheelNavigationDebouncer`.
- `Sources/ImageViewerMacApp/App/ViewerCommands.swift`: Menu commands using SwiftUI `Commands` with `MenuShortcutUniquenessTests`.
- `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`: Instantiates `ImageCanvasView` in single-image reading mode (~line 1639).
- `Sources/ImageViewerMacApp/App/GallerySettingsSection.swift`: Pattern for Settings sections using `AppSettingsHub` bindings and `.fixedSize(horizontal: false, vertical: true)`.
