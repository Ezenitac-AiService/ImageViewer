# Feature Specification: Two-Page Spread View

**Feature Branch**: `020-two-page-spread-view`

**Created**: 2026-12-26

**Status**: Draft

**Input**: User description: "새 기능 브랜치 생성하고, 새 기능은, 가로가 넓은 화면일때에, 2페이지 보기 기능이야. 좌->우 흐름 / 좌<-우 흐름 을 선택할 수 있어야 하고, 짝 지은 2개 페이지를 맞추기 위해서 홀수페이지 + 짝수 페이지로 할것인지, 한페이지를 밀어서 짝수페이지 + 홀수 페이지로 할것인지, 이 두가지 조건이 조합되서 총 4가지 케이스가 있겠지? 타당성 검토하고, 스펙 작성해줘"

## Clarifications

### Session 2026-12-26

- Q: In Right-to-Left (RTL) mode, should Left/Right keyboard arrow keys (`←` / `→`) reverse to match reading direction? → A: Yes — Left/Right arrow keys follow the active reading direction (LTR: `←` = previous, `→` = next; RTL: `←` = next, `→` = previous). In addition, when at fit zoom (not zoomed beyond fit), Up/Down arrow keys (`↑` / `↓`) provide direction-independent spread navigation (`↑` = previous spread, `↓` = next spread) in both LTR and RTL modes; existing pan behavior when zoomed beyond fit is preserved unchanged.
- Q: What viewport aspect ratio threshold should trigger two-page viewing in "Auto When Wide" mode? → A: `viewportWidth / viewportHeight >= 1.2` (clearly landscape viewport); below `1.2`, Auto When Wide falls back to single-page view.
- Q: How should animated images (GIF/WebP/HEICS) be displayed in two-page mode? → A: Always displayed solo (centered), the same rule as videos, to avoid dual animation memory/CPU overhead and frame-timing mismatches.
- Q: After an embedded wide landscape (merged double-page) image is displayed solo, should subsequent pages keep the fixed file-index parity or resume pairing immediately after it? → A: Keep the selected Odd+Even / Shifted Even+Odd rule as the baseline, but when an image is unambiguously identified as a merged double-page spread (e.g., landscape `width > height` with a clearly wider aspect ratio relative to surrounding single pages so pairing would distort the scale), display it solo and resume 2-page pairing cleanly starting immediately after that solo spread. Manual "Shift Page Pairing" remains available at any time to adjust edge cases.
- Q: What should the default `PageLayoutMode` be on first launch or for new windows/tabs with no saved preference? → A: `Single Page` (safe opt-in default; users can switch to `Auto When Wide` or `Two-Page Spread` and persist it as their default).
- Q: In Right-to-Left (RTL) mode, how should scroll-wheel navigation behave? → A: Vertical scroll wheel stays consistent regardless of reading direction (scroll down = next spread, scroll up = previous spread), while horizontal scroll wheel follows the active reading direction (LTR: right = next, left = previous; RTL: left = next, right = previous), matching the keyboard arrow rules.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - View Two Pages Side-by-Side Across All Four Combinations (Priority: P1)

A reader viewing a sequence of portrait images (such as a comic, manga, scanned book, or photo album inside a folder or archive) on a wide viewport wants to display two consecutive pages side-by-side instead of a single page with wide unused margins. To match different publishing conventions, the reader selects both a **reading direction** (Left-to-Right or Right-to-Left) and a **page pairing offset** (Odd+Even or Shifted Even+Odd / Cover-First), producing all four valid combinations:

| Case | Reading Direction | Page Pairing (1-based) | Example Spreads (`[Left \| Right]`) | Typical Use Case |
|------|-------------------|------------------------|-------------------------------------|------------------|
| 1 | Left-to-Right (LTR) | Odd + Even (offset `0`) | `[1 \| 2]`, `[3 \| 4]`, `[5 \| 6]` | Western books, documents, no separate cover |
| 2 | Left-to-Right (LTR) | Shifted / Even + Odd (offset `1`) | `[1]` (cover), `[2 \| 3]`, `[4 \| 5]`, `[6 \| 7]` | Western books or PDFs exported as images with a front cover |
| 3 | Right-to-Left (RTL) | Odd + Even (offset `0`) | `[2 \| 1]`, `[4 \| 3]`, `[6 \| 5]` | Manga / vertical-text books without a separate cover |
| 4 | Right-to-Left (RTL) | Shifted / Even + Odd (offset `1`) | `[1]` (cover), `[3 \| 2]`, `[5 \| 4]`, `[7 \| 6]` | Manga / comics with a front cover on page 1 |

**Why this priority**: The four-case spread layout is the core value proposition requested by the user. Without correct side-by-side ordering and pairing across all four combinations, the feature does not solve the reading problem.

**Independent Test**: Open a folder or archive containing at least 6 numbered portrait images on a wide viewport, switch between each of the four combinations, and verify that the left slot and right slot always display the exact expected page numbers in the expected order (including page 1 shown alone in offset `1` cases).

**Acceptance Scenarios**:

1. **Given** a 6-page folder open in two-page mode starting at page 1 with LTR and Odd+Even (`offset 0`), **When** the viewport is wide, **Then** page 1 is displayed on the left and page 2 is displayed on the right (`[1 | 2]`).
2. **Given** the same 6-page folder with LTR and Shifted Even+Odd (`offset 1`), **When** viewing page 1, **Then** page 1 is displayed alone; **When** advancing to the next spread, **Then** page 2 is on the left and page 3 is on the right (`[2 | 3]`).
3. **Given** the same 6-page folder with RTL and Odd+Even (`offset 0`), **When** viewing page 1, **Then** page 2 is displayed on the left and page 1 is displayed on the right (`[2 | 1]`).
4. **Given** the same 6-page folder with RTL and Shifted Even+Odd (`offset 1`), **When** viewing page 1, **Then** page 1 is displayed alone; **When** advancing to the next spread, **Then** page 3 is on the left and page 2 is on the right (`[3 | 2]`).
5. **Given** any active two-page spread showing pages `N` and `N+1`, **When** the user toggles the reading direction between LTR and RTL, **Then** the left and right pages swap positions immediately without losing the current reading position.
6. **Given** any active two-page spread, **When** the user toggles the pairing offset between Odd+Even and Shifted Even+Odd, **Then** the pairing shifts by 1 page immediately while keeping the current anchor page visible in the resulting spread.

---

### User Story 2 - Navigate Spreads Intuitively by Reading Direction (Priority: P2)

A reader wants forward and backward navigation (keyboard arrows, toolbar/menu actions, scroll wheel, and outer edge clicks) to move cleanly from one spread to the next without repeating or skipping pages, and to respect the chosen reading direction so moving "into" the book always feels natural.

**Why this priority**: Side-by-side rendering alone becomes frustrating if pressing Next only advances by 1 page (showing duplicates) or if edge clicks go the wrong way in RTL manga mode.

**Independent Test**: On a 7-page folder across all four cases, step forward from the first spread to the last and backward to the first, asserting every visited spread sequence matches the table in User Story 1 with zero skipped or repeated pages.

**Acceptance Scenarios**:

1. **Given** a 6-page folder in LTR + Odd+Even showing `[1 | 2]`, **When** the user invokes "Next Page/Spread", **Then** the viewer advances directly to `[3 | 4]`.
2. **Given** a 7-page folder in LTR + Shifted Even+Odd showing `[1]` (cover), **When** the user invokes "Next Page/Spread", **Then** the viewer advances to `[2 | 3]`, then `[4 | 5]`, then `[6 | 7]`.
3. **Given** a spread `[3 | 4]` in either direction, **When** the user invokes "Previous Page/Spread", **Then** the viewer moves back to `[1 | 2]` (Odd+Even) or `[2 | 3]` (Shifted Even+Odd).
4. **Given** RTL reading direction is active and edge-click navigation is enabled at fit zoom, **When** the user clicks the left outer edge, **Then** the viewer advances to the **next** spread (following RTL flow); **When** the user clicks the right outer edge, **Then** the viewer returns to the **previous** spread.
5. **Given** RTL reading direction is active, **When** the user presses `←`, **Then** the viewer advances to the **next** spread; **When** the user presses `→`, **Then** the viewer returns to the **previous** spread.
6. **Given** either LTR or RTL reading direction is active and the viewer is at fit zoom (not zoomed beyond fit), **When** the user presses `↓`, **Then** the viewer advances to the **next** spread; **When** the user presses `↑`, **Then** the viewer returns to the **previous** spread. When zoomed beyond fit, `↑` / `↓` continue to pan vertically unchanged.
7. **Given** a user needs to fix a misaligned pair mid-book, **When** the user invokes the single-page offset shift action ("Shift Page Pairing"), **Then** the pairing toggles between Odd+Even and Shifted Even+Odd without leaving the current anchor page.
8. **Given** the viewer is on the final single trailing page of an odd-count sequence (for example page 5 of 5 in Odd+Even mode), **When** the user navigates next, **Then** existing folder/archive boundary behavior (stop or advance to sibling container) is preserved unchanged.

---

### User Story 3 - Automatic Wide-Viewport Activation and Wide-Image Safety (Priority: P2)

A reader resizes a window between a wide landscape monitor (or fullscreen) and a narrow portrait window (or half-screen split), and reads books that occasionally contain already-joined double-page landscape illustrations. The viewer should use two-page spread mode only when the viewport is wide enough to benefit from it, and should display wide landscape images alone so they are never squashed side-by-side.

**Why this priority**: The user specifically requested two-page viewing "when the screen is wide." Automatic adaptation across window resizing and embedded double-page spreads prevents cramped, unreadable layouts.

**Independent Test**: Enable automatic two-page mode, resize the viewer window between wide (landscape) and narrow (portrait) dimensions, and step across a mixed sequence containing portrait pages and a wide landscape double-page spread. Verify that narrow windows fall back to single-page view and wide landscape images display alone without corrupting the pairing of subsequent portrait pages.

**Acceptance Scenarios**:

1. **Given** "Auto Two-Page When Wide" mode is active, **When** the viewport aspect ratio is wide (`viewportWidth / viewportHeight >= 1.2`), **Then** the viewer displays two-page spreads for eligible portrait images.
2. **Given** "Auto Two-Page When Wide" mode is active and the viewer displays `[3 | 4]`, **When** the user resizes the window so its aspect ratio drops below `1.2` (`viewportWidth / viewportHeight < 1.2`), **Then** the viewer falls back to displaying a single page (keeping the anchor page visible) without losing the selected direction or offset settings.
3. **Given** a sequence where page 1 is portrait, page 2 is already wide landscape (`width > height`, clearly wider than surrounding single pages), and pages 3–4 are portrait, **When** viewing in two-page mode, **Then** page 2 is displayed alone as a single full-width spread, and pages 3–4 resume pairing cleanly starting right after page 2 (`[3 | 4]`).
4. **Given** a sequence containing a video item among images, **When** the video becomes the current item in two-page mode, **Then** the video is displayed alone without pairing it next to an image.

---

### User Story 4 - Controls, Persistence, Localization, and Accessibility (Priority: P3)

A reader wants clear, discoverable controls to pick the page view mode (Single, Two-Page, Auto When Wide), reading direction (LTR / RTL), and pairing offset (Odd+Even / Shifted Even+Odd), with choices remembered per window/tab and announced properly in Korean, English, and VoiceOver.

**Why this priority**: Ensures the feature integrates seamlessly with existing ImageViewer per-tab view options, localization parity, and accessibility standards without surprising existing users.

**Independent Test**: Change spread settings in one tab/window while a second tab/window stays in single-page mode; verify independent state, verify settings persist across restart when default settings are updated, verify Korean and English UI labels exist and match, and verify VoiceOver labels accurately describe the active spread (e.g., "Pages 2 and 3 of 10").

**Acceptance Scenarios**:

1. **Given** two open tabs or windows, **When** the user switches Tab A to Two-Page RTL Shifted mode, **Then** Tab B remains in its own page view mode independently.
2. **Given** the user sets page view mode, reading direction, or pairing offset, **When** the app reloads saved settings, **Then** those validated defaults are restored for new windows/tabs, and missing/unknown fields from older settings files safely fall back to defaults (Single Page, LTR, Odd+Even).
3. **Given** the user switches UI language between Korean (`ko`) and English (`en`), **When** viewing menus, toolbar controls, or settings panes, **Then** every label, tooltip, and status indicator appears in the selected language with no clipping or missing keys.
4. **Given** VoiceOver is active on a spread showing pages 2 and 3 of 12, **When** the spread changes or focus lands on the view controls, **Then** VoiceOver announces both displayed page numbers (or the solo page number) and the current layout/direction/offset state.

---

### Edge Cases

- **Single-file access mode** (only 1 image authorized): Two-page mode MUST degrade gracefully to displaying that single image without errors or empty ghost slots.
- **Empty folder or archive**: Shows the existing empty-canvas message unchanged.
- **Odd total page count**:
  - In Odd+Even (`offset 0`) with 5 pages: `[1 | 2]`, `[3 | 4]`, `[5]` (last page solo).
  - In Shifted Even+Odd (`offset 1`) with 4 pages: `[1]` (cover solo), `[2 | 3]`, `[4]` (last page solo).
- **Solo page placement/alignment**: When a single page is shown in two-page mode (cover page 1 in offset `1`, trailing last page, wide landscape image, or video), it MUST be horizontally centered cleanly rather than leaving an awkward empty half-screen slot.
- **Different image heights/aspect ratios in a pair**: When two portrait pages in a spread have slightly different aspect ratios, both pages MUST be scaled proportionally to fit the shared spread viewport height without cropping, stretching, or overlapping.
- **Animated images (GIF/HEICS/WebP) and mixed media (video)**: Both video items and animated multi-frame images (`frameCount > 1`) MUST always display solo (centered), without pairing them next to another item.
- **Very high-resolution images & memory safety**: Decoding two full-resolution images simultaneously MUST respect existing per-file pixel limits, `IOSurface` validation, standalone XPC decoder isolation, and bounded cache capacity (`<= 8` entries). No decoding retry loops or unbounded memory growth are permitted.
- **Thumbnail strip & info overlay**: The thumbnail strip MUST remain synchronized with the active anchor page, and the current-page indicator MUST clearly reflect both visible pages (e.g., `2–3 / 10` in LTR or `3–2 / 10` in RTL, or `1 / 10` when solo).
- **Zoom, pan, and rotation**: Fitting to window fits the combined spread inside the viewport. Manual zoom and pan operate on the combined spread cohesively. View-only 90° rotation rotates the spread presentation safely without mutating files.
- **Rapid navigation / out-of-order decoding**: If the user flips rapidly through spreads, stale decode completions from earlier spreads MUST be ignored using generation/version checks so a slow page from spread 1 never overwrites spread 4.
- **Non-wide viewport transition**: Resizing a window back and forth across the wide/narrow threshold MUST preserve the anchor page and never cause layout crashes or blank frames.
- **Browser mode active**: Two-page spread settings apply to single-image/reading canvas mode only; switching to thumbnail browser mode continues to render the browser grid/waterfall/justified layout unchanged.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: System MUST support three page layout modes for image viewing: **Single Page** (default), **Two-Page Spread** (always attempt pairing), and **Auto When Wide** (automatically use two-page pairing when `viewportWidth / viewportHeight >= 1.2`, otherwise display single page).
- **FR-002**: System MUST support two reading directions for two-page spreads: **Left-to-Right (LTR)** (`[earlier page | later page]`) and **Right-to-Left (RTL)** (`[later page | earlier page]`).
- **FR-003**: System MUST support two page pairing offsets (1-based page numbering): **Odd + Even (offset `0`)** producing pairs `(1,2), (3,4), (5,6), ...`, and **Shifted / Cover-First (offset `1`)** producing `(1 solo), (2,3), (4,5), (6,7), ...`.
- **FR-004**: System MUST correctly combine Reading Direction (FR-002) and Page Pairing Offset (FR-003) into all four distinct spread arrangements:
  1. LTR + Odd+Even: `[1 | 2]`, `[3 | 4]`, `[5 | 6]`
  2. LTR + Shifted: `[1]`, `[2 | 3]`, `[4 | 5]`, `[6 | 7]`
  3. RTL + Odd+Even: `[2 | 1]`, `[4 | 3]`, `[6 | 5]`
  4. RTL + Shifted: `[1]`, `[3 | 2]`, `[5 | 4]`, `[7 | 6]`
- **FR-005**: System MUST resolve any valid anchor index deterministically to its spread (left item, right item, or solo item) such that changing reading direction or pairing offset keeps the anchor page visible in the resulting spread.
- **FR-006**: System MUST advance and rewind by the full displayed spread (2 pages for paired spreads, 1 page for solo spreads) on standard Next/Previous navigation actions so pages are neither skipped nor shown twice in consecutive spreads.
- **FR-007**: System MUST provide a quick action (e.g., menu/toolbar/shortcut) to toggle the pairing offset by one page ("Shift Page Pairing") during active reading so users can realign mismatched spreads immediately.
- **FR-008**: In RTL reading direction, horizontal navigation MUST follow the reading flow: clicking the left outer edge (when edge-click navigation is enabled at fit zoom), pressing `←`, and scrolling left horizontally MUST advance to the next spread, while clicking the right outer edge, pressing `→`, and scrolling right horizontally MUST return to the previous spread; LTR preserves left/`←`/scroll-left = previous and right/`→`/scroll-right = next. Vertical navigation (`↑` / `↓` when viewing at fit zoom, and vertical scroll-wheel navigation) MUST stay consistent regardless of reading direction (`↑`/scroll-up = previous spread, `↓`/scroll-down = next spread); when zoomed beyond fit, `↑` / `↓` preserve vertical pan behavior unchanged.
- **FR-009**: System MUST display an item alone (centered solo spread) when:
  - only one file is available (single-file mode or 1-item folder),
  - the item is page 1 under Shifted (`offset 1`) pairing,
  - the item is an unpaired trailing last page,
  - the item is unambiguously identified as a wide/merged double-page image (display `width > height`, clearly wider than surrounding single pages so pairing would cause obvious scale mismatch) or its natural pair partner is one,
  - the item is a non-image media item (such as video) or an animated multi-frame image (`frameCount > 1`), or its natural pair partner is one of those, or
  - the viewport is not wide (`viewportWidth / viewportHeight < 1.2`) when in Auto When Wide mode.
  After a solo merged double-page image (or other interrupted solo item), subsequent eligible portrait pages resume 2-page pairing cleanly starting at the next eligible page, while preserving manual "Shift Page Pairing" (FR-007) for any layout where automatic alignment differs from the book's convention.
- **FR-010**: System MUST scale both pages in a paired spread proportionally so neither page is cropped, distorted, or overlapped, and both remain centered together inside the viewport.
- **FR-011**: System MUST validate and decode both pages in a spread through the existing isolated decoding pipeline and bounded LRU cache (`<= 8` entries), rejecting stale out-of-order completions via generation versioning.
- **FR-012**: System MUST store page layout mode, reading direction, and pairing offset independently per window/tab in session view options, and persist default values atomically inside the existing bounded settings file (`<= 64 KB`) with safe fallback defaults for legacy files (`Single Page`, `LTR`, `Odd+Even`).
- **FR-013**: System MUST expose complete Korean (`ko`) and English (`en`) localized labels, tooltips, and status indicators for all new view modes, directions, pairing offsets, and actions, and announce active spread page numbers and control states to VoiceOver.
- **FR-014**: System MUST update the active spread indicator in the UI to reflect both visible page numbers in reading order (e.g., `1–2 / 10` for LTR, `2–1 / 10` for RTL) or the single page number (`1 / 10`) when displayed solo.

### Key Entities

- **PageLayoutMode**: Enum representing the viewer's page presentation setting: `single`, `twoPage`, or `autoWhenWide`.
- **ReadingDirection**: Enum representing horizontal page flow within a spread: `leftToRight` (LTR) or `rightToLeft` (RTL).
- **SpreadPairingOffset**: Enum representing how pages are grouped into pairs: `oddEven` (`offset 0`, pages `1–2, 3–4, ...`) or `shiftedEvenOdd` (`offset 1`, cover `1`, then `2–3, 4–5, ...`).
- **PageSpread**: Pure value representing what is currently displayed for a given anchor index, item list, viewport orientation, and spread settings: either `.solo(index: Int)` or `.pair(leftIndex: Int, rightIndex: Int, anchorIndex: Int)`.
- **SpreadPlanner**: Pure, deterministic domain function computing the current `PageSpread`, next spread anchor index, and previous spread anchor index from item metadata (dimensions, media kind), viewport aspect ratio, and spread configuration.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: 100% of the four Reading Direction × Pairing Offset combinations produce the exact expected `[Left | Right]` or `[Solo]` page ordering across odd-count, even-count, 1-item, and mixed portrait/landscape sequences in automated tests.
- **SC-002**: Navigating forward from page 1 to the end and backward to page 1 visits every page in the sequence exactly once per direction with zero skipped pages and zero repeated adjacent pairs.
- **SC-003**: Toggling Reading Direction or Pairing Offset updates the displayed spread within 100 ms when the target pages are already cached, while keeping the current anchor page visible in 100% of cases.
- **SC-004**: Resizing the window across the `1.2` viewport aspect-ratio threshold in Auto When Wide mode transitions cleanly between two-page and single-page views with zero crashes, zero blank frames, and preserved anchor page.
- **SC-005**: Simultaneous two-page decoding stays strictly within the existing bounded cache cap (`<= 8` decoded entries) and existing per-file pixel/memory limits, with zero stale out-of-order frames overwriting the current spread.
- **SC-006**: 100% of new user-facing controls, menu entries, and status labels have synchronized Korean (`ko`) and English (`en`) strings and pass automated layout-bounds checks without clipping.

## Assumptions

- **Default for existing users**: `PageLayoutMode` defaults to `single`, `ReadingDirection` defaults to `leftToRight`, and `SpreadPairingOffset` defaults to `oddEven` so upgrading users see no unexpected layout changes until they opt in.
- **"Wide screen" threshold**: For `autoWhenWide`, a viewport is considered "wide" when `viewportWidth / viewportHeight >= 1.2` (with `viewportHeight > 0`). Viewports with ratio `< 1.2` display a single page.
- **Wide-image solo rule**: An image whose effective display width (after EXIF orientation and view-only rotation) exceeds its height (`width > height`) and is clearly wider than typical single pages in the sequence (so pairing it would require an obvious scale mismatch) is treated as a merged double-page spread and displayed solo. Subsequent eligible portrait pages resume 2-page pairing starting at the next eligible page; the exact aspect-ratio comparison tolerance will be validated and documented during `/speckit-plan`.
- **Existing decoding & security reuse**: Two-page spread view reuses the existing sandboxed XPC decoder service, `IOSurface` validation, format allowlist, and bounded `LRUDecodedCache` without introducing any new entitlements or in-process image parsing.
- **Zero-gap center seam**: Paired pages sit flush side-by-side with no large artificial margin by default (matching comic/book readers), ensuring continuous double-page artwork aligns cleanly across the seam.
- **Out of scope for v1**: Separate gutter/border styling presets, dual independent per-page zoom/pan, and printing or exporting paired spreads as a new image file are excluded from this initial specification.
- **Menu/shortcut assignment**: Exact keyboard shortcut keys will be finalized during `/speckit-plan` against existing menu shortcut uniqueness checks to avoid conflicts with existing navigation, zoom, rotation, and tab shortcuts.
