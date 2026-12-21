# Feature Specification: Core macOS Viewer UX & Interaction Completion

**Feature Branch**: `008-core-viewer-ux`

**Created**: 2026-12-21

**Status**: Ready for Planning

**Input**: Core viewer UX completion following `007-macos-native-refactor` (prioritized ahead of XPC helper decoder isolation): trackpad pinch zoom/pan, in-window drag-and-drop, fullscreen toggle, EXIF auto-orientation, and image list/info HUD.

## Clarifications

### Session 2026-12-21

- Q: Should view-only rotation and zoom/pan reset or persist when navigating to another image? → A: Reset both view rotation (`0°`) and zoom/pan (`fitToWindow`) to defaults whenever switching images.
- Q: How should dropping multiple image files onto the window at once behave? → A: Open only the first valid dropped file in `singleFile` mode and ignore the remaining items.
- Q: Should Info HUD (`⌘I`) and folder sidebar (`⌘L`) visibility persist across launches? → A: Always start hidden on launch so the canvas remains minimal and `AppSettings` (`schemaVersion = 1`) requires no migration.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Smooth Trackpad Zoom, Pan, Fit-to-Window & Fullscreen (Priority: P1)

As a macOS Apple Silicon user, I want to zoom with trackpad pinch gestures, keyboard shortcuts (`⌘+`, `⌘-`, `⌘0` fit-to-window, `⌘1` actual size), and scroll/magnify input, pan smoothly when zoomed in, and toggle native macOS fullscreen (`⌃⌘F` / `F`) so inspecting high-resolution photos feels effortless and responsive.

**Why this priority**: Zoom, pan, fit-to-window, and fullscreen are the primary everyday interactions of an image viewer and directly shape the rendering geometry and `ImageDecoding` contract before XPC isolation.

**Independent Test**: Open a reference image, trigger pinch/shortcut zoom across clamped bounds (`0.1×`–`32.0×`), pan with drag/scroll gestures, reset with fit-to-window (`⌘0`) and actual size (`⌘1`), and toggle fullscreen cleanly.

**Acceptance Scenarios**:

1. **Given** an image is displayed in fit-to-window mode, **When** the user zooms in using pinch gesture or `⌘+`, **Then** zoom scale increases smoothly within `0.1×...32.0×` anchored around the pointer/center without clipping or NaN/infinite transforms.
2. **Given** the image is zoomed larger than the viewport, **When** the user drags or scrolls to pan, **Then** the image pans smoothly within finite bounds (`|x|, |y| <= 100,000` domain ceiling and viewport clamping) and never drifts permanently off-screen.
3. **Given** the image is zoomed or panned, **When** the user presses `⌘0` (fit) or `⌘1` (actual `100%` pixel size), **Then** the viewport resets predictably to the requested scale with centered offset.
4. **Given** the viewer window is open, **When** the user toggles fullscreen (`⌃⌘F`), **Then** the window enters and exits native macOS fullscreen cleanly while preserving the current image and zoom mode.

---

### User Story 2 - In-Window Drag-and-Drop & Safe Opening (Priority: P1)

As a macOS user, I want to drag and drop an image file or folder directly onto the ImageViewer window so I can view content immediately without navigating open panels, while preserving least-privilege App Sandbox and Zero Trust validation.

**Why this priority**: Drag-and-drop is a core macOS desktop expectation and must respect single-file sandbox scope and hostile-payload rejection identically to file-panel launches.

**Independent Test**: Drop a valid PNG file onto the window (confirm single-file mode opens and sibling navigation remains disabled until folder grant), drop a valid folder (confirm folder enumeration opens), and drop a disguised scriptable payload (confirm fail-closed localized diagnostic with zero crash).

**Acceptance Scenarios**:

1. **Given** the viewer window is visible, **When** a user drops a single valid image onto the canvas, **Then** the app opens it in `singleFile` mode, renders it immediately, and shows the parent-folder grant banner without enabling unauthorized sibling access.
2. **Given** the viewer window is visible, **When** a user drops a folder onto the canvas, **Then** the app enumerates non-symlink supported images in deterministic order and opens the first entry.
3. **Given** a user drops an unsupported, oversized, symlinked, or disguised scriptable file (`SVG`, `PDF`, `PS`, `EPS`, `HTML`), **When** the drop handler validates it, **Then** it fails closed with a safe, path-redacted Korean/English diagnostic and leaves the app responsive.

---

### User Story 3 - EXIF Auto-Orientation & View Rotation (Priority: P1)

As a photographer or everyday user, I want photos carrying EXIF orientation metadata (`1`–`8`) to display right-side up automatically, and I want lossless view-only 90° clockwise/counter-clockwise rotation commands (`⌘R`, `⇧⌘R`) without modifying the original read-only file.

**Why this priority**: Displaying rotated smartphone/camera photos correctly is essential for baseline image quality and finalizes the orientation contract required before future XPC decoder isolation.

**Independent Test**: Open fixtures covering all 8 EXIF orientation values (`1`–`8`), confirm each decoded quadrant renders in the expected upright orientation, and trigger view-only 90° rotations while verifying source files remain untouched (`read-only` sandbox).

**Acceptance Scenarios**:

1. **Given** a JPEG/HEIC/TIFF image carries EXIF orientation metadata `1` through `8`, **When** the image is decoded and displayed, **Then** the pixel orientation is corrected automatically to upright view orientation.
2. **Given** an image is displayed, **When** the user rotates the view 90° clockwise (`⌘R`) or counter-clockwise (`⇧⌘R`), **Then** only the in-memory display orientation updates without writing to disk (`user-selected.read-only`).
3. **Given** an image has malformed or out-of-range EXIF orientation tags, **When** metadata is inspected, **Then** orientation safely falls back to `.up` (`1`) without crashing.

---

### User Story 4 - Image Info HUD & Folder File List Sidebar (Priority: P2)

As a user browsing a folder of images, I want a toggleable info overlay HUD (`⌘I`) showing filename, pixel dimensions, format, file size, frame count, EXIF orientation, and zoom percentage—plus a toggleable file list sidebar (`⌘L`)—so I can inspect and jump directly to any image quickly.

**Why this priority**: Turns the basic next/previous viewer into a practical daily macOS browsing tool while keeping all UI strings localized in Korean and English and strictly redacting host paths.

**Independent Test**: Open a multi-image folder, toggle the info HUD (`⌘I`) to confirm accurate metadata and zero full host path leakage, toggle the sidebar (`⌘L`), click an entry directly to jump immediately with generation-token cancellation, and verify Korean/English parity.

**Acceptance Scenarios**:

1. **Given** an image is loaded, **When** the user toggles the info HUD (`⌘I`), **Then** it displays basename (never full host directory path), dimensions, detected format, formatted file size, frame count (for animated images), EXIF orientation, and current zoom percentage in the active locale (`ko`/`en`).
2. **Given** a folder with multiple images is open, **When** the user toggles the sidebar (`⌘L`) and selects any entry, **Then** the viewer cancels any stale in-flight decode and navigates immediately to that image.
3. **Given** the app is in `singleFile` mode, **When** the user toggles the sidebar, **Then** it shows only the current file and the parent-folder access grant action (never unauthorized sibling files).

---

### User Story 5 - Slideshow Transition Effects, Unit Consistency & About/Settings Layout Polish (Priority: P2)

As a macOS user running a slideshow or reading the Settings/About panel, I want smooth native slideshow transitions (with consistent second-based timing that applies immediately), clean layout wrapping in both Korean and English without overlapping buttons, and a working source-code link to `Ezenitac-AiService/ImageViewer`.

**Why this priority**: Independently addresses real user-reported UI/UX issues (inspired by public upstream feedback, re-specified natively for our Swift 6 / CoreAnimation architecture per Constitution Principle VIII) without adding external dependencies or network permissions.

**Independent Test**: Enable slideshow, cycle through transition effects (`none`, `crossfade`, `push`, `wipe`, `zoomFade`, `centerOpen`, `iris`, `random`), verify duration changes in seconds (`0.2 s`–`2.0 s`) apply immediately, verify manual arrow-key navigation stays instant (no transition), verify Settings/About text wraps cleanly in `ko` and `en`, and verify the `Ezenitac-AiService/ImageViewer` source link targets the fork exclusively.

**Acceptance Scenarios**:

1. **Given** a slideshow is active, **When** it advances to the next image, **Then** the selected native transition runs with the configured duration (`0.2...2.0 s`, default `crossfade`, `0.6 s`), and `random` never repeats the immediately preceding effect.
2. **Given** the user changes the slideshow transition effect or duration in Settings, **When** the change is saved, **Then** the active slideshow uses the new effect/duration immediately without requiring restart, and duration units are shown consistently in seconds (`s` / `초`) across both Settings and menus.
3. **Given** the user navigates manually (arrow keys or sidebar click), **When** the image switches, **Then** the switch happens immediately with no transition animation.
4. **Given** the user opens Settings/About in either Korean or English, **When** long strings or descriptions render, **Then** the panel uses a stable width with proper line wrapping, zero overlapping controls, and a working source-code link targeting exclusively `https://github.com/Ezenitac-AiService/ImageViewer`.

---

### Edge Cases

- **NaN / Infinite gesture deltas**: Trackpad magnify or scroll events producing zero, negative, NaN, or extreme values must clamp cleanly without corrupting `zoomScale` or `panOffset`.
- **Rapid drag-and-drop & sidebar jumping**: Dropping or clicking entries faster than decoding completes must cancel superseded work via `GenerationCoordinator` so out-of-order frames never overwrite the latest selection.
- **Disguised or non-file drop payloads**: Dragging raw web URLs, text snippets, or disguised `SVG`/`PDF`/`HTML` files must be rejected safely without network fetches or crashes (zero `network.client` entitlement).
- **Malformed EXIF tags**: Out-of-range orientation values (e.g., `0`, `9`, `65535`) or corrupted metadata dictionaries must safely default to upright (`.up`).
- **View-only rotation under read-only sandbox**: Rotation must remain strictly in memory without modifying files on disk, and switching images MUST reset view rotation (`0°`) and zoom/pan (`fitToWindow`) back to defaults.
- **Large folder sidebar performance**: Rendering a folder list with thousands of entries must remain responsive (`LazyVStack` / virtualized list) without decoding every full image upfront.
- **Bilingual UI & path redaction**: Every new menu label, shortcut hint, HUD field, empty state, and error diagnostic must exist in both `ko.lproj` and `en.lproj` and never expose full host directory paths.
- **LaunchServices `-psn_*` arguments & running re-delivery**: Legacy macOS LaunchServices `-psn_*` launch arguments must be ignored cleanly without triggering file-error diagnostics, and `open` events arriving while the app is already running must update the active viewer cleanly.
- **Slideshow transition mismatch / aspect-ratio bleed**: Changing slideshow transition effect or duration in Settings must apply immediately to the active slideshow (without waiting for restart), and transitioning between images of different aspect ratios must not leave stale pixels of the previous image visible behind the new frame.
- **Dual-monitor landscape & portrait displays**: Moving the window between a landscape monitor (e.g., `16:9` / `2560×1440`) and a portrait monitor (e.g., `9:16` / `1440×2560`, including narrow scaled widths `<= 900 pt`), toggling fullscreen on each display, rotating `90°`, and keeping `contentsScale` synchronized across differing backing scale factors must preserve aspect ratio without clipping or overlapping Info HUD / sidebar controls. Automated tests cover deterministic landscape and portrait viewport geometry; physical dual-monitor checks are tracked as manual acceptance per Constitution Principle VI because CI runners use a single virtual display.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The viewer MUST support trackpad pinch zoom, pointer-scroll/drag panning when zoomed, and keyboard shortcuts (`⌘+` zoom in, `⌘-` zoom out, `⌘0` fit-to-window, `⌘1` actual `100%` size), clamping `zoomScale` to `0.1...32.0` and `panOffset` to finite bounds (`|x|, |y| <= 100,000` domain ceiling plus viewport bounds).
- **FR-002**: The viewer MUST support IINA-style immersive native macOS fullscreen toggling (`⌃⌘F`, single key `F`, or canvas double-click) using `NSWindowDelegate.window(_:willUseFullScreenPresentationOptions:)` (`.fullScreen`, `.autoHideMenuBar`, `.autoHideDock`, and `.autoHideToolbar` only when supported) so the menu bar, Dock, and top chrome auto-hide cleanly without fighting the system menu-bar hot-zone (top-edge hover reveal uses a `12 pt` trigger zone with `NSTrackingArea` fallback) while preserving the active image, view rotation, and zoom/pan state.
- **FR-003**: The viewer window MUST accept drag-and-drop of local file URLs (images and folders) enforcing the same `MagicByteSniffer`, `PathGuard`, `ResourceLimits`, and `singleFile` vs. `folder` sandbox rules as open-panel launches, rejecting non-file URLs and hostile payloads fail-closed. When multiple files are dropped simultaneously, the drop handler MUST cap inspection (at most the first `64` providers to prevent DoS), stop at the first valid local file, handle `NSItemProvider` temporary-URL lifetime safely (e.g., copying/validating within the representation handler or keeping balanced security-scoped access), and open only that first valid file in `singleFile` mode.
- **FR-004**: The image metadata and decoding pipeline MUST extract and apply EXIF orientation (`1`–`8`) automatically to upright display orientation, safely defaulting malformed/out-of-range values to `.up` (`1`), and expose orientation/format/dimension/file-size/frame-count metadata cleanly through `ImageDecoding` so future XPC helper isolation requires no UI rewrite.
- **FR-005**: The viewer MUST provide view-only 90° clockwise (`⌘R`) and counter-clockwise (`⇧⌘R`) rotation commands that operate strictly in memory without mutating source files (`user-selected.read-only`), and MUST reset both view rotation (`0°`) and zoom/pan (`fitToWindow`) whenever switching to another image.
- **FR-006**: The viewer MUST provide a toggleable info HUD (`⌘I`, hidden by default on launch) displaying only sanitized basename (never full host path), dimensions, detected format, file size, frame count, EXIF orientation, and zoom percentage, localized in both Korean and English.
- **FR-007**: The viewer MUST provide a toggleable, lazily rendered folder file list sidebar (`⌘L`, hidden by default on launch) allowing direct jump navigation via `GenerationCoordinator` cancellation, while showing only the active file + folder-grant action in `singleFile` mode.
- **FR-008**: All new functionality MUST follow TDD (Red-Green-Refactor) with Swift Testing (`import Testing`), zero external Swift packages, strict Swift 6 concurrency (`-swift-version 6`), zero test-bypass flags, and passing `TSan`/`ASan` isolated runs plus `ko`/`en` string parity checks.
- **FR-009**: All existing security guarantees (`v4.1.0` Constitution: least-privilege App Sandbox, Hardened Runtime, concrete leaf-UTI `CGImageSourceSetAllowableTypes`, `kCGImageSourceShouldCache: false`, `150 MP`/`512 MB`/`<= 8` LRU/`64 KB` caps, redacted logs) MUST remain intact and unweakened.
- **FR-010**: The slideshow MUST support native transition effects (`none`, `crossfade`, `push`, `wipe`, `zoomFade`, `centerOpen`, `iris`, and `random` avoiding repeating the immediately preceding effect) with duration clamped to `0.2...2.0 s` (default `crossfade`, `0.6 s`), displayed consistently in seconds across menus and Settings, applied immediately on change, and **never** applied during manual navigation.
- **FR-011**: The macOS app MUST ignore legacy LaunchServices `-psn_*` launch arguments cleanly, handle repeated Finder "Open With" file events while the app is already running, and verify during bundle packaging that the executable links **only** Apple system dynamic libraries (no non-system `/opt/homebrew` dylibs).
- **FR-012**: The Settings/About view MUST use a stable readable width with wrapped text in both Korean and English (zero overlapping buttons/labels) and provide a working source-code link pointing exclusively to `https://github.com/Ezenitac-AiService/ImageViewer` (opened via macOS browser handoff, keeping zero `network.client` entitlement).
- **FR-013 (Wide-Gamut Color Management — `U3`)**: Decoded `CGImage` frames MUST preserve embedded ICC color profiles (`cgImage.colorSpace`, including `Display P3` and `AdobeRGB`) untouched and assign explicit `CGColorSpace.sRGB` **only** to untagged/generic-DeviceRGB images so macOS WindowServer color-matches accurately without oversaturation or clipping wide-gamut images (do **not** clamp `CALayer.colorspace` to `sRGB`).
- **FR-014 (Manga Screentone Anti-Moiré Metal Rendering — `U2`)**: To prevent tone clumping, darkening, and moiré on high-frequency monochrome/screentone images (e.g., manga pages) in one shot without future renderer rework, the macOS image canvas MUST adopt an Apple Silicon **Metal (`MTKView` / `CAMetalLayer`) rendering pipeline** configured for **on-demand static rendering (`isPaused = true`, `enableSetNeedsDisplay = true`, zero idle GPU loop)** and **`framebufferOnly = false`** (or an intermediate `.shaderWrite` texture) so **`MPSImageLanczosScale`** and **hardware linear-light sRGB mipmapping** (`MTKTextureLoader` `.generateMipmaps: true` + `MTLSamplerState` `.linear`/`.linear`/`.linear`) work safely. To preserve embedded ICC / `Display P3` color profiles without clamping (`FR-013`), `CAMetalLayer.colorspace` MUST match the source `CGColorSpace` (selecting `.bgra8Unorm_srgb` for sRGB or `.rgba16Float` / explicit `CGColorSpace` mapping for wide-gamut `Display P3`), keeping full-resolution textures for sharp zoom-in. When `MTLCreateSystemDefaultDevice()` is `nil` or `!MPSSupportsMTLDevice(device)` (e.g., headless CI VMs), the canvas MUST fall back gracefully to `CALayer` (`.trilinear` + `magnificationFilter = .linear`). All GPU resources MUST stay bounded within `ResourceLimits` (`<= 512 MB`, `FR-009`), using Apple system frameworks only (`Metal`, `MetalKit`, `MetalPerformanceShaders` — zero external packages).
- **FR-015 (Two-Phase Fast Directory Enumeration — `U4`)**: `DirectoryEnumerator` MUST perform a fast extension-prefiltered listing (zero remote `open()`/`read()` calls per file during listing, leaving `ImageEntry.detectedFormat = nil` until selected/verified) so large or network (SMB/NAS) folders display the first image promptly; full `MagicByteSniffer` verification MUST still run strictly on the selected file before decoding (preserving Zero Trust).
- **FR-016 (Smooth-Scroll / Mos Wheel Debouncing — `U5`)**: When in `fitToWindow` mode, scroll-wheel image navigation MUST ignore momentum events (`momentumPhase != []`) and apply an accumulation threshold plus cooldown debounce (`120–180 ms`) for `hasPreciseScrollingDeltas == true` synthetic streams (such as Mos) so one wheel tick advances exactly one image. When zoomed in (`fitMode == .manual && zoomScale > 1.0`), scroll events MUST pan the image (`FR-001`) instead of switching images.

### Key Entities

- **ExifOrientation**: Domain enum mapping raw EXIF orientation tags (`1`–`8`) to deterministic upright display transforms, defaulting invalid values to `.up`.
- **ViewTransform**: Immutable value combining `zoomScale` (`0.1...32.0`), `panOffset`, `fitMode` (`fitToWindow` / `actualSize` / `manual`), and view-only `quarterTurns` (`0`, `1`, `2`, `3`).
- **ImageInfoSnapshot**: Sanitized, UI-ready metadata snapshot (`basename`, `format`, `pixelWidth`, `pixelHeight`, `fileSizeBytes`, `frameCount`, `exifOrientation`, `zoomPercent`) containing zero raw host directory paths.
- **SlideshowTransition**: Domain enum of supported slideshow effects (`none`, `crossfade`, `push`, `wipe`, `zoomFade`, `centerOpen`, `iris`, `random`) plus duration clamped to `0.2...2.0 s` (default `crossfade`, `0.6 s`).

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: 100% of EXIF orientation fixtures (`1`–`8`) decode and display in the expected upright orientation quadrant in automated pixel/transform tests.
- **SC-002**: 100% of zoom, pan, fit, actual-size, and rotation state transitions remain finite and strictly clamped under extreme/NaN/negative inputs in automated property/unit tests.
- **SC-003**: 100% of hostile drag-and-drop test cases (disguised `SVG`/`PDF`/`EPS`/`PS`/`HTML`, symlinks, non-file URLs) fail closed with redacted localized diagnostics and zero crashes.
- **SC-004**: `swift test`, isolated `TSan` & `ASan` runs, `package-macos.sh`, `assert-macos-bundle.sh`, and `verify-repo-governance.py` pass cleanly with `0` external Swift packages and `100%` `ko`/`en` key parity.
- **SC-005**: Packaged `dist/ImageViewer.app` passes `macos-15` and `macos-26` CI Launch Services (`open -a`) verification without regression.
- **SC-006**: Bundle verification confirms zero non-system dynamic library links, Settings/About renders without overlapping controls in both `ko` and `en`, and slideshow transition updates apply immediately with `random` never repeating the previous effect in automated tests.
- **SC-007**: Untagged RGB images render with explicit `sRGB` color space (no P3 oversaturation), embedded ICC profiles are preserved, the Metal canvas uses on-demand rendering (`isPaused == true`, `enableSetNeedsDisplay == true`, `framebufferOnly == false` with safe `CALayer` fallback when Metal/MPS is unavailable), wheel navigation advances at most 1 image per burst of synthetic Mos-style precise scroll events, and `DirectoryEnumerator` opens 0 remote file headers while listing a folder.

## Assumptions

- Built on top of merged `007-macos-native-refactor` (`main` @ `372df32`, Constitution `v4.1.0`).
- Target remains Apple Silicon (`arm64`) `macOS 15 (Sequoia)+`; `iOS` remains lower priority / pending verification.
- XPC helper decoder isolation is intentionally deferred to the next milestone (`009-*`) once this feature stabilizes the `ImageDecoding` metadata and orientation contract.
- File deletion, editing, cropping, renaming, or write operations remain out of scope (`user-selected.read-only`).
- **Deferred Follow-Up Milestones (Real User Feedback Backlog)**: Trash deletion of folder images + Del confirmation arrow-key navigation (`U7`/`U10b` — requires Constitution `v4.2.0` amendment from `read-only` to `read-write`), right-click `.zip`/`.cbz` & `7z` archive support (`U1`/`U10a` — requires archive/external-decoder milestone), and persistent bottom thumbnail strip with "never auto-hide" option (`U8`).
- **Upstream Inspiration & Independent Re-Specification (Constitution Principle VIII)**: Public user-feedback ideas from `edith2580/ImageViewer` `v2.1.0`–`v2.2.3` (slideshow transitions/unit consistency/immediate apply, About/Settings wrapping & source link, `-psn_*` ignore, re-delivered `openURLs`, non-system dylib gate) are re-specified independently for our Swift 6 / App Sandbox architecture with zero code copying. Items conflicting with our security/scope baseline (in-app network updater, user-editable external JSON language packs, and persistent thumbnail-strip scrollbar prior to shipping a thumbnail strip) are intentionally excluded.
