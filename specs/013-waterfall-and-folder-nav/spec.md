# Feature Specification: Waterfall/Grid Browser, Folder Navigation & Recursive Subfolders

**Feature Branch**: `013-waterfall-and-folder-nav`

**Created**: 2026-12-21

**Status**: Draft

**Input**: Step 2 of the approved 5-stage macOS-native roadmap (`main` @ `04a57e0`). Adopt **features and methodology only** inspired by `netdcy/FlowVision` (clean-room Swift 6 implementation — **zero verbatim FlowVision source code copied**): adaptive waterfall (masonry) & grid thumbnail browser, quick previous/next sibling folder navigation, and optional recursive subfolder browsing.

## Clarifications

### Session 2026-12-21

- Q1: Which Thumbnail Browser layout should be default? → A: **`grid` default (Option A)** with zero initial layout jump; users can switch to `waterfall` (masonry) anytime in View menu / Settings.
- Q2: How should clicking a thumbnail card open the image? → A: **Single click immediately opens the image in Single Image view (Option A)** for fast browsing.

## Clean-Room & Architectural Constraint

- Reference `netdcy/FlowVision` strictly for **UX patterns, feature concepts, and layout/performance methodology**; **do NOT copy or port FlowVision source code**.
- All code is authored clean-room in Swift 6 (`strict concurrency`), reusing `NaturalFilenameComparator` (`012`), `ThumbnailCoordinator` / `DecoderService.xpc` (`009`/`010`), and App Sandbox boundaries (`Constitution v4.3.0`).

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Adaptive Waterfall (Masonry) & Grid Browser Mode (Priority: P1)

As a macOS user browsing a folder with hundreds of photos or manga pages, I want to toggle between the **single-image viewer** and a responsive **Waterfall (masonry) / Grid thumbnail browser** so I can visually scan an entire collection and jump directly to any image.

**Why this priority**: Core signature experience that made `FlowVision` highly satisfying for large image folders.

**Independent Test**: Open a folder with 100+ mixed-aspect images, switch to Grid/Waterfall browser view, verify smooth lazy thumbnail loading (`<= 2` concurrent visible requests + `<= 64` LRU), resize between landscape (`1280 pt`) and narrow portrait (`640 pt`), confirm zero clipping, and click any card to open it immediately in single-image view.

**Acceptance Scenarios**:

1. **Given** a folder or `.zip`/`.cbz` archive is open, **When** the user toggles the browser view (`⌘G` / View menu), **Then** the viewer switches cleanly between **Single Image** and **Thumbnail Browser** (`Waterfall` or `Grid` layout).
2. **Given** the Thumbnail Browser is active, **When** the user clicks any thumbnail card, **Then** the viewer opens that image immediately in Single Image mode (or double-clicks / `Enter`).
3. **Given** the window resizes across landscape (`1280 pt`) and narrow portrait (`640 pt`) widths, **When** the browser renders, **Then** column count adapts smoothly without horizontal overflow or clipping.

---

### User Story 2 - Quick Previous / Next Sibling Folder Navigation (Priority: P1)

As a user organizing collections into nested folders (e.g., `Album_01/`, `Album_02/`, `Album_03/`), I want to jump directly to the **previous or next sibling folder containing images** using keyboard shortcuts (`⌥←` / `⌥→`), menu commands, or mouse side buttons (Back/Forward) without returning to Finder.

**Why this priority**: Eliminates tedious folder-panel reopening during multi-folder browsing (a standout `FlowVision` workflow).

**Independent Test**: Open a parent folder containing multiple subfolders (`vol1/`, `vol2/`, `vol3/`), navigate into `vol1/`, press `⌥→` (or side forward button) to jump cleanly to `vol2/`'s first image, and press `⌥←` to return to `vol1/`—skipping empty/image-less folders safely.

**Acceptance Scenarios**:

1. **Given** the user opened a folder inside an authorized parent directory (or recursive root), **When** pressing `⌥→` / `⌥←` or mouse Back/Forward buttons, **Then** the viewer jumps directly to the next/previous sibling folder containing supported images in `NaturalFilenameComparator` order.
2. **Given** the viewer is in `singleFile` mode (no parent folder grant) or no authorized sibling folder exists, **When** attempting folder jump, **Then** the viewer fails safely without probing unauthorized paths and displays a calm localized status message.
3. **Given** the folder contains empty subfolders or symlinked folders, **When** searching for the next image-bearing folder, **Then** empty folders and symlinks are skipped automatically (`CWE-22`).

---

### User Story 3 - Optional Recursive Subfolder Browsing (Priority: P2)

As a user reviewing multi-chapter folders or photo libraries organized into subfolders, I want an optional **Recursive Subfolder Mode** toggle (`View` menu / Settings) that gathers supported images across nested subdirectories into one unified sorted list (while keeping default flat browsing fast for network shares).

**Why this priority**: Matches `FlowVision`'s unified multi-folder review experience while avoiding accidental deep crawls on slow SMB/NAS shares by defaulting to **OFF**.

**Independent Test**: Enable Recursive mode on a folder with nested subdirectories (`vol1/01.jpg`, `vol2/01.jpg`), verify images appear in 5-rule `NaturalFilenameComparator` segment-by-segment order, verify symlink directories are never followed (cycle/escape prevention), and verify total entry count is bounded (`<= 10,000` entries).

**Acceptance Scenarios**:

1. **Given** Recursive mode is enabled (`OFF` by default), **When** opening a folder with nested subdirectories, **Then** supported regular image files inside non-symlink subdirectories are collected up to `<= 10,000` entries and `<= 8` depth levels.
2. **Given** a directory contains a symlink pointing to an ancestor or outside folder, **When** enumerating recursively, **Then** the symlink is never traversed (`CWE-22` / infinite-loop prevention).
3. **Given** Recursive mode is toggled on/off while a folder is open, **When** the preference changes, **Then** the active folder re-indexes smoothly using the new setting and persists atomically (`schemaVersion = 1`).

---

### Edge Cases

- **Sandbox scope boundary for sibling folder jump**: Under macOS App Sandbox, jumping to sibling folders requires an active grant covering the parent directory. If only `vol1/` was opened directly, `⌥←`/`⌥→` MUST NOT probe `vol1/..` silently; instead guide the user with a localized prompt to grant the parent folder.
- **Large / network folders (SMB/NAS)**: Default Recursive mode to **`false`**; enforce bounded max depth (`<= 8`) and max entries (`<= 10,000`).
- **Narrow portrait monitor (`640 pt`) & sidebar open (`220 pt`)**: Column count shrinks safely (`min 2 columns` or `1` when ultra-narrow) with automated `NSHostingView` layout-bounds verification.
- **No verbatim FlowVision code**: Clean-room Swift 6 implementation only (Constitution Principle VIII).
- **Modal conflict (`011` / `012`)**: Disable `⌘G`, `⌥←`, `⌥→` while Trash confirmation or archive password overlays are open (`C1`).
- **Bilingual parity**: All new menu commands, layout mode names, settings toggles, and empty/boundary messages maintain `100%` `ko`/`en` key parity.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: Users MUST be able to toggle between **Single Image** view and a responsive **Thumbnail Browser** (`⌘G` / View menu) supporting **`Grid`** (uniform aspect cells) and **`Waterfall`** (multi-column `LazyVStack` masonry via a pure `MasonryColumnDistributor`, **never** eager custom SwiftUI `Layout`, `P1`), adapting column count via bracketed widths (`1280 pt` landscape and `640 pt` narrow portrait). While in Thumbnail Browser mode, the `84 pt` bottom thumbnail strip MUST hide automatically to avoid duplicate thumbnails (`P3`).
- **FR-002**: Clicking a card in the Thumbnail Browser MUST open that image immediately in Single Image view; browser thumbnails MUST reuse the existing isolated `ThumbnailCoordinator` (`DecoderService.xpc`, lazy viewport-driven `<= 2` concurrent visible requests, `<= 64` LRU cache).
- **FR-003**: Users MUST be able to jump directly to the **previous/next sibling folder containing supported images** via `⌥←` / `⌥→`, View menu commands, and mouse Back/Forward side buttons strictly **within the currently authorized parent folder scope** (never escaping App Sandbox boundaries).
- **FR-004**: Users MUST be able to toggle **Recursive Subfolder Mode** (default **`false`**) in the View menu and Settings, persisted atomically (`schemaVersion = 1`, legacy JSON defaults to `false`). Recursive enumeration MUST use explicit non-symlink directory traversal (`contentsOfDirectory` checking `.isSymbolicLinkKey`, `.isDirectoryKey`, `.isRegularFileKey`, `P2`), cap depth (`<= 8`), cap entries (`<= 10,000`), assign relative path IDs (`vol1/001.jpg`), and sort using `NaturalFilenameComparator` (`012`).
- **FR-005**: Browser layout preference (`grid` default or `waterfall`) MUST persist atomically in `AppSettings` (`schemaVersion = 1`, legacy JSON defaults to `grid`).
- **FR-006**: All new commands (`⌘G`, `⌥←`, `⌥→`, mouse Back/Forward) MUST be disabled/guarded while `TrashConfirmationOverlay` or `ArchivePasswordOverlay` is presented (`C1`).
- **FR-007**: All new UI labels, modes, and diagnostics MUST maintain `100%` `ko`/`en` localization parity, redact full host paths, and pass automated `NSHostingView` layout-bounds checks (`1280 pt` / `640 pt`).
- **FR-008**: All implementation MUST be **clean-room Swift 6** (zero verbatim FlowVision code copied), zero external packages, TDD (Red-Green-Refactor), passing isolated `TSan`/`ASan`, bundle/entitlement checks, Launch Services E2E, and Constitution `v4.3.0`.

### Key Entities

- **BrowserViewMode**: Enum (`singleImage`, `browser`).
- **BrowserLayoutStyle**: Enum (`grid` default, `waterfall`).
- **SiblingFolderNavigator**: Pure helper resolving previous/next image-bearing sibling folder strictly inside an authorized root boundary, skipping symlinks and empty folders.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Opening a folder with 100+ mixed-aspect images and toggling `⌘G` displays the responsive Grid/Waterfall browser smoothly with zero UI clipping across `1280 pt` and `640 pt` widths.
- **SC-002**: Navigating across nested sibling folders via `⌥←` / `⌥→` jumps directly to image-bearing folders in natural order while skipping empty and symlinked directories.
- **SC-003**: Recursive mode (`<= 8` depth, `<= 10,000` entries) orders nested images identically to archive paths (`1권/001.jpg` before `1권_외전/001.jpg`) and never traverses symlink loops.
- **SC-004**: `swift test`, isolated `TSan`/`ASan`, bundle/entitlement checks, Launch Services E2E, and `ko`/`en` governance checks all pass cleanly.

## Assumptions

- Built on top of merged `main` @ `04a57e0` (`012-archive-viewer`, Constitution `v4.3.0`; **no constitution amendment required**).
- Target platform remains Apple Silicon (`arm64`) `macOS 15 (Sequoia)+` exclusively.
- Remaining planned milestones stay out of scope for `013`: Step 3 (`014-hdr-and-extended-formats`), Step 4 (`015-finder-organize-and-tags`), Step 5 (`016-video-media`).
