# Feature Specification: Persistent Bottom Thumbnail Strip

**Feature Branch**: `010-thumbnail-strip`

**Created**: 2026-12-21

**Status**: Draft

**Input**: Real end-user feedback `U8` following merged `008-core-viewer-ux` and `009-xpc-decoder-isolation` (`main` @ `43b870d`): provide a crisp, fast bottom horizontal thumbnail strip with a persistent **"always show (never auto-hide)"** mode alongside optional auto-hide and hidden modes, respecting least-privilege App Sandbox, bounded memory caches, isolated XPC decoding, and `ko`/`en` localization.

## Clarifications

### Session 2026-12-21

- Q: How should individual thumbnails be decoded for the bottom strip? → A: Add a dedicated small-thumbnail request (`maxPixelSize: 160 px`) inside `DecoderService.xpc` to preserve strict Zero-Trust out-of-process isolation with low memory (~100 KB per thumbnail) (Option A).
- Q: Which keyboard shortcut and default bar height should the thumbnail strip use? → A: `⌥⌘T` cycling `alwaysShow` → `autoHide` → `hidden`, with `84 pt` strip height (`64×64 pt` thumbnails) (Option A).

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Persistent Horizontal Thumbnail Strip (Priority: P1)

As a macOS user browsing a folder of photos or manga pages, I want a bottom horizontal thumbnail strip that stays **pinned and visible at all times** by default (no frustrating unexpected auto-hide) and highlights the active image while allowing instant click-to-jump navigation.

**Why this priority**: Directly resolves real user complaint `U8` ("하단 썸네일 가로바가 언제부턴가 자동숨김으로 되어 있어서 써먹기 불편함") and dramatically improves everyday folder browsing ergonomics.

**Independent Test**: Open a folder containing multiple images, confirm the bottom thumbnail strip remains continuously visible while moving the pointer away, click any thumbnail to jump directly (cancelling stale in-flight main-image decodes), and verify the active thumbnail automatically scrolls into view when navigating with arrow keys.

**Acceptance Scenarios**:

1. **Given** a folder with multiple images is open and the thumbnail strip mode is set to **always show** (default), **When** the mouse cursor moves anywhere outside the bottom edge or remains idle, **Then** the thumbnail strip stays persistently visible without auto-hiding.
2. **Given** the thumbnail strip is visible, **When** the user clicks any thumbnail entry, **Then** the main viewer switches immediately to that image (cancelling superseded decodes) and highlights the clicked thumbnail.
3. **Given** the user navigates using left/right arrow keys, wheel navigation, or slideshow, **When** the active image index changes, **Then** the thumbnail strip highlights and smoothly keeps the active thumbnail visible inside the horizontal scroll viewport.

---

### User Story 2 - Configurable Strip Visibility Modes (`alwaysShow`, `autoHide`, `hidden`) (Priority: P1)

As a user who alternates between focused reading and rapid folder browsing, I want a clear setting and menu/shortcut toggle (`⌘T` or `⌥⌘T`) to choose between **always show** (default), **auto-hide** (reveal on bottom-edge hover), and **hidden**, persisted safely across launches.

**Why this priority**: Keeps the persistent bottom bar usable for everyone while allowing minimalist full-canvas viewing or immersive fullscreen reading without unexpected auto-hide behavior.

**Independent Test**: Switch between `alwaysShow`, `autoHide`, and `hidden` in both Settings and the View menu; confirm immediate UI response, verify `alwaysShow` never hides, verify `autoHide` reveals on bottom-edge hover, and verify the selection persists atomically in `AppSettings` (backward-compatible `schemaVersion = 1`).

**Acceptance Scenarios**:

1. **Given** the user switches the thumbnail strip mode in Settings or the View menu, **When** the preference changes, **Then** the viewer applies the new mode immediately without restarting.
2. **Given** the user restarts the app after choosing a thumbnail strip mode, **When** `settings.json` loads, **Then** the saved mode is restored safely (defaulting legacy `007`–`009` settings JSON files without the field to `alwaysShow`).
3. **Given** the app is in `singleFile` mode (no folder grant), **When** the thumbnail strip is visible, **Then** it displays only the current single authorized file (never unauthorized sibling files).

---

### User Story 3 - Fast, Bounded, Zero-Trust Thumbnail Loading (Priority: P2)

As a user opening large local or network (SMB/NAS) folders with hundreds or thousands of images, I want thumbnails to load lazily only for visible items—never blocking the first full-size image, never overflowing memory, and always keeping untrusted parsing isolated.

**Why this priority**: Naive eager thumbnailing would stall network folders (regressing `008` `FR-015`) and spike memory beyond `ResourceLimits`.

**Independent Test**: Open a folder with many images (including mixed orientations and a corrupt/disguised file); verify only visible thumbnails request decoding, the cache remains strictly bounded, the corrupt entry shows a safe placeholder without crashing, and no raw host paths leak in accessibility labels or UI.

**Acceptance Scenarios**:

1. **Given** a large folder is opened, **When** the bottom thumbnail strip renders, **Then** thumbnails are requested lazily only for entries near/in the visible horizontal viewport and superseded off-screen requests are cancelled cleanly.
2. **Given** a folder contains a disguised scriptable file (`SVG`/`PDF`/`HTML`) or corrupt image, **When** its thumbnail is requested, **Then** it fails closed with a safe localized placeholder without crashing the strip or the main viewer.
3. **Given** the user scrolls across hundreds of images, **When** thumbnail bitmaps accumulate, **Then** memory remains strictly bounded via an explicit LRU thumbnail cache (no unbounded memory growth).

---

### Edge Cases

- **Immersive fullscreen mode**: When entering fullscreen (`⌃⌘F` / `F` / double-click), respect the selected mode (`alwaysShow` keeps the strip docked unobtrusively unless hidden by user toggle; `autoHide` reveals on bottom-edge hover; `hidden` stays hidden).
- **Narrow portrait monitor (`<= 900 pt`) & sidebar open (`220 pt`)**: The thumbnail strip must shrink gracefully inside the remaining canvas width without overflowing or clipping controls (`NSHostingView` layout-bounds test required per Constitution Principle III).
- **Rotated/EXIF images**: Thumbnails reflect EXIF auto-orientation (`1`–`8`) consistently with the main canvas while view-only manual rotation (`⌘R`) applies only to the main canvas view.
- **Disposed/stale cache entries & memory pressure**: Thumbnail LRU cache must enforce strict entry and byte ceilings and discard stale results when switching folders.
- **Path redaction & bilingual parity**: Thumbnail tooltips/accessibility labels must display sanitized basenames only (never full host directory paths) and all new menu/settings labels must exist in both `ko.lproj` and `en.lproj`.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The viewer MUST provide an `84 pt` horizontal bottom thumbnail strip (`64×64 pt` thumbnails) displaying thumbnails for the active session's authorized entries, defaulting to **`alwaysShow`** (never auto-hiding unexpectedly).
- **FR-002**: Users MUST be able to switch the thumbnail strip visibility mode among **`alwaysShow`**, **`autoHide`** (reveal on bottom-edge hover), and **`hidden`** via both Settings and the View menu command (**`⌥⌘T`** cycling `alwaysShow` → `autoHide` → `hidden`), applying immediately without restart.
- **FR-003**: The thumbnail strip visibility preference MUST persist atomically in `AppSettings` (`schemaVersion = 1`, backward-compatible optional field defaulting legacy JSON and unknown strings safely to `alwaysShow`).
- **FR-004**: In `singleFile` mode, the thumbnail strip MUST display only the single authorized file (never sibling files until explicit parent-folder consent is granted).
- **FR-005**: Thumbnail loading MUST be lazy and viewport-driven (only requesting visible/nearby items, capped at **max `2` concurrent in-flight thumbnail requests** so large or SMB/NAS folders never saturate the helper or network), cancellable when scrolling away or switching folders, and MUST NOT delay the first main-image display. On **local volumes only** (`volumeIsLocalKey == true`), once the main image and visible thumbnails finish loading, the strip MAY perform a **bounded idle lookahead prefetch (`±6` entries around the active index, max `1` concurrent task at `.utility` priority)** that yields/cancels immediately on navigation or scrolling; remote SMB/NAS volumes MUST disable prefetching automatically.
- **FR-006**: Thumbnail decoding MUST route through a dedicated bounded small-thumbnail request (`maxPixelSize: 160 px`) inside `DecoderService.xpc` using an **isolated thumbnail failure boundary** (never invalidating or blocking the active main-image decode connection when a corrupt thumbnail fails), enforcing `MagicByteSniffer`, concrete leaf UTIs, `kCGImageSourceShouldCache: false`, `kCGImageSourceCreateThumbnailWithTransform: true` (EXIF `1`–`8`), non-RGB (`Gray`/`CMYK`) → `sRGB` conversion, `64`-byte aligned `IOSurface` stride, `ResourceLimits`, and `IOSurfaceValidator`, failing closed to a neutral placeholder on corrupt or hostile payloads without crashing.
- **FR-007**: Decoded thumbnails MUST be stored in a strictly bounded LRU cache (e.g., `<= 64` small thumbnails, bounded byte budget) separate from the main full-resolution `<= 8` decoded image cache so memory never grows unboundedly.
- **FR-008**: Clicking a thumbnail MUST jump immediately to that image (cancelling superseded main-image decodes), and navigating via keyboard/wheel/slideshow MUST highlight and scroll the active thumbnail into view automatically.
- **FR-009**: All thumbnail strip UI strings, mode names, accessibility labels, and placeholders MUST be localized in both Korean (`ko`) and English (`en`) with `100%` key parity, redact full host paths, and pass automated `NSHostingView` layout-bounds/non-clipping checks (`Constitution III`).
- **FR-010**: All work MUST preserve zero external Swift package dependencies, Swift 6 strict concurrency, TDD (Red-Green-Refactor), passing isolated `TSan`/`ASan` runs, and Constitution `v4.2.0` (`read-only` App Sandbox, `DecoderService.xpc` standalone sandbox, `otool -L` gate).

### Key Entities

- **ThumbnailStripMode**: Enum (`alwaysShow` default, `autoHide`, `hidden`) representing the user-selected strip visibility policy.
- **ThumbnailCacheKey**: Value combining the unique entry identity (sanitized whenever printed) and target pixel bucket so thumbnails can be evicted deterministically.
- **ThumbnailItemState**: Observable state per entry (`idle`, `loading`, `ready`, `failedPlaceholder`).

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: In `alwaysShow` mode (default), the bottom thumbnail strip remains visible 100% of the time regardless of pointer movement or idle duration.
- **SC-002**: Switching between `alwaysShow`, `autoHide`, and `hidden` applies immediately and persists across app restarts; legacy `settings.json` files without the new field load cleanly as `alwaysShow`.
- **SC-003**: Opening a large folder (e.g., 1,000+ entries) requests thumbnails only for visible/nearby items and never blocks initial display of the first image.
- **SC-004**: 100% of hostile/corrupt thumbnail test inputs fail closed to a safe placeholder without crashing or leaking host paths, and the thumbnail LRU cache never exceeds its configured entry ceiling.
- **SC-005**: `swift test` (including `NSHostingView` layout-bounds tests for narrow portrait + landscape widths), isolated `TSan`/`ASan` runs, packaging/bundle verification (`DecoderService.xpc` + `otool -L`), Launch Services E2E, and `ko`/`en` governance checks all pass cleanly.

## Assumptions

- Built on top of merged `main` @ `43b870d` (Constitution `v4.2.0`; **no constitution amendment required** because `010-thumbnail-strip` remains strictly `user-selected.read-only`).
- Target platform remains Apple Silicon (`arm64`) `macOS 15 (Sequoia)+`; `iOS` remains lower priority / pending verification.
- Deferred backlog items remain out of scope for `010-thumbnail-strip`: trash deletion + Del dialog arrow keys (`U7`/`U10b` — requires Constitution `v4.3.0` amendment from `read-only` to `read-write`) and `.zip`/`7z` archives (`U1`/`U10a`).
