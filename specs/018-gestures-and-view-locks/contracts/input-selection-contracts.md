# Contracts: `018` Input, Locks, Selection & Platform Baseline

These are behavioral contracts for UI-facing interfaces. Each contract lists the observable
guarantees that tests MUST assert. Types are defined in [data-model.md](../data-model.md).

## C1. Pointer press classification (FR-006)

| Given | Event sequence | Result |
|-------|----------------|--------|
| left button, no movement | press, then 300 ms elapses | `beginHold(.left)`: 100% zoom anchored at the press point |
| hold active | release | `endHold`: the prior transform is restored exactly (zoom, pan, and turns are bit-equal) |
| any button | press, release at < 300 ms, movement < 4 pt | `click`. Double-click (`clickCount == 2`) keeps the existing fullscreen toggle |
| left button | press, move ≥ 4 pt before 300 ms | `dragStart(.left)`: pan when zoomed in, otherwise nothing (today) |
| right button, gestures on or off | press, then 300 ms elapses with movement < 4 pt | `beginHold(.right)`: fit-to-window until release (a held-still right press is never a gesture) |
| right button, gestures off | press, quick release | context menu opens (today) |
| any | overlay or text focus active | no classification; the event passes through to the focused control |

## C2. Right-drag gestures (FR-009, Q3: A)

- Enabled only when `rightDragGesturesEnabled == true`, and only in single view. In the browser, a
  right click always opens the card context menu (follow-up Q5: B).
- A right press is resolved as `dragStart(.right)` (C1). Once the displacement is ≥ 40 pt and on
  a dominant axis (ratio ≥ 2), a localized hint shows the pending action.
- On release beyond the threshold, the mapped `GalleryCommand` is dispatched through
  `ShortcutGate`. It has the same disabled states as its keyboard twin.
- Releasing below the threshold, or after dragging back under it, dispatches nothing and opens
  no context menu.
- A right click with no drag still opens the context menu, even when gestures are on.
- Gestures disarm the `017` boundary confirmation (`noteNonBoundaryInput`).
- Gestures also work while a video is shown. The player keeps its own clicks, scrolling, and context
  menu, and with gestures off nothing changes.

## C3. Keys `W` / `S` (FR-010)

- `W` maps to `goUpKey`, which runs the same action as `⌘↑`.
- `S` maps to `historyBackKey`, which runs the same action as `⌘[`.
- The keys work only when no modifier is held. They are suppressed by overlays, text fields
  (including the `⌘F` bar), and the New Folder prompt.
- When the twin command is disabled (at the authorized root, or with an empty history), the key
  does nothing and posts no notice.

## C4. View locks (FR-007, FR-008, Q4: A)

- Menu: View › Rotation Lock (`⌥⌘R`), View › Zoom Lock (`⌥⌘Z`). Both are checkmark toggles.
- When a lock is turned on, it captures the current rotation or zoom, including the zoom mode
  (fit, Actual Size, or a percentage relative to fit).
- While a lock is on, every user rotation or zoom updates the locked value. Hold-to-zoom never
  updates it.
- Every image change applies `ViewLockPolicy.initialTransform`: next/previous, wheel, edge click,
  container jump, history back/forward, boundary auto-advance, and thumbnail click.
- The zoom lock stays within `ViewTransform.minZoom…maxZoom` (`0.1…32.0`). A value outside that range
  clamps to the nearest limit, and a notice is posted.
- The indicator is visible while any lock is on, and VoiceOver reads it as "Rotation lock on",
  "Zoom lock on", or both.
- Locks persist through relaunch. Turning a lock off restores the defaults on the next change.

## C5. Wheel and edge click (FR-011, FR-012)

- Sensitivity `3` in `.navigate` mode behaves the same as today's debouncer (regression test with
  the existing fixtures).
- `⌥` inverts the mode for that event only.
- Trackpad scroll and pinch are unchanged at every setting.
- Edge click applies only in single view, only at fit zoom, only in the outer 15% of the image rect, and only when the
  setting is enabled. It counts as boundary input for the `017` two-press confirmation.

## C6. Browser selection (FR-014)

| Input | Effect |
|-------|--------|
| click | clear the selection, open the item (`017` Q4) |
| `⌘`-click | toggle the item; the anchor moves to it; nothing opens |
| `Shift`-click | select from the anchor to the item in visible order |
| `⌘A` (browser focused, no text focus) | select every visible item |
| `Esc` / click on empty space | clear the selection |
| filter, sort, or container change | clear the selection |

- The toolbar media summary shows "N selected" while N > 0.
- Selected cards have a distinct accessible state (`isSelected` trait).

## C7. Batch actions (FR-015, FR-018)

- Move to Trash, Copy to…, and Move to… run once over the selection with one confirmation. The
  confirmation shows the count and the first three names. Trash of two or more items always
  confirms, even with `confirmBeforeTrash` off. A single item follows the setting (follow-up
  Q1: B).
- A batch still running after `1 s` shows progress (`n` of total) and a Cancel button. Cancel or
  any failure rolls back every processed item:
  - Trash → restore;
  - Move → move back;
  - Copy → created copies to the Trash;
  - Group → files back and the empty folder to the Trash.

  A cancelled or rolled-back batch leaves no Undo record (FR-015a).
- While rolling back, progress (`n` of total) shows without Cancel. Errors are localized and name the
  item.
- Quitting while an operation runs waits: a batch is cancelled and rolled back, Undo and tagging
  finish, then the app quits. A failed rollback keeps the app open with the message. The last viewer
  window does not close while an operation runs.
- Undo is one slot. After batch Trash or batch Move, one `⌘Z` restores every item of that batch. Batch
  Copy is not undoable, as in `015`.
- Color tags apply to every selected item. Tags are outside Undo, as in `015`.
- Menu-bar file commands act on the selection when there is one. Rename needs exactly one selected
  image or video; otherwise it is disabled with a localized reason.
- File commands are refused while any modal overlay or the batch progress overlay is open (FR-019).
- Undo of a batch and multi-item tagging show progress after `1 s` without Cancel (FR-015b).
- Partial Undo: when some items can no longer be restored, every other item is restored, a notice
  gives the failed count and the first three names, and the Undo slot is cleared (follow-up Q3:
  A).
- No permanent-delete command exists in any menu or key binding (a test enumerates both).
- Inside an archive: every mutating action is disabled. Show Info and Reveal parent archive stay
  enabled.

## C8. New Folder from Selection (FR-016)

- Enabled only when `GroupIntoFolderPlan.validate` returns `.ok`. Otherwise the menu item is
  disabled and its help text gives the localized reason.
- A name prompt overlay opens with a unique default name. The name is validated with the `015`
  rename rules.
- On success:
  - the folder exists in the current folder;
  - every selected file is inside it with its original name;
  - the browser refreshes and highlights the new folder card;
  - one Undo record of type `groupIntoFolder` is stored.
- On failure or cancel at item k: items 1…k-1 are moved back, the empty folder is moved to the
  Trash, and an error names item k. Nothing is overwritten or permanently deleted.
- `⌘Z` puts the files back and moves the folder to the Trash only if it is empty.

## C9. Show Info (FR-017, Q2: B)

- File and archive bytes plus the kind counts render immediately.
- With folders in the selection, a "Calculating…" row updates once the background sum finishes.
  Closing the popover or changing the selection cancels it (no further UI updates).
- For one image, the popover also shows dimensions, capture date, and camera fields from the XPC
  `inspectMetadata`, or from the existing archive-entry decode reply inside a `.zip`/`.cbz`. Missing fields are omitted, not shown as empty strings.
- Inside a `.zip`/`.cbz`, the total is the uncompressed size, with the compressed size as
  secondary text, both read from the existing archive index (follow-up Q4: B).
- Paths shown are redacted basenames only.

## C10. Platform baseline (FR-000–FR-005)

- The built `.app` and `DecoderService.xpc` both report `LSMinimumSystemVersion = 26.0`
  (`assert-macos-bundle.sh`).
- `verify-repo-governance.py` fails when any of these hold:
  - a workflow references `macos-15`;
  - a plist template's minimum is not `26.0`;
  - `Package.swift` lacks `.macOS(.v26)`;
  - a ko/en support claim of `macOS 15+` remains.
- The release notes template says `macOS 15 Sequoia` and earlier are not supported, with no
  `macOS 15` status line (FR-000 revised).
- `release.yml` runs `package-macos.sh` with `IMAGEVIEWER_VERSION="${TAG#v}"` (research R5).
