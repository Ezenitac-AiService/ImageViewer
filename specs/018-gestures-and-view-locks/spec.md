# Feature Specification: Gestures, View Locks, Multi-Select & macOS 26 Platform Baseline

**Feature Branch**: `018-gestures-and-view-locks`

**Created**: 2026-12-22

**Status**: Draft

**Input**: User description: "다음 마일스톤 + 스펙 변경 macos-15 제외" — specify the next roadmap milestone (`018-gestures-and-view-locks`, the `017` `US5` / `FR-009` deferred scope) and change the platform specification to exclude `macOS 15`.

## Context

- `018` re-specifies the power-user interactions deferred from `017` (`017` Q6: `US5` / `FR-009`): hold-to-zoom, optional right-drag gestures, rotation/zoom locks, configurable wheel behavior, edge clicks, browser multi-select, and an expanded context menu (New Folder from Selection, Show Info).
- `018` also raises the platform baseline: `macOS 15 Sequoia` is dropped as a supported, built, and verified target. The new minimum is `macOS 26` (Apple Silicon `arm64`). Every build, test, sanitizer, packaging, launch-verification, release, and governance-audit run moves off `macOS 15` runners.
- Clean-room rule from `017` still applies: public UX patterns only, zero copying from GPL-incompatible or third-party viewer source.
- Dependency: this platform change contradicted Constitution `v4.4.0` (Target Platforms, Rolling N-2 policy example, Build/Lint/Test Gate, Launch Verification Gate all name `macOS 15` / `macos-15`). Constitution `v5.0.0` (MAJOR) resolved this and was ratified before planning.

## Clarifications

### Session 2026-12-22

- Q: Before raising the baseline to `macOS 26`, should a final `macOS 15`-compatible release be published from the commit right after `017` merges? → A: **Yes (Option A)** — publish one pre-release (e.g. `v1.2.0-alpha.1`) from the `017` merge commit as the last `macOS 15`-compatible build, then start `018` US1.
- Q (revisited 2026-12-22): The `macos-15` runner queue cancelled a required check and blocked merging. Should the baseline move up now, and what happens to the final `macOS 15` release? → A: **Drop the release** — move US1 forward immediately, publish no `macOS 15` build, and change the required checks to `macos-26` (approved). This supersedes the answer above (FR-000 revised).
- Q: How should Show Info compute total size when the selection contains folders or archives? → A: **Option B** — file and archive sizes show immediately; folder sizes are summed recursively in the background behind a "Calculating…" state, then the total updates (cancellable).
- Q: What should a right-drag down gesture (and the `S` key) do? → A: **Option A** — Back in history (same as `⌘[`), pairing with up = Go Up so the user can return to where they were; no new action is introduced.
- Q: While a rotation or zoom lock is on, should rotating or zooming update the locked value? → A: **Option A** — yes; the locked value follows the user's latest rotation/zoom, and that value carries to the next image. Temporary hold-to-zoom never updates the locked zoom.
- Q: Should `018` ship as one pull request, or should the `macOS 26` baseline (US1) merge first on its own? → A: **Option A (two phases)** — ① a US1-only pull request merges first (the planned final `macOS 15` pre-release was later dropped, see FR-000); ② US2–US4 follow in a separate pull request verified on `macOS 26` only.
- Q: When "confirm before Trash" is off, should a multi-item Trash still ask for confirmation? → A: **Option B** — a single item follows the setting; two or more items always show one confirmation regardless of the setting.
- Q: Should long batch operations (Trash, Move, Copy, New Folder from Selection) show progress and allow cancelling? → A: **Option B** — after `1 s`, show progress (`n` of total) with a Cancel button; cancelling rolls back every item already processed, so a batch either completes fully or leaves nothing changed.
- Q: If `⌘Z` after a batch Trash finds some items gone (for example, the Trash was emptied), what should happen? → A: **Option A** — restore every item that can be restored, report how many failed with the first few names, and clear the Undo slot.
- Q: For items selected inside a `.zip`/`.cbz`, which size should Show Info display? → A: **Option B** — uncompressed size as the primary total, with the compressed size shown as secondary information.
- Q: Should right-drag gestures and edge click also work in the browser grid? → A: **Option B** — both are single view only; in the browser, a right click always opens the card context menu. `W`/`S` keys work in both views.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - macOS 26 Platform Baseline (Priority: P1)

As the maintainer, I want the app to target `macOS 26` or later only, and every automated verification to run on `macOS 26` (and newer) runners, so that one obsolete OS no longer blocks merges with SDK-only compile failures and every feature can rely on `macOS 26` system behavior without compatibility branches.

**Why this priority**: It is foundational. Every later story builds against the new baseline. `017` already lost two CI cycles to `macOS 15`-only SDK errors.

**Independent Test**: Inspect the shipped app's declared minimum OS, the CI/release/governance workflow definitions, and the bilingual README/CAPABILITIES/ROADMAP/FIRST_LAUNCH documents. Confirm `macOS 15` appears nowhere as a supported or verified target. Run the full pipeline and confirm every required check runs on `macOS 26` runners and passes.

**Acceptance Scenarios**:

1. **Given** the packaged app, **When** its declared minimum system version is read, **Then** it states `26.0` (no `15.x`).
2. **Given** a pull request, **When** CI runs, **Then** no job runs on a `macOS 15` runner, and build, tests, TSan, ASan, packaging, launch verification, and E2E all run and pass on `macOS 26`.
3. **Given** the baseline change has merged, **When** a user on `macOS 15` reads the release notes, **Then** they state that `macOS 15 Sequoia` and earlier are not supported (FR-000).
4. **Given** a release tag after the baseline change, **When** the release workflow runs, **Then** every build/verify/package job uses `macOS 26` (or newer) runners and the release notes list `macOS 15` under excluded targets.
5. **Given** the user-facing documents (Korean and English), **When** a reader checks system requirements, **Then** both languages state `macOS 26 or later, Apple Silicon` and agree with each other.
6. **Given** a launch attempt on `macOS 15`, **When** the user opens the app, **Then** the operating system refuses to launch it through its standard minimum-version message (no crash, no partial launch).

---

### User Story 2 - Hold-to-Zoom & View Locks (Priority: P2)

As a power user inspecting images, I want to press and hold to temporarily see an image at 100% or fit-to-window, and to lock rotation or zoom so they carry across images, so that I can check detail and compare a series consistently without re-adjusting every image.

**Why this priority**: The highest-value single-view polish from the deferred scope. It works with no new browser features.

**Independent Test**: In single view, hold the left button on an image and confirm it shows at 100% around the pointer, then returns on release. Hold the right button and confirm fit-to-window. Enable rotation lock, rotate, and advance through several images. Confirm each keeps the rotation. Repeat with zoom lock.

**Acceptance Scenarios**:

1. **Given** single view at any zoom, **When** the user holds the left mouse button still for at least `300 ms`, **Then** the image shows at 100% centered on the pointer position, and releasing restores the previous zoom and pan exactly.
2. **Given** single view at any zoom, **When** the user holds the right mouse button still for at least `300 ms` (whether right-drag gestures are on or off), **Then** the image shows fit-to-window until release, then restores the previous view.
3. **Given** a press shorter than `300 ms` or a press that moves more than the drag threshold, **When** released, **Then** it behaves exactly as today's click or drag (pan), with no zoom flash.
4. **Given** rotation lock is on and the current rotation is 90°, **When** the user moves to the next or previous image (including across containers), **Then** the new image opens at 90°.
5. **Given** zoom lock is on at 200% (relative to fit), **When** the user moves to another image, **Then** the new image opens at 200%, centered. **Given** the user then zooms to 300% with the lock still on, **When** moving on, **Then** the next image opens at 300% (Q4: A).
6. **Given** a lock is turned off, **When** the user moves to another image, **Then** today's default (fit, 0° view rotation) applies.
7. **Given** either lock is on, **When** viewing, **Then** a small localized indicator shows which lock is active, and the state survives app relaunch.

---

### User Story 3 - Configurable Mouse: Right-Drag Gestures, Wheel Mode & Edge Click (Priority: P2)

As a mouse-heavy user, I want optional right-button drag gestures and matching `W`/`S` keys, a choice of what the scroll wheel does, and optional click-to-navigate at the left/right edges, so that I can browse a large collection with one hand.

**Why this priority**: Shares the single-view input layer with US2. Every option is off or unchanged by default, so existing users see no change.

**Independent Test**: Enable right-drag gestures in Settings. In single view, right-drag left/right/up/down and confirm each action and its on-screen hint. Press `W` and `S` and confirm the same actions. Switch the wheel mode to zoom, adjust sensitivity, and confirm. Enable edge click and click each edge.

**Acceptance Scenarios**:

1. **Given** right-drag gestures are enabled, **When** the user right-drags at least `40 pt` mostly in one direction and releases, **Then** left = previous container (same as `A`), right = next container (same as `D`), up = go up to the parent container (same as `⌘↑` / `W`), down = back in history (same as `⌘[` / `S`, Q3: A).
2. **Given** a right-drag is in progress, **When** it passes the threshold, **Then** a brief localized hint names the pending action, and dragging back below the threshold cancels it.
3. **Given** right-drag gestures are disabled (default), **When** the user right-clicks, **Then** the context menu opens exactly as today.
4. **Given** single view with no modifier keys, **When** the user presses `W` or `S`, **Then** go up / back in history runs, subject to the same disabled states as `⌘↑` / `⌘[`.
5. **Given** wheel mode is "navigate" (default, today's behavior), **When** the wheel ticks once, **Then** exactly one image advances. **Given** wheel mode is "zoom", **When** the wheel turns, **Then** the image zooms around the pointer, and `⌥`+wheel performs the other mode.
6. **Given** wheel sensitivity is changed (5 steps, default = today's behavior), **When** the wheel turns, **Then** the navigate threshold or zoom rate scales accordingly.
7. **Given** edge click is enabled, **When** the user clicks within the outer 15% of the image area on the left or right and the image is at fit zoom, **Then** previous/next image runs; when zoomed in, clicks keep their pan behavior.
8. **Given** hover tooltips are turned off, **When** the pointer rests on toolbar and canvas controls, **Then** no tooltip appears (accessibility labels remain).

---

### User Story 4 - Browser Multi-Select, New Folder from Selection & Show Info (Priority: P3)

As a collector organizing files, I want to select several items in the browser, act on them together, gather them into a new folder, and see their combined count and size, so that I can sort a folder without switching to Finder.

**Why this priority**: The broadest change (selection model, file writes, context menu). It builds on `015` file operations, so it is last.

**Independent Test**: In the browser, `⌘`-click three items and `Shift`-click a range. Confirm the highlight and count. Choose Show Info and confirm the count and total size against Finder. Choose New Folder from Selection, name it, and confirm the files moved and one `⌘Z` restores them. Inside an archive, confirm both actions are disabled.

**Acceptance Scenarios**:

1. **Given** the browser, **When** the user `⌘`-clicks items, **Then** each toggles in the selection without opening. **When** the user `Shift`-clicks, **Then** the range from the anchor is selected. A plain click still opens the item (`017` Q4).
2. **Given** a multi-selection, **When** the user presses `⌘A`, **Then** all visible (filter-respecting) items are selected. **When** the user presses `Esc` or clicks empty space, **Then** the selection clears.
3. **Given** a multi-selection, **When** the user opens Show Info, **Then** a popover shows item count, cumulative size, and per-kind counts (images, videos, folders, archives). **Given** exactly one image, **Then** it also shows the dimensions, the capture date, and the EXIF camera fields when those are available.
4. **Given** a selection of regular files in a writable folder, **When** the user chooses New Folder from Selection and confirms a name, **Then** a uniquely named folder is created in the current folder and every selected file moves into it on the same volume, never overwriting.
5. **Given** New Folder from Selection fails partway, **When** the failure happens, **Then** already-moved files roll back to their original names and a localized error names the failing item.
6. **Given** a completed New Folder from Selection, **When** the user presses `⌘Z`, **Then** the files return to their original locations and the now-empty new folder is moved to the Trash, never permanently deleted (single-slot Undo from `015`).
7. **Given** a selection inside a `.zip`/`.cbz` container, or one that includes folders, archives, or cross-volume items, **When** the context menu opens, **Then** New Folder from Selection is disabled with a localized reason. Show Info stays available.
8. **Given** a multi-selection, **When** the user chooses Move to Trash, Copy/Move to…, or a color tag, **Then** the existing `015` actions apply to every selected item with one confirmation. One `⌘Z` restores the whole batch for Trash and Move. Copy and color tags stay outside Undo, as in `015`. No permanent-delete action (`Shift+Delete`) exists anywhere.

---

### Edge Cases

- **Gesture vs. click disambiguation**: A press that moves beyond the drag threshold before `300 ms` is a pan (left) or gesture (right). It never triggers hold-to-zoom. A right press held still for `300 ms` with gestures enabled is hold-to-fit, not a gesture.
- **Modal and text-input guards**: Hold-to-zoom, right-drag gestures, `W`/`S`, edge click, and multi-select shortcuts are suppressed while `TrashConfirmationOverlay`, `ArchivePasswordOverlay`, `RenameOverlay`, the New Folder name prompt, or any text field (including the `⌘F` bar) holds focus. One exception: card clicks, `⌘`-clicks, and `Shift`-clicks still work while only the `⌘F` field has focus, because a click is not typed text. File commands (Move to Trash, Undo, Rename, Move to…, Copy to…, Tags, New Folder from Selection) are also blocked while any of these overlays or the batch progress overlay is open, whether they come from the menu bar, a card menu, or a key. While only a text field has focus, `⌘⌫` and `⌘Z` belong to that field, and the other file commands stay available from the menus.
- **`017` boundary arming**: A `W`/`S` key, gesture, or edge click counts as non-boundary input and disarms the `017` two-press boundary confirmation, except edge-click previous/next, which keeps it armed like `←`/`→`.
- **Locks with animated and video media**: Zoom lock applies to animated images. Rotation and zoom locks do not apply to inline video playback, and the lock indicator shows that. Right-drag gestures work while a video is shown. Hold-to-zoom, edge click, and the wheel mode do not apply to video, and the player keeps its own clicks, scrolling, and context menu.
- **Locks vs. EXIF orientation**: Lock rotation is a view-only offset added on top of the EXIF-corrected orientation. It never rewrites files.
- **Zoom lock beyond limits**: The locked zoom is always kept within the viewer's global zoom range (`10%`–`3200%` relative to fit, the existing limits). A locked value outside that range (for example from an edited settings file) clamps to the nearest limit and shows a brief notice. Wheel zoom that starts from Actual Size uses the same range: when the size on screen is already outside it (for example a tiny icon at 100%), the first step goes to the nearest limit without a notice.
- **Trackpad**: Trackpad pinch and two-finger scroll behave exactly as today. Wheel mode applies only to discrete wheel or synthetic-wheel input. Force Touch is out of scope.
- **Multi-select and filtering**: Changing the `⌘F` filter, sort order, or container clears the selection. Hidden items are never acted on.
- **Partial Undo**: When undoing a batch Trash or Move and some items can no longer be restored (Trash emptied, destination name now taken, file moved elsewhere), every restorable item is restored, a localized notice reports the failed count and the first three names, and the Undo slot is cleared. Nothing restored is re-trashed, and nothing is overwritten (follow-up Q3: A).
- **Cancelled or failed batches**: A cancelled or failed batch leaves no Undo record, because nothing changed. When a batch completes, its single Undo record covers every item.
- **Quitting during a batch**: Quitting (`⌘Q`, log out, or shut down) while a file operation runs waits for a safe end. A batch Trash, Move, Copy, or New Folder from Selection is cancelled and rolled back; Undo and tagging finish. Then the app quits. If the rollback fails, the app stays open and shows the message. The last viewer window does not close while an operation runs, so its progress and messages stay visible.
- **Settings during a batch**: A recursive-subfolders change made while an operation runs is applied to the list when the operation ends.
- **Several windows**: `⌘F` moves the focus to the filter field of the key window only.
- **Name collisions**: The proposed folder name ("New Folder", localized) gets a numeric suffix when taken. User-entered names are validated with the `015` rename rules (no `/`, `:`, leading `.`, empty, or over-length names).
- **Mixed-volume selection**: Items on a different volume than the current folder make New Folder from Selection fail closed (disabled) instead of a non-atomic copy and delete.
- **`macOS 15` user upgrade path**: No `macOS 15`-compatible native build is published (FR-000). `macOS 15` users must upgrade to `macOS 26`. Settings and favorites saved by `017` load unchanged on `macOS 26`.
- **Browser right click**: In the browser grid, right-drag gestures and edge click never apply; a right click on a card always opens its context menu, whatever the gesture setting (follow-up Q5: B).
- **Settings defaults**: All new settings default to today's behavior (gestures off, wheel navigate, sensitivity middle, edge click off, tooltips on, locks off). Missing, unreadable, or unknown values normalize to these defaults. A readable number outside its range clamps to the nearest limit.

## Requirements *(mandatory)*

### Functional Requirements

**Platform baseline (US1)**

- **FR-000** *(Q1: A, revised 2026-12-22)*: No final `macOS 15` pre-release is published. The user dropped it to remove the `macos-15` runner sooner, since that runner's queue was blocking merges. Release notes MUST state that `macOS 15 Sequoia` and earlier are not supported. The first native release, `v2.0.0-alpha.1`, targets `macOS 26`. The release workflow MUST take the bundle version from the tag (research R5).
- **FR-001**: The app, the `DecoderService.xpc` helper, and all package targets MUST declare `macOS 26` as the minimum deployment target. `macOS 15` MUST NOT be built for, tested on, or claimed as supported.
- **FR-002**: Every continuous-integration, release, and governance-audit job MUST run on `macOS 26` (or newer) Apple Silicon runners only. Required merge checks MUST be satisfied without any `macOS 15` job.
- **FR-003**: Availability guards whose only purpose was `macOS 15` compatibility MUST be removed or simplified to the new baseline. Guards for APIs newer than `macOS 26` remain required.
- **FR-004**: Korean and English user-facing documents (README, CAPABILITIES, ROADMAP, FIRST_LAUNCH, CHANGELOG, release notes) MUST state `macOS 26 or later, Apple Silicon`, list `macOS 15` as excluded, and stay in parity.
- **FR-005**: The capability register's "Core" tier MUST be redefined as verified on `macOS 26+ arm64`, with no capability lost in the move.

**Hold-to-zoom & locks (US2)**

- **FR-006**: In single view, holding the left mouse button still for `>= 300 ms` MUST show the image at 100% (Actual Size: one image pixel per display pixel) around the pointer until release. Holding the right button still for `>= 300 ms` MUST show fit-to-window until release. Release MUST restore the prior zoom, pan, and rotation exactly.
- **FR-007**: Rotation lock and zoom lock MUST be independent toggles, reachable from the View menu with keyboard shortcuts, persisted across launches, and applied on every image change, including sibling-container jumps and history navigation. While a lock is on, any user rotation or zoom change updates the locked value (Q4: A); temporary hold-to-zoom (FR-006) MUST NOT change it. The zoom lock carries the zoom mode as well as the value: locked at fit, every image opens at fit; locked at Actual Size, every image opens at Actual Size; otherwise the locked percentage is relative to fit.
- **FR-008**: While any lock is on, a localized, VoiceOver-labeled indicator MUST be visible in single view.

**Mouse configuration (US3)**

- **FR-009**: An optional "right-drag gestures" setting (default off) MUST, in single view only (follow-up Q5: B), map right-drag left/right/up/down (`>= 40 pt`, dominant axis) to previous container, next container, go up, and back in history, with a live localized hint and cancel-by-return.
- **FR-010**: Unmodified `W` and `S` MUST perform go up and back in history in single view and browser, with the same enabled/disabled rules as `⌘↑` and `⌘[`.
- **FR-011**: A wheel-mode setting MUST offer "navigate" (default, unchanged behavior) and "zoom", with `⌥` temporarily selecting the other mode, plus a 5-step sensitivity setting whose middle step equals today's behavior.
- **FR-012**: An optional edge-click setting (default off) MUST, in single view only (follow-up Q5: B), navigate previous/next when clicking within the outer 15% of the left or right image area at fit zoom.
- **FR-013**: A setting MUST allow turning hover tooltips off without removing accessibility labels.

**Multi-select & context menu (US4)**

- **FR-014**: The browser MUST support `⌘`-click toggle, `Shift`-click range, `⌘A` select-all (filter-respecting), and `Esc` / empty-click clear, with a visible selected count. Plain single-click keeps the `017` open-immediately behavior.
- **FR-015**: Existing `015` actions (Move to Trash, Copy/Move to…, color tags, Reveal, Copy File) MUST apply to the whole selection with one confirmation. Batch Trash of two or more items MUST always show one confirmation, even when `confirmBeforeTrash` is off. A single item keeps following that setting (follow-up Q1: B). Batch Trash and batch Move MUST be recorded as one Undo step (single slot, `015` Q4: A). Copy and color tags stay outside Undo, matching `015`. With a browser selection, every file command, including those in the menu bar, MUST act on the selection and never on an unselected current image. Rename MUST act on the selected item when exactly one image or video is selected, and MUST be disabled with a localized reason for two or more items, or for a folder or archive.
- **FR-016**: "New Folder from Selection" MUST create a uniquely named folder in the current writable folder and move the selected regular files into it on the same volume, atomically with rollback on failure, recorded as one `⌘Z` Undo step. It MUST be disabled for archive contents, folders/archives in the selection, cross-volume items, or read-only locations.
- **FR-017**: "Show Info" MUST display item count, cumulative size, and per-kind counts for any selection. File and archive sizes MUST show immediately. Folder sizes MUST be summed recursively in the background (not following symlinks, staying inside authorized locations) behind a localized "Calculating…" state, then update the total. Closing the popover or changing the selection MUST cancel the calculation (Q2: B). For a single image it MUST also display dimensions, capture date, and available EXIF camera fields. File sizes and metadata MUST come from already-authorized locations only. For items inside a `.zip`/`.cbz` container, the total MUST be the sum of the entries' uncompressed sizes, with the compressed total shown as secondary text. Both come from the existing archive index (`ArchiveEntryDescriptor.uncompressedSize`, `ArchiveEntryDescriptor.compressedSize`), so no new archive parsing is added (follow-up Q4: B).
- **FR-015a** *(follow-up Q2: B)*: Any batch Trash, Move, Copy, or New Folder from Selection still running after `1 s` MUST show localized progress (`n` of total) with a Cancel button. Cancelling, like any mid-batch failure, MUST roll back every item already processed, and the item in progress when it left a partial result (Trash → restore, Move → move back, Copy → move the copies it created, including a partly copied folder, to the Trash, Group → move files back and move the empty folder to the Trash), so the batch completes fully or leaves the user's files as they were. Rollback MUST NOT permanently delete anything; reversible Trash movement is the only removal path (Constitution VII). A rollback step that itself fails MUST stop and report both errors. While rolling back, after `1 s` since the start, it MUST show localized progress (`n` of total) without a Cancel button. Every reported error MUST be localized and name its item. Quitting MUST NOT leave a batch half finished (Edge Cases, "Quitting during a batch").
- **FR-015b**: Undo of a multi-item action and multi-item color tagging MUST keep controls responding within `100 ms` for up to `10,000` items. After `1 s` they MUST show localized progress (`n` of total) without a Cancel button, because stopping midway would leave files half restored or half tagged. Other file actions stay blocked until they finish. Partial Undo rules still apply. Every other command on a selection, including Copy File, keeps the same `100 ms` limit.
- **FR-018**: No permanent-delete action (`Shift+Delete` or equivalent) MUST exist. Trash remains the only deletion path (Constitution).

**Cross-cutting**

- **FR-019**: All new inputs MUST be suppressed while any modal overlay or text field holds focus. File commands MUST be suppressed while any modal overlay is open, and MUST NOT take editing keys from a focused text field. Edge Cases, "Modal and text-input guards" lists the commands and the one exception. New inputs MUST also disarm the `017` boundary confirmation as described in Edge Cases.
- **FR-020**: All new settings MUST default to current behavior, normalize missing, unreadable, or unknown values to defaults, clamp out-of-range numbers to the nearest limit, and be presented in Settings with Korean and English strings in parity.
- **FR-021**: All new user-visible strings, hints, indicators, and menu items MUST be localized in Korean and English and exposed to VoiceOver.

### Key Entities

- **Platform Baseline**: Minimum supported OS (`macOS 26`), architecture (`arm64`), and the set of verification runners. It is referenced by build settings, CI, release, docs, and the capability register.
- **View Lock State**: Rotation lock (on/off + locked quarter-turn offset) and zoom lock (on/off + locked zoom mode and factor). The locked values follow the user's latest rotation/zoom while on (excluding hold-to-zoom). Persisted and applied on image change.
- **Mouse Input Preferences**: Right-drag gestures enabled, wheel mode (navigate/zoom), wheel sensitivity (1–5), edge click enabled, hover tooltips enabled.
- **Gesture**: Direction (left/right/up/down), mapped action, threshold state (pending/committed/cancelled).
- **Browser Selection**: Ordered set of selected item identities within the current container and filter, plus range anchor. Cleared on container, filter, or sort change.
- **Selection Info Summary**: Count, cumulative byte size, per-kind counts, optional single-image metadata, and folder-size calculation state (calculating / complete / cancelled).
- **Group-into-Folder Operation**: Target folder name, source items, per-item move results, rollback record. One Undo entry.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: 100% of required merge checks and release jobs run on `macOS 26`+ runners, and zero workflow jobs reference `macOS 15`.
- **SC-002**: The packaged app reports minimum OS `26.0`, and all bilingual documents state the same requirement (0 mismatches in the parity check).
- **SC-003**: A merge-to-green pull request needs zero fixes for SDK-version-only compile differences across the pipeline (previously 2 fix commits in `017`).
- **SC-004**: Hold-to-zoom appears within `100 ms` of the `300 ms` hold threshold and restores the prior view with zero drift in zoom or pan.
- **SC-005**: With a lock on, 100% of image changes (next/previous, container jump, history) preserve the locked rotation or zoom across a 100-image sequence.
- **SC-006**: Every right-drag gesture direction and `W`/`S` key performs its action on the first attempt in 95% of trials, with zero accidental context-menu openings when gestures are enabled.
- **SC-007**: Show Info for a selection of 1,000 files shows count and total size within `1 s`. With folders in the selection, the immediate part appears within `1 s` and the final recursive total matches Finder's total exactly.
- **SC-008**: New Folder from Selection moves 500 files with zero data loss and zero overwrites, and a single `⌘Z` restores 100% of them. Injected mid-operation failures leave 0 files displaced.
- **SC-009**: With all new settings at their defaults, existing `013`–`017` interaction tests pass unchanged (zero behavior regression).

## Assumptions

- "macos-15 제외" means dropping `macOS 15` as a supported and verified platform (minimum OS raised to `macOS 26`), not only removing a CI runner. Keeping the `macOS 15` support claim without verifying it would violate the constitution's verification gates.
- The constitution was amended to `v5.0.0` (MAJOR: platform support removed) before planning, and to `v5.1.0` (MINOR: reversible file operations, responsiveness at scale, packaged-app check) on 2026-12-22. Both amendments ran through `/speckit-constitution`, not this spec.
- `macOS 27` runners are added to CI only when GitHub offers them generally. Until then, `macOS 26` is the single required runner.
- No migration code is needed for settings or bookmarks, since they are OS-version-independent. No `macOS 15` build is published (FR-000); the release notes say `macOS 15` and earlier are not supported.
- The hold threshold (`300 ms`), gesture threshold (`40 pt`), edge zone (15%), and sensitivity scale (5 steps) are defaults chosen from common viewer conventions and may be tuned during planning without changing behavior contracts.
- `A`/`D` keep their `017` meaning (sibling container jump). Right-drag left/right reuse that meaning, so gestures add no new navigation semantics.
- Mouse side buttons keep their `017` behavior and settings.
- Native window tabs, Always-on-Top, and Vision OCR/QR remain deferred to `019`. Signing/notarization stays in `020`, and the performance harness stays in `021`.
- Delivery is two-phased (Q5: A): Phase ① = US1 (FR-000–FR-005) in its own pull request; Phase ② = US2–US4 (FR-006–FR-021) in a later pull request built on the merged `macOS 26` baseline. Each phase is independently mergeable and releasable.
- `017` (PR #21) merges before `018` implementation starts. `018` builds on its navigation, history, and boundary models.
