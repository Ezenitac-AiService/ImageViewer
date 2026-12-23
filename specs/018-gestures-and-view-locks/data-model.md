# Data Model: `018` Gestures, View Locks, Multi-Select & macOS 26 Baseline

All types are `Sendable` value types in `ImageViewerCore` unless noted. Numbers in parentheses
reference spec FRs, research items (R#), or clarifications (Q#).

## 1. Settings additions (`AppSettings`, FR-020)

`schemaVersion` stays `1`. Every field decodes with `decodeIfPresent` and falls back to the
default. `normalized()` clamps out-of-range numbers to the nearest limit and replaces unknown or
non-finite values with the default.

| Field | Type | Default | Validation / normalization |
|-------|------|---------|-----------------------------|
| `rotationLockEnabled` | `Bool` | `false` | — |
| `zoomLockEnabled` | `Bool` | `false` | — |
| `lockedQuarterTurns` | `Int` | `0` | normalized to `0…3` (same rule as `ViewTransform.quarterTurns`) |
| `lockedZoomScale` | `Double` | `1.0` | finite, clamped to `ViewTransform.minZoom…ViewTransform.maxZoom` (`0.1…32.0`); non-finite → `1.0` |
| `lockedFitMode` | `FitMode` (`fitToWindow`, `actualSize`, `manual`) | `.manual` | missing or unknown raw value → `.manual`; `lockedZoomScale` applies only to `.manual` (FR-007) |
| `rightDragGesturesEnabled` | `Bool` | `false` | — (FR-009) |
| `wheelMode` | `WheelMode` (`navigate`, `zoom`) | `.navigate` | unknown raw value → `.navigate` (FR-011) |
| `wheelSensitivity` | `Int` | `3` | clamped to `1…5`; `3` = today's behavior (R8) |
| `edgeClickNavigationEnabled` | `Bool` | `false` | — (FR-012) |
| `hoverTooltipsEnabled` | `Bool` | `true` | — (FR-013) |

The settings file stays within the existing `<= 64 KB` cap.

## 2. View locks (US2)

### `ViewLockState`

- `rotation: Bool`, `zoom: Bool`, `quarterTurns: Int (0…3)`, `zoomScale: Double`,
  `fitMode: FitMode`
- It is built from and saved back to the settings fields in §1.

### `ViewLockPolicy` (FR-007, Q4: A, R7)

- `initialTransform(defaultTransform:locks:) -> (ViewTransform, clamped: Bool)`
  - Rotation lock on: `quarterTurns = locks.quarterTurns` (added to the EXIF-corrected
    orientation, view-only).
  - Zoom lock on: `fitMode = locks.fitMode`, pan centered. For `.fitToWindow` and `.actualSize`,
    `zoomScale = 1.0`. For `.manual` (relative to fit), `zoomScale = clamp(locks.zoomScale, ViewTransform.minZoom, ViewTransform.maxZoom)`.
    `clamped = true` when the value was outside that range, which triggers a notice. There is no
    per-image maximum in the current code.
  - Locks off: the default (fit, 0°) is returned unchanged.
- `updating(locks:after userTransform:) -> ViewLockState` records the user's latest rotation,
  zoom, and fit mode while a lock is on. Hold-to-zoom transforms are never passed here.
- Video entries: the policy is skipped, and the indicator shows "not applied" (Edge Cases).

## 3. Pointer input (US2, US3)

### `PointerPressClassifier` (FR-006, R6)

- Inputs: `press(button:location:time)`, `move(location:time)`, `tick(time)`,
  `release(time)`.
- Config: `holdDelay = 300 ms`, `dragThreshold = 4 pt` (Euclidean).
- States: `idle → pressed → {holding | dragging} → idle`.
- Outputs:
  - `.beginHold(button)` when `time - pressTime >= holdDelay` and movement stays below the
    threshold.
  - `.endHold` on release after a hold.
  - `.click(button)` on release before the hold delay with no drag.
  - `.dragStart(button)` the first time movement crosses the threshold before the hold delay.
- Invariant: one press yields exactly one of {hold, click, drag}.

### `RightDragGestureRecognizer` (FR-009, Q3: A)

- Active only when `rightDragGesturesEnabled`, and only after the classifier emits
  `.dragStart(.right)`.
- `commitThreshold = 40 pt`. `dominantAxisRatio = 2`: `|primary| >= 2 × |secondary|`. Otherwise the gesture
  stays `.pending(nil)`.
- Mapping:

  | Direction | Command |
  |-----------|---------|
  | left | `containerJumpPrevious` |
  | right | `containerJumpNext` |
  | up | `goUp` |
  | down | `historyBack` |

- States: `.pending(direction?)` for the live hint, `.committed(GalleryCommand)` on release
  beyond the threshold, `.cancelled` when released below the threshold or dragged back.

### `WheelInputRouter` (FR-011, R8)

- Input: `deltaY`, `hasPreciseDeltas`, `phase` / `momentumPhase` present, `optionDown`, `time`.
- Trackpad events (precise and phased) → `.passthrough`, which is today's behavior.
- Effective mode = `wheelMode`, inverted when `optionDown`.
- `.navigate`: the debouncer `threshold = 10 × thresholdMultipliers[sensitivity-1]`,
  `thresholdMultipliers = {2.0, 1.4, 1.0, 0.7, 0.5}`, giving
  `.next`, `.previous`, or `.none`.
- `.zoom`: `factor = 1 + clamp(deltaY × 0.01 × zoomRateMultipliers[sensitivity-1], -0.5, 0.5)`,
  `zoomRateMultipliers = {0.5, 0.7, 1.0, 1.4, 2.0}`,
  anchored at the pointer.
- Existing rule kept: when zoomed in, the wheel pans in navigate mode.

### `EdgeClickZone` (FR-012)

- `action(for point:, in imageRect:, isAtFit:) -> .previous | .next | nil`.
- `edgeFraction = 0.15`: the outer `15%` of the image rect width. It returns `nil` when not at fit or when
  disabled.

## 4. Commands & gating (`ShortcutGate`, FR-010, FR-019)

- New `GalleryCommand` cases: `goUpKey` (`W`) and `historyBackKey` (`S`). Their enable rules
  match `goUp` and `historyBack`.
- New `ShortcutContext` flags: `isNewFolderPromptOverlay` and `isBatchProgressOverlay`.
- Gestures, edge clicks, hold-to-zoom, `W`/`S`, and multi-select shortcuts are all denied when
  any overlay flag or `isTextInputFocused` is set.
- Boundary arming (`017` `BoundaryAdvanceArbiter`):
  - Edge-click previous/next count as boundary input and keep the arbiter armed, like `←`/`→`.
  - `W`, `S`, gestures, and hold-to-zoom count as non-boundary input. They call
    `noteNonBoundaryInput()`.

## 5. Browser selection (US4, FR-014)

### `BrowserSelection`

- `ids: [String]` (ordered, unique), `anchor: String?`.
- `toggle(id)`: adds or removes `id` and sets the anchor.
- `extend(to id, in visibleOrder:)`: selects the range from the anchor to `id`, inclusive, in
  visible order. With no anchor, it behaves like `toggle`.
- `selectAll(visibleOrder)` and `clear()`.
- `retain(only visibleIDs)` drops hidden IDs.
- Invariants: every ID is in the current visible order; the anchor is nil or a member.
- Lifecycle: cleared when the container, filter, or sort generation changes. A plain click
  clears the selection, then opens the item (`017` Q4).

## 6. Show Info (FR-017, Q2: B, R12)

### `SelectionInfoSummary`

- `count`, `kindCounts: [ItemKind: Int]` (image, video, folder, archive), `immediateBytes: Int64`
  (files + archives).
- `folderBytes: FolderSizeState`, one of `.notNeeded`, `.calculating(partial: Int64)`,
  `.complete(Int64)`, `.cancelled`, or `.failed`.
- `totalBytes`: `immediateBytes + complete folder bytes`. It is shown with a "Calculating…"
  suffix until the folder state is complete.
- `isFolderSizePartial: Bool`: some folder contents could not be read. The sum stays visible with
  a note.
- `single: ImageInfoSnapshot?`: present only when the selection is exactly one image.
- `singleCamera: CameraMetadata?`: optional `make`, `model`, `lens`, `exposureSeconds`, `aperture`,
  and `iso`, parsed in `DecoderService.xpc` and carried by the existing `inspectMetadata` reply.
  Text is limited to 64 characters without control or format characters. Out-of-range numbers are
  `nil`.
- `archiveCompressedBytes: Int64?`: set only for selections inside a `.zip`/`.cbz`. There,
  `immediateBytes` is the sum of `ArchiveEntryDescriptor.uncompressedSize`, and this field is the
  sum of `ArchiveEntryDescriptor.compressedSize` (follow-up Q4: B). Both come from the existing
  archive index; nothing new is parsed.

### `FolderSizeCalculator` (app layer, `Platform/`)

- `func sum(_ folders: [URL], root: URL) async throws -> Result`, where `Result` has `bytes: Int64`,
  `isPartial: Bool`, and `visitedEntries: Int`. It is cooperative-cancellable
  (`Task.checkCancellation` every 256 entries).
- It skips symlinks, never leaves `root`, counts regular files' `totalFileSize` (falling back to
  `fileSize`), and treats unreadable entries as zero while marking the result partial.

## 7. File operations & Undo (US4, FR-015, FR-016, R11)

### `GroupIntoFolderPlan`

- Inputs: selected entries, the current folder URL, the proposed name, and the access mode.
- Validation result is `.ok` or `.disabled(reason)`. The reasons are:

  | Reason | When |
  |--------|------|
  | `insideArchive` | selection is inside a `.zip`/`.cbz` container |
  | `containsFolderOrArchive` | selection includes a folder or archive |
  | `crossVolume` | an item is on a different volume |
  | `readOnlyLocation` | the target folder is not writable |
  | `empty` | nothing is selected |
  | `symlink` | an item is a symlink |

- `uniqueFolderName(base:existing:) -> String`: the localized "New Folder" or the user's name,
  validated with the `015` rename rules and `maxNameLength = 255` UTF-16 units. On collision
  it appends ` 2`, ` 3`, and so on.

### `UndoableActionRecord` (extended)

- Existing cases are unchanged: `trash`, `rename`, `move`.
- `containerTrash(originalURL:, trashedURL:)` and `containerMove(originalURL:, movedURL:)`: a folder
  or archive card in a batch Trash or Move. These have no `ImageEntry`.
- `batch([UndoableActionRecord])`: holds the results of a multi-item Trash or Move. Undo replays
  them in reverse order.
- `groupIntoFolder(folderURL: URL, moves: [GroupedMove])`, where
  `GroupedMove = (entry: ImageEntry, originalIndex: Int, originalURL: URL, movedURL: URL)`.
  Undo moves every file back in reverse order, then moves the folder to the Trash only if it is
  empty. A non-empty folder is left in place. Nothing is permanently deleted (Constitution VII).
- There is still one Undo slot (`015` Q4: A). A new action replaces the slot.
- **Partial Undo** (follow-up Q3: A): undoing a `batch` or `groupIntoFolder` restores every
  restorable item and collects `failures: [(name, error)]`. The slot is cleared either way. The
  user sees a notice with the failed count and the first three names. Restored items are never
  re-trashed, and an occupied destination name is never overwritten.

### `BatchOperationRunner` (app layer, FR-015a, follow-up Q2: B)

- Runs one batch kind (`trash`, `move`, `copy`, `group`) over `n` items, item by item. It is
  cooperative-cancellable between items. The kinds `undo` and `tag` run without Cancel (FR-015b).
- States: `running(done: k, total: n)` → `completed(record)`, or `cancelling` / `failing` →
  `rolledBack` | `rollbackFailed(errors)`.
- File operations and rollbacks run off the main actor. The session changes once, after the batch.
- Progress is published only once `MonotonicClock` reports more than `1 s` since start, even
  while the first item is still running.
- `cancelling` and `failing` publish rollback progress (`n` of total) under the same `1 s` rule.
- Rollback per kind:
  - Trash → restore from the Trash;
  - Move → move back;
  - Copy → move the created copies to the Trash;
  - Group → move back, then move the empty folder to the Trash.
- A cancelled or rolled-back batch stores no Undo record.
- Undo and multi-item tagging (FR-015b) run off the main actor, show progress after `1 s`, have no
  Cancel, block other file actions, and change the session once at the end.
- Confirmation rule (follow-up Q1: B): batch Trash with `n >= 2` always confirms; `n == 1`
  follows `AppSettings.confirmBeforeTrash`.

### Group executor state (app layer)

`validating → creatingFolder → moving(k/n) → done`. On any failure it goes to
`rollingBack → failed(item, error)`. Rollback moves the files back in reverse and moves the
empty folder to the Trash. If a rollback move fails, it stops and reports both errors, and never
deletes anything.

## 8. Platform baseline (US1)

### `PlatformBaseline` (documentation entity; enforced by the governance audit)

- `minimumOS = 26.0`, `arch = arm64`, `runners = [macos-26]`.
- Audit rules:
  - no `macos-15` in `.github/workflows/*`;
  - `LSMinimumSystemVersion == 26.0` in both plist templates;
  - `Package.swift` declares `.macOS(.v26)`;
  - no `macOS 15+` support claims in README, CAPABILITIES, or FIRST_LAUNCH (ko/en).
