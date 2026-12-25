# Research: `018` Gestures, View Locks, Multi-Select & macOS 26 Baseline

All findings below come from code inspection at `main` @ `463f114` (after the `017` merge),
local tool runs on 2026-12-22, or the GitHub API. Claims that come only from documentation are
labelled **[DOC]** and must be confirmed on CI.

## Phase ① — Platform baseline (US1, FR-000–FR-005)

### R1. SwiftPM needs tools-version 6.2 for `.macOS(.v26)`

- **Decision**: Raise `// swift-tools-version` from `6.0` to `6.2` and set `platforms: [.macOS(.v26)]`.
- **Evidence (measured)**: A probe package with `.macOS(.v26)` fails as an invalid manifest under
  tools-version `6.0` and `6.1`. It passes under `6.2` (`swift package dump-package`, local Swift
  `6.4.4`, SDK `27.3`).
- **Alternatives**: Keep `.v15` in the manifest and raise only `LSMinimumSystemVersion`. Rejected:
  the compiler would still accept pre-26 availability, which contradicts FR-001 and FR-003.
- **CI**: The `macos-26` runner image ships Xcode 26.x (Swift ≥ 6.2) **[DOC]**. The first US1 CI run
  confirms it.

### R2. Every place that names the minimum OS

| Location | Today | Change |
|----------|-------|--------|
| `Package.swift` | tools `6.0`, `.macOS(.v15)` | tools `6.2`, `.macOS(.v26)` |
| `packaging/macos/Info.plist.in:29` | `LSMinimumSystemVersion 15.0` | `26.0` |
| `packaging/macos/DecoderService.Info.plist.in:22` | `15.0` | `26.0` |
| `packaging/verify/assert-macos-bundle.sh:20,74` | asserts `15.0` (app + XPC) | asserts `26.0` |
| `.github/workflows/ci.yml:26` | matrix `[macos-15, macos-26]` | `[macos-26]` |
| `.github/workflows/dependency-audit.yml:17-18` | `Governance Audit (macos-15)` | `macos-26` (job name changes) |
| `.github/workflows/release.yml:22,42,62,70` | `macos-15` and matrix | `macos-26` only |
| `packaging/release-notes.md.in:3,7` | `macOS 15 (Sequoia)+`, `@MACOS_15_STATUS@` | `macOS 26+`, drop the 15 row, list 15 under excluded |
| `packaging/verify/render-release-notes.py:6,47` | reads the `macos-15-arm64` record | drop the 15 placeholder |
| README / CAPABILITIES / FIRST_LAUNCH / ROADMAP / CHANGELOG (ko+en) | `macOS 15+` | `macOS 26+`, 15 excluded |

### R3. Availability guards (FR-003)

- **Finding**: Sources contain zero `#available` / `@available(macOS …)` checks. The only
  `@available` is `@available(*, unavailable)` on `ImageCanvasView.init(coder:)`.
- **Decision**: FR-003 becomes a verification task (grep gate in the governance audit). There is
  no code to delete. The ROADMAP §4 pitfall about the Xcode 16.4 / `macos-15` SILGen crash moves
  to a "historical" note.

### R4. Required status checks deadlock (blocking ops risk)

- **Finding** (GitHub API, ruleset "Protect main"): the required contexts are
  `Build, Test & Sanitizers (macos-15)`, `Build, Test & Sanitizers (macos-26)`, and
  `Governance Audit (macos-15)`.
- **Impact**: Once a US1 PR removes the `macos-15` jobs, those checks never report. The PR could
  then never merge, and `--admin` bypass is forbidden.
- **Decision**: Changing the ruleset is a repository security setting, so the user approves it
  explicitly when it happens. In the same window as the US1 PR, the required contexts become
  `Build, Test & Sanitizers (macos-26)` and `Governance Audit (macos-26)`. The order is:
  1. Open the US1 PR. CI runs the new `macos-26`-only jobs.
  2. The user approves, then the ruleset is updated (remove the two `macos-15` contexts and add
     `Governance Audit (macos-26)`).
  3. Merge.
- **Alternative**: Keep a dummy `macos-15`-named job. Rejected: it is a test-bypass shim that
  violates Constitution IV.

### R5. Release version and the dropped `macOS 15` release (FR-000)

- **Finding**: `CHANGELOG.md` and the README badge already carry `2.0.0-alpha.1` (unreleased). The
  newest GitHub releases are `v1.1.0-alpha.1` (pre-release) and `v1.1.0-alpha.2` (draft).
  `release.yml` triggers on tag push or `workflow_dispatch`, marks `-` tags as pre-release, and
  creates a **draft** that someone publishes by hand.
- **Finding (2026-12-22)**: `v1.1.0-alpha.1` is the earlier cross-platform Rust build
  (`b38ad9a`, assets for Linux, Windows and macOS), not a native Swift build. So no native
  `macOS 15` build has ever been published.
- **Decision (revised 2026-12-22)**: No final `macOS 15` release. The `macos-15` runner queue
  cancelled a required check after 15 minutes and blocked PR #22, and the user chose to drop the
  release and move the baseline forward at once. Release notes state that `macOS 15` and earlier
  are not supported. `v2.0.0-alpha.1` becomes the first native release, for `macOS 26`. Pushing its
  tag and publishing its draft are outward-facing actions, so each still needs the user's approval.
- **Finding**: `package-macos.sh:7` defaults `VERSION` to `1.1.0-alpha.2`, and `release.yml:28`
  calls it without `IMAGEVIEWER_VERSION`. A tag build today would therefore ship bundle version
  `1.1.0-alpha.2`.
- **Decision**: `release.yml` passes `IMAGEVIEWER_VERSION` derived from the tag (stripping the
  leading `v`), and the script default becomes `2.0.0-alpha.1`. This lands in the US1 pull request
  instead of a separate PR ⓪.
- **Correction (2026-12-25)**: Apple allows only numbers and periods in `CFBundleShortVersionString` and
  `CFBundleVersion` ([short version](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundleshortversionstring),
  [build](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundleversion)).
  `packaging/macos/bundle-version.sh` therefore turns the release name into two values, such as `2.0.0` and
  `2.0.101`, and refuses a name that it cannot put in order. `Credits.rtf` shows the full name in the About window.

## Phase ② — Interactions (US2–US4)

### R6. Current canvas input model

- `ImageCanvasView` (`NSView`) overrides `mouseDown` (double-click → fullscreen),
  `mouseDragged` (pan only when `isZoomedIn`), `scrollWheel` (pan when zoomed, otherwise
  `WheelNavigationDebouncer`), `magnify`, and `keyDown` (`F`). There are no `rightMouse*`
  overrides, so right-click falls to the default `menu(for:)` and the SwiftUI context menu.
- **Decision**: Pure classifiers live in Core (`PointerPressClassifier`,
  `RightDragGestureRecognizer`, `WheelInputRouter`, `EdgeClickZone`). `ImageCanvasView` only
  forwards timestamps, locations, and button state, then acts on the classifier result. When
  gestures are on, `rightMouseDown` is consumed. The context menu still opens on a clean right
  click that the classifier resolves as `click` on release.
- **Hold timing**: Use the event timestamps (`NSEvent.timestamp`) plus a one-shot `300 ms` timer
  that is cancelled on movement or release. The timer sits behind the existing
  `MonotonicClock` protocol so tests can drive it.

### R7. Lock application point

- `ViewTransform` already holds `zoomScale`, `fitMode`, and `quarterTurns` (normalized `0…3`).
  Every image change resets the transform in `MacViewerModel`.
- **Decision**: A pure `ViewLockPolicy.initialTransform(for:locks:)` produces the next image's
  transform. The model routes all image changes through it: next/previous, container jump,
  history, and the boundary advance. User rotate/zoom while locked updates the locked value
  (Q4: A). Hold-to-zoom works on a temporary overlay transform and never writes it.
- **Zoom clamp**: The only zoom limits in code are the global `ViewTransform.minZoom = 0.1` and
  `ViewTransform.maxZoom = 32.0` (`ViewTransform.swift:6-7`). No per-image maximum exists. The locked
  zoom clamps to that global range, with a
  notice (Edge Cases).

### R8. Wheel mode & sensitivity

- `WheelNavigationDebouncer(threshold: 10, cooldown: 0.15)` is today's behavior.
- **Decision**: The 5 sensitivity steps map to threshold multipliers `{2.0, 1.4, 1.0, 0.7, 0.5}`
  and zoom-rate multipliers `{0.5, 0.7, 1.0, 1.4, 2.0}`. Step 3 is identical to today. `⌥`
  inverts the mode for that event. Trackpad scrolling (`hasPreciseScrollingDeltas` with a
  `phase`) keeps today's behavior. Only discrete/synthetic wheel events (no phase) are routed.

### R9. Shortcut assignment

- Existing bindings: `⌘R` / `⌘⇧R` rotate, `⌥⌘T` thumbnail strip, `⌘[`/`⌘]` history, `⌘↑` go
  up, `A`/`D` container jump, `F` fullscreen.
- **Decision**: Rotation Lock `⌥⌘R`, Zoom Lock `⌥⌘Z`, and unmodified `W` / `S`. Both locks
  are View menu toggles. A conflict test enumerates every menu `keyboardShortcut` and asserts
  each one is unique. `W`/`S` go through `ShortcutGate` as new commands `goUpKey` and
  `historyBackKey`, which share the enable rules of `goUp` / `historyBack`.

### R10. Multi-select model

- Today `GalleryBrowserModel` tracks a single highlighted ID (`browserHighlightedID`), and a
  click opens the item (`017` Q4).
- **Decision**: Add a pure `BrowserSelection` value type (ordered IDs, anchor) next to the
  highlight. `⌘`-click and `Shift`-click mutate the selection without opening. A plain click
  clears the selection and opens. Filter, sort, or container changes clear it (the model
  observes the generation stamps that `017` already bumps).

### R11. Batch file operations & Undo

- `UndoableActionRecord` has single-item `trash`, `rename`, and `move` cases.
  `FileOrganizationService.moveItem` already rejects symlinks, collisions, and cross-volume moves.
- **Decision**: Add `case batch([UndoableActionRecord])` for multi-item Trash/Move and
  `case groupIntoFolder(folderURL:, moves: [(original: URL, moved: URL)])`. Undo replays the
  inner records in reverse. For `groupIntoFolder`, undo then moves the folder to the Trash only if
  it is empty (`FileManager.trashItem`). A non-empty folder stays. Constitution VII forbids
  permanent unlinking, so neither `removeItem` nor rmdir is used anywhere in `018`.
- **Group operation**:
  1. Validate every item (regular file, same volume as the target, writable parent, not inside
     an archive).
  2. Create a unique folder name (015 rename rules plus a numeric suffix).
  3. Move each file with `moveItem`.
  4. On the first failure or a cancel, move the already-moved files back in reverse, move the
     empty folder to the Trash, and report the failing item.
- **Batch runner** (follow-up Q2: B): every batch (Trash, Move, Copy, Group) runs through one
  `BatchOperationRunner`. It shows progress after `1 s` and supports cancel with full rollback.
  Copy rollback moves the created copies to the Trash. Partial Undo (Q3: A) restores what it can
  and reports the rest.
- **Color tags and Copy**: apply per item. Batch tag changes and batch copies are not added to Undo (same as `015`, where
  tags and copies are outside Undo).

### R12. Show Info sizes (Q2: B)

- **Decision**: Per-file size comes from `URLResourceValues.totalFileSize`, which falls back to
  `fileSize`. Archives count as one file. Folders are summed by a cancellable `Task` that uses
  `FileManager.enumerator(at:includingPropertiesForKeys: [.isSymbolicLinkKey,
  .isRegularFileKey, .totalFileSizeKey], options: [])`. It skips symlinks and does not descend
  into package contents differently from Finder. The sum is checked against Finder with a
  fixture.
- **Risk**: Finder's "Size" uses logical bytes, and some volumes report different totals for
  sparse or clone files **[DOC]**. SC-007 asks for an exact match on the fixture, and the result
  is checked by hand on APFS (quickstart M3).
- **Single image**: Reuse `ImageInfoSnapshot` and the existing XPC `inspectMetadata`. The
  capture date comes from `017` R7. Main-process parsing is not added.

### R13. Clean-room

- The interaction patterns (hold-to-zoom, right-drag gestures, edge click) are common viewer
  conventions. No third-party viewer source is consulted or copied (Constitution VIII).
