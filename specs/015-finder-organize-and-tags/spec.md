# Feature Specification: Finder Integration, File Organization & Color Tags

**Feature Branch**: `015-finder-organize-and-tags`

**Created**: 2026-12-21

**Status**: Draft

**Input**: Step 4 of the approved 5-stage macOS-native roadmap (`main` @ `4f142e0`, Constitution `v4.4.0`). Provide Finder-aligned file organization actions (reveal in Finder, copy/paste/duplicate/move/rename, clipboard image/file copy) and Finder-compatible color tag labeling & filtering, implemented clean-room (zero verbatim third-party code copied) while honoring least-privilege sandbox rules and explicit user consent.

## Clarifications

### Session 2026-12-21

- Q1: Which actions are included in `015`? → A: **Full scope (Option A)** — Reveal in Finder + Clipboard Copy (Image & File) + Rename / Move / Copy-to-Folder + Finder Color Tags (7 colors + untagged + filter).
- Q2: How should `015` handle the Constitution `v4.3.1` Trash-only `user-selected.read-write` boundary? → A: **Formal Constitution amendment to `v4.4.0` (Option A)** — extend `user-selected.read-write` to explicit user-initiated Rename/Move/Copy and Finder color tag writes inside user-selected folders while keeping permanent unlinking, silent background modification, and writes outside user-selected regular files strictly prohibited.
- Q3: How should `015` actions behave inside `.zip`/`.cbz` archives? → A: **Read-only archive behavior (Option A)** — allow **Copy Image** and **Reveal parent archive in Finder**, while disabling Rename/Move/Copy-to-Folder/Tag with a clear localized read-only message.
- Q4: When the user presses `⌘Z` (Undo) after renaming or moving a file, how should it interact with existing `011` Trash Undo? → A: **Unified single-slot Undo (Option A)** — `⌘Z` undoes whichever of Trash, Rename, or Move happened most recently.
- Q5: When multiple color tags are selected in the filter, how should entries match? → A: **OR matching (Option A)** — show entries containing at least one of the selected tags (plus optional untagged filter).
- Q6: How should file extensions be handled during Rename? → A: **Preserve original extension (Option A)** — edit the base stem only and automatically retain the original file extension to prevent accidental format breakage.
- Q7: How should existing custom Finder tags and localized color tag names be handled when toggling a color tag? → A: **Preserve custom tags + match exact macOS ko/en aliases (Option A, revised per `F1`)** — never overwrite unrelated user-defined Finder tags; add/remove only the toggled color tag, and recognize exact macOS standard Finder names (`Red`, `Orange`, `Yellow`, `Green`, `Blue`, `Purple`, `Gray`, `Grey`; Korean `빨간색`, `주황색`, `노란색`, `녹색`, `파란색`, `보라색`, `회색`, plus short aliases `빨강`, `주황`, `노랑`, `초록`, `파랑`, `보라` on read only) as the same canonical color.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Reveal in Finder & Clipboard Actions (Priority: P1)

As a macOS user browsing images in single-image or browser mode, I want to reveal the current image in Finder, copy the file path/file reference to the clipboard, or copy the rendered image pixels to the clipboard so I can quickly share or inspect files in other apps.

**Why this priority**: Zero-risk, read-only productivity essentials that do not mutate files on disk and work immediately under the existing sandbox policy.

**Independent Test**: Invoke "Reveal in Finder", "Copy File", and "Copy Image" from menu/shortcuts/context menu on a valid regular image inside an authorized folder and verify the expected Finder selection or clipboard content without modifying the source file.

**Acceptance Scenarios**:

1. **Given** a valid local image is open, **When** the user invokes **Reveal in Finder**, **Then** Finder opens with that exact file selected (never allowing symbolic-link escapes outside the authorized folder).
2. **Given** a valid local image is open, **When** the user invokes **Copy Image** or **Copy File**, **Then** the clipboard receives the image content or file reference cleanly, and existing error messages fail closed on unreadable/missing files.
3. **Given** the user is viewing an entry inside a `.zip`/`.cbz` archive, **When** the user invokes **Reveal in Finder**, **Then** Finder reveals the parent archive file (or follows the archive policy decided in Q3).

---

### User Story 2 - Explicit User-Initiated File Organization (Rename, Move, Copy) (Priority: P1)

As a macOS user curating photo folders, I want to rename, move, or copy the currently viewed image into another user-selected folder with collision warnings and safe rollback so I can organize collections without leaving the viewer.

**Why this priority**: Core file-organization workflow completing Step 4 of the roadmap.

**Independent Test**: Trigger Rename, Move, and Copy on a regular file inside an authorized folder; confirm invalid names (`/` or `..` traversal, empty names), symlinks, and name collisions are rejected or require explicit confirmation, and verify the folder listing updates immediately.

**Acceptance Scenarios**:

1. **Given** an image is open in an authorized folder, **When** the user renames it to a valid unique base name (preserving the original extension automatically), **Then** the file is renamed strictly within the same folder, the current entry and selection stay synchronized, and the previous name is never silently overwritten.
2. **Given** an image is open and the user selects a destination folder via explicit user consent, **When** the user moves or copies the file, **Then** destination collisions fail closed (never overwrite silently), and moving removes the item from the current view while advancing cleanly to the next image.
3. **Given** the user attempts to organize a file with path-traversal characters, a symbolic link, or an entry inside a read-only archive, **When** the action is requested, **Then** the operation is rejected with a clear localized message.

---

### User Story 3 - Finder Color Tagging & Quick Filtering (Priority: P2)

As a macOS user sorting large photo sets, I want to apply or remove color tags on images and filter the current folder view by tag so I can quickly separate keepers, edits, and rejects.

**Why this priority**: High-value curation feature inspired by modern macOS image viewers (`FlowVision` methodology studied clean-room).

**Independent Test**: Toggle one or more color tags on an image, verify the tag badge displays immediately in the viewer/browser and persists across restarts, and verify filtering by tag narrows the visible list accurately.

**Acceptance Scenarios**:

1. **Given** an image is selected in an authorized folder (possibly with existing custom Finder tags), **When** the user applies or clears a color tag (Red, Orange, Yellow, Green, Blue, Purple, Gray), **Then** unrelated custom tags are preserved intact, both Korean and English standard Finder color names map to the same canonical color, and the tag indicator updates immediately in both single-image Info HUD and browser views.
2. **Given** several images in a folder carry different tags, **When** the user filters by one or more tags, **Then** entries matching **any** selected tag (OR matching) appear in the sidebar/thumbnail strip/browser until the filter is cleared.
3. **Given** the user restarts the app or reopens the folder, **When** the listing loads, **Then** applied tags remain visible according to the storage strategy decided in Q2.

---

### Edge Cases

- **Constitution `user-selected.read-write` scope boundary**: Governed by Constitution `v4.4.0` Principle VII — explicit user-initiated reversible Trash movement, Rename/Move/Copy inside user-selected folders, and Finder color tag writes are permitted in the main app; permanent unlinking, silent background modification, and writes outside user-selected regular files remain strictly prohibited.
- **Name collisions, APFS case-only rename & reserved characters**: Renames/moves must reject empty strings, leading dots, `/`, `:`, `\0`, and `..` traversal, and must never silently overwrite an existing file. On case-insensitive APFS volumes, changing only letter casing (e.g., `photo.jpg` → `Photo.jpg`, comparing NFC-normalized names on the same file) MUST be allowed rather than misreported as a collision.
- **Cross-volume move safety**: Moving across different volumes (where `FileManager.moveItem` degrades to non-atomic `copy` + `remove`) MUST be detected via volume identity before acting and fail closed with a localized message suggesting **Copy to Folder** instead, preventing partial transfers or unintended source deletion.
- **External file modifications / missing files**: If a file is moved, deleted, or modified outside the app before an organize/tag action runs, fail closed with a clear localized message and refresh cleanly.
- **Read-only volumes & archives**: Files on read-only volumes or inside `.zip`/`.cbz` archives must disable or safely reject disk-mutating actions.
- **Undo expectations**: A unified single-slot Undo (`⌘Z`) reverses whichever of Trash movement, Rename, or Move happened most recently (failing closed with a clear message if the target moved externally or a collision exists).
- **Zero-write decoder helper**: All image decoding remains strictly isolated in the zero-write decoder helper; organization and tag operations run only on explicit user action in the main app.
- **Bilingual parity**: Every new menu item, dialog prompt, tag name, filter label, and error message maintains 100% Korean and English parity.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: Users MUST be able to **Reveal in Finder**, **Copy File**, and **Copy Image** for the currently displayed local image without modifying disk contents.
- **FR-002**: `015` MUST include the **full scope** (**Q1: A**): Reveal in Finder, Copy File, Copy Image, explicit user-initiated Rename / Move / Copy-to-Folder, and Finder-compatible 7-color tagging + tag filtering across sidebar, thumbnail strip, and browser views.
- **FR-003**: **Permission & storage governance** MUST follow **Constitution `v4.4.0` Principle VII** (**Q2: A**): disk-mutating Rename/Move/Copy and Finder color tag writes occur strictly on explicit user intent for regular files inside user-selected folders (no silent background writes, no permanent deletion, zero writes inside the decoder helper).
- **FR-004**: Inside `.zip`/`.cbz` archives (**Q3: A**), `015` MUST allow read-only **Copy Image** and **Reveal parent archive in Finder**, while disabling Rename, Move, Copy-to-Folder, and Tagging with a clear localized read-only message.
- **FR-005**: Any user-initiated Rename, Move, or Copy action MUST validate regular-file status, reject symbolic links and path traversal, check for destination collisions before acting, never overwrite silently, and update the active viewer listing and selection atomically.
- **FR-006**: All new controls, tag labels, filter states, dialogs, and diagnostics MUST maintain 100% Korean and English parity, zero external package dependencies, and clean-room implementation (no copied third-party source code).
- **FR-007**: All file organization and tag actions MUST execute strictly in the main app upon explicit user intent while preserving the decoder helper's zero-write boundary.

### Key Entities

- **Color Tag Set**: The 7 standard macOS Finder tag colors (Red, Orange, Yellow, Green, Blue, Purple, Gray) plus untagged state.
- **Tag Filter State**: Active filter selection controlling which folder entries remain visible across sidebar, thumbnail strip, and browser views.
- **Organization Action Record**: Immutable record of the most recent user-initiated rename/move operation (original path, new path, entry identifier) used for single-step undo when applicable.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Users can reveal the current file in Finder or copy the image/file to the clipboard in 1 action (shortcut or menu click) with zero unintended disk modifications.
- **SC-002**: 100% of invalid rename/move inputs (empty names, traversal segments, symbolic links, destination collisions) fail closed with zero data loss or silent overwrites.
- **SC-003**: Applying a color tag and filtering a 1,000-image folder completes within the 100 ms responsiveness floor.
- **SC-004**: 100% of new user-facing labels, dialogs, and error messages exist in both Korean and English with zero clipped UI layout bounds.
- **SC-005**: All automated tests, memory/thread safety checks, bundle/sandbox assertions, launch verification, and repository governance checks pass with zero external dependencies added.

## Assumptions

- Built on top of merged `main` @ `4f142e0` (`014-hdr-and-extended-formats`, Constitution `v4.4.0`).
- Clean-room policy (Constitution Principle VIII) remains strictly enforced: peer projects such as `FlowVision` are consulted for features and UX methodology only.
- Step 5 (`016-video-media`) remains out of scope for `015`.
- Q1–Q3 are resolved and Constitution `v4.4.0` is updated; `015` is ready for `/speckit-clarify` or `/speckit-plan`.
