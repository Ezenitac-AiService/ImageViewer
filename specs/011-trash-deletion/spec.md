# Feature Specification: Reversible Trash Deletion & Keyboard-Navigable Confirmation

**Feature Branch**: `011-trash-deletion`

**Created**: 2026-12-21

**Status**: Draft

**Input**: Real end-user feedback `U7` / `U10b` following merged `008-core-viewer-ux`, `009-xpc-decoder-isolation`, and `010-thumbnail-strip` (`main` @ `0cc6784`): allow users to move the active image to the system Trash safely with a keyboard-navigable confirmation dialog (`←`/`→` arrow keys switching Cancel vs. Move to Trash, `Enter`/`Space`, `Esc`) and smooth advancement to the next image, updating the app's permission boundary from read-only to user-selected read-write only via explicit governance approval (Constitution `v4.3.0`).

## Clarifications

### Session 2026-12-21

- Q1: Should we approve the Constitution `v4.3.0` amendment upgrading the main app sandbox permission from `user-selected.read-only` to `user-selected.read-write` while keeping `DecoderService.xpc` strictly read-only? → A: **Approved (Option A)** — main app `user-selected.read-write` solely for reversible user-initiated Trash operations; isolated decoder helper remains strictly read-only.
- Q2: Which button should receive initial default focus in the confirmation dialog? → A: **Cancel (safe default, Option A)**, paired with a **"Remember my choice"** checkbox: when checked and the user confirms **Move to Trash**, future deletions skip the confirmation dialog automatically (persisting `confirmBeforeTrash = false`, re-enableable in Settings). Checking it and clicking **Cancel** MUST NOT suppress the dialog.
- Q3: How many trashed items should `⌘Z` Undo retain? → A: **Most recent 1 item within the active folder session (Option A)**, automatically cleared when switching folders or starting a new session.
- Q4: How should `←`/`→` interact with the "Remember my choice" checkbox? → A: **`←`/`→` toggles strictly between Cancel and Move to Trash (Option A)**; **`Tab`** reaches the "Remember my choice" checkbox (`Space` toggles it).

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Move Active Image to Trash (Priority: P1)

As a macOS user reviewing photos or manga pages inside an authorized folder, I want to press the Delete shortcut (`Delete` or `⌘⌫`) or choose the menu command to move the currently viewed image to the system Trash (never permanent unrecoverable deletion) and automatically view the next remaining image.

**Why this priority**: Directly resolves real end-user feedback `U7` (deleting unwanted images quickly while browsing a folder without switching out to Finder).

**Independent Test**: Open a folder with multiple images, trigger Move to Trash on an image, confirm deletion, verify the file moves into the system Trash (recoverable), verify it disappears from the active session and thumbnail strip, and verify the viewer smoothly displays the next image (or the previous image if the last item was removed, or an empty state if the sole image was removed).

**Acceptance Scenarios**:

1. **Given** a folder containing multiple images is open, **When** the user invokes Move to Trash and confirms, **Then** the active file is moved to the system Trash, removed from the session list and thumbnail strip, its cached thumbnail and full-resolution entry are purged, and the viewer displays the next image (or previous image when deleting the last item).
2. **Given** the folder contains only one image (or the app is in single-file mode), **When** the user confirms Move to Trash, **Then** the file moves to the system Trash and the viewer returns cleanly to the empty welcome state without crashing.
3. **Given** the target file resides on a read-only volume, lacks write permission, or fails to move to Trash, **When** the user confirms deletion, **Then** the file remains untouched in the session, no false removal occurs, and a clear localized error message is shown.

---

### User Story 2 - Keyboard-Navigable Confirmation Dialog (Priority: P1)

As a keyboard-first user sorting hundreds of images, I want the delete confirmation dialog to support full arrow-key navigation (`←`/`→` to move focus between Cancel and Move to Trash), `Enter`/`Space` to confirm the focused choice, and `Esc` to cancel immediately so I never have to reach for the mouse.

**Why this priority**: Directly resolves real end-user complaint `U10b` ("삭제 확인 창에서 좌/우 화살표 키로 버튼 이동이 안 되어 불편함").

**Independent Test**: Press Delete / `⌘⌫` to open the confirmation dialog, press `←` and `→` to verify visible focus moves cleanly between Cancel and Move to Trash, press `Enter` or `Space` to execute the focused action, and press `Esc` to dismiss without deleting.

**Acceptance Scenarios**:

1. **Given** the delete confirmation dialog is open, **When** the user presses `←` or `→`, **Then** the active keyboard focus visibly moves between the Cancel and Move to Trash buttons without wrapping errors or triggering main-viewer image navigation behind the dialog.
2. **Given** the delete confirmation dialog is open and Cancel is focused (safe default), **When** the user presses `Enter` or `Esc`, **Then** the dialog closes immediately and the image is not moved to Trash.
3. **Given** the delete confirmation dialog is open and Move to Trash is focused, **When** the user presses `Enter` or `Space`, **Then** the active image is moved to the system Trash and the dialog closes.

---

### User Story 3 - Configurable Confirmation Preference & Undo Recovery (Priority: P2)

As a power user culling large photo sets, I want the ability to configure whether deletion asks for confirmation (enabled by default for safety) and optionally undo the most recent Trash move when supported on the current volume.

**Why this priority**: Improves high-volume sorting ergonomics while preserving safety-by-default for ordinary users.

**Independent Test**: Toggle the "Confirm before moving to Trash" preference in Settings, verify the preference persists across restarts (defaulting legacy settings files to `true`), and verify the menu bar Undo action restores the last trashed file when applicable.

**Acceptance Scenarios**:

1. **Given** a fresh installation or legacy settings file without the new preference, **When** the app launches, **Then** delete confirmation is **enabled** by default.
2. **Given** the user disables confirmation in Settings, **When** the user presses Delete / `⌘⌫`, **Then** the image moves directly to the system Trash without showing the dialog, while confirmation can be re-enabled in Settings at any time.
3. **Given** an image was moved to Trash during the current session on a Trash-supporting volume, **When** the user invokes Undo (`⌘Z`), **Then** the file is restored to its original location and reappears in the session if permitted by the OS.

---

### Edge Cases

- **No permanent deletion**: Permanent delete (`⌥⌘⌫` / immediate unlink) MUST remain strictly out of scope; only reversible Trash movement is allowed.
- **Background viewer isolation while dialog is open**: Arrow keys (`←`/`→`), Delete, and Space MUST be captured by the confirmation dialog when open and MUST NOT change the active image or start/stop slideshow behind it.
- **In-flight decoding & thumbnail cancellation**: Moving the active image to Trash MUST cancel any in-flight full-resolution or thumbnail decode for that entry before invoking Trash so no stale file handles or error banners flash afterward.
- **Slideshow race prevention (`E1`)**: Opening the confirmation dialog MUST immediately stop any active slideshow and bind the pending deletion strictly to the captured `entryID` and `URL` (never whatever index happens to be active when confirming).
- **Path redaction in dialog and logs**: The confirmation dialog displays the sanitized filename (basename) only—never full host directory paths—and error logs redact host paths.
- **Sandbox & permission boundary (`Constitution v4.3.0`)**: Moving user-selected files to Trash requires upgrading the main app's user-selected file entitlement from read-only to read-write while keeping the isolated decoder helper strictly sandboxed with zero write permissions (`read-only` open file handle only).
- **Symlink / outside-root safety**: The viewer MUST reject moving symbolic links or paths escaping the authorized folder root.
- **Active security scope & `singleFile` Undo boundary (`S2`, `S3`)**: Trash and Undo operations MUST execute inside an active security-scoped resource grant (`startAccessingSecurityScopedResource()`) when reopened via bookmarks. In `singleFile` mode (where only one file, not its parent folder, was authorized), Undo (`⌘Z`) may be unavailable or refused by the OS and MUST fail gracefully with Finder Trash guidance.
- **Network / SMB volume & Undo name collision (`R1`, `R2`)**: Volumes without Trash support (e.g., SMB/NAS) MUST fail closed with a clear localized message and MUST NEVER fall back to permanent deletion (`removeItem`). Undo (`⌘Z`) MUST NEVER overwrite an existing file created at the original path (`Cocoa error 516`). Trash operations MUST invoke the OS Trash API directly without manual outer file-coordination wrapping to prevent deadlocks on cloud-synced folders (`R3`).
- **Bilingual parity & layout bounds**: All dialog titles, buttons, error messages, and settings labels MUST exist in both Korean (`ko`) and English (`en`) with `100%` key parity and pass automated window-bounds layout checks at both landscape and narrow portrait widths.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: Users MUST be able to trigger **Move to Trash** for the currently displayed image via `Delete` / `⌘⌫` and the File/Edit menu command, moving the file reversibly to the system Trash (never permanently unlinking).
- **FR-002**: Deletion confirmation MUST be **enabled by default**, presenting a clear confirmation dialog showing only the sanitized filename (basename), with **Cancel** focused by default (`safe default`), and a **"Remember my choice"** checkbox (unchecked by default). When the user checks "Remember my choice" and confirms **Move to Trash**, future deletions skip the confirmation dialog automatically (`confirmBeforeTrash = false` persisted in Settings, re-enableable anytime). Checking the box and choosing **Cancel** MUST NOT persist suppression.
- **FR-003**: Confirmation MUST use a **custom in-window modal overlay (`ZStack`)** (not native `NSAlert` or detached window sheet) with deterministic keyboard and accessibility focus (`@FocusState` + `@AccessibilityFocusState`) so it behaves identically in windowed and immersive fullscreen modes and is directly verifiable via headless `NSHostingView` layout tests. Pressing `←` or `→` MUST switch visible focus strictly between **Cancel** and **Move to Trash**, `Tab` moves focus to/from the **"Remember my choice"** checkbox (`Space` toggles the checkbox when focused), `Enter`/`Space` activates the focused button, `Esc` cancels, and background pointer/keyboard interactions remain suppressed until the overlay closes (`U1`). Key handling MUST filter strictly on `.down` phase (no `.repeat` firing), return `.handled` to prevent duplicate button/Quick Look triggers, and enforce an in-flight guard so rapid/held keys never delete two images accidentally (`U2`). While the overlay is open, conflicting bare-key menu commands (`←`, `→`, `Space`, rotation, thumbnail mode toggle) MUST be disabled AND guarded inside model actions so `NSMenu` `performKeyEquivalent` never hijacks modal keys (`C1`).
- **FR-004**: After a successful Trash move, the viewer MUST cancel in-flight decodes for that entry, purge its cached full-resolution and thumbnail entries, remove it from the session list and thumbnail strip, and display the next image (or previous image if deleting the last item, or the empty state if no images remain).
- **FR-005**: If the OS refuses the Trash move (read-only volume, missing permission, network volume without Trash support, or file already removed), the viewer MUST fail safely with a localized error message and MUST NOT silently delete permanently or leave the session in an inconsistent state.
- **FR-006**: Users MUST be able to toggle "Confirm before moving to Trash" in Settings, persisted atomically across restarts (`schemaVersion = 1`, backward-compatible optional field defaulting legacy JSON safely to `true`).
- **FR-007**: When Trash movement occurs on a volume supporting restoration, the viewer SHOULD support **Undo Move to Trash** (`⌘Z`) retaining the **most recent 1 trashed item** within the active folder session (cleared automatically on folder switch or new session). Undo MUST fail closed without overwriting existing files (`R2`) and, if macOS App Sandbox denies `.Trashes` access or in `singleFile` mode (`S1`, `S3`), MUST show a localized message directing the user to restore from Trash in Finder.
- **FR-008**: Trash deletion MUST validate that the target path is a regular file strictly inside the currently authorized folder root (or the single explicitly authorized file in single-file mode) and reject symlinks or path-traversal targets.
- **FR-009**: The isolated decoder helper MUST remain strictly read-only with zero write/trash permissions; all Trash operations execute solely in the main app process after explicit user action.
- **FR-010**: All confirmation dialog text, menu commands, settings labels, and error messages MUST be localized in both Korean (`ko`) and English (`en`) with `100%` key parity, redact full host paths, and pass automated layout-bounds checks for both landscape and narrow portrait widths.

### Key Entities

- **TrashDeletionState**: Tracks pending deletion target (sanitized filename and entry identifier), confirmation dialog visibility, active focused button (`cancel` / `moveToTrash`), and the most recent reversible Trash record for Undo.
- **DeletionErrorReason**: Categorized failure reasons (permission denied, read-only or unsupported volume, file missing, symlink/outside-root rejected) mapped to localized messages.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Users can move any authorized image to the system Trash and advance to the next image in 2–3 keystrokes without touching the mouse, and 100% of deleted files appear recoverably in Trash (0 permanent unlinks).
- **SC-002**: 100% of keyboard navigation tests on the confirmation dialog (`←`, `→`, `Enter`, `Space`, `Esc`) move focus and trigger the intended action while completely suppressing background viewer navigation.
- **SC-003**: 100% of negative security tests (symlink targets, outside-root paths, read-only/unsupported failures) fail safely with clear localized errors and zero unintended removals.
- **SC-004**: Confirmation preference defaults to `true` for new and legacy settings files and persists reliably across restarts.
- **SC-005**: All unit, security, layout-bounds (`1280 pt` / `640 pt`), sanitizer (TSan/ASan), bundle entitlement verification (`assert-macos-bundle.sh` enforcing `user-selected.read-write` on main app and **zero write entitlements** on `DecoderService.xpc`, `G1`), Launch Services E2E, and `ko`/`en` governance checks pass cleanly.

## Assumptions

- Built on top of merged `main` @ `0cc6784` (`010-thumbnail-strip`).
- **Governance Dependency**: Implementing `011-trash-deletion` requires a **Constitution `v4.3.0` amendment** explicitly permitting `user-selected.read-write` for the main app solely for reversible user-initiated Trash operations while keeping `DecoderService.xpc` completely read-only.
- Target platform remains Apple Silicon (`arm64`) `macOS 15 (Sequoia)+`; `iOS` remains pending verification.
- Deferred backlog items remaining out of scope for `011-trash-deletion`: `.zip`/`.cbz`/`7z` archive browsing (`U1`/`U10a`).
