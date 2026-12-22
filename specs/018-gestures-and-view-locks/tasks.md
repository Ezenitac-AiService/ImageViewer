---

description: "Actionable TDD-ordered task list for 018-gestures-and-view-locks"
---

# Tasks: Gestures, View Locks, Multi-Select & macOS 26 Baseline (`018-gestures-and-view-locks`)

**Input**: Design documents from `specs/018-gestures-and-view-locks/`

**Prerequisites**: `plan.md`, `spec.md`, `research.md`, `data-model.md`, `contracts/input-selection-contracts.md`, `quickstart.md`, Constitution `v5.0.0`

**Tests**: **MANDATORY** under Constitution Principle III (Red-Green-Refactor TDD). Each test task
MUST fail before its paired implementation task starts. No mocks (Principle IV):

- timers go through the existing `MonotonicClock`;
- file operations use real temp directories;
- governance checks use the real scripts.

**Delivery (Q5: A)** is in two pull requests. PR ⓪ and the final `macOS 15` release were dropped
on 2026-12-22 (FR-000 revised); the release-version fix moved into PR ①.

| PR | Contents | Verified on |
|----|----------|-------------|
| PR ① | US1 (Phase 2), including the release-version fix | `macos-26` |
| PR ② | US2–US4 (Phases 3–6) | `macos-26` only |

Phase 3 (Foundational) blocks US2–US4 only. It does **not** block US1.

**Outward-facing steps** need the user's explicit approval at the moment they happen: pushing the
tag, publishing the release, and changing the ruleset. These are marked ⚠ APPROVAL.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependency on an incomplete task)
- **[Story]**: User story label (US1–US4)

---

## Phase 1: Setup (Shared Folders)

- [X] T001 Create `Sources/ImageViewerCore/Input/` and `Tests/ImageViewerCoreTests/Input/` (plan.md → Project Structure). Confirm `swift build --build-tests -Xswiftc -swift-version -Xswiftc 6` still succeeds
- [X] T002 [P] Copy `PerfBudget` into `Tests/ImageViewerCoreTests/Support/PerfBudget.swift` (same scaling as `Tests/ImageViewerPerfTests/Support/PerfBudget.swift`), so Core tests can make timing assertions that hold under sanitizers
- [X] T003 [P] Add the temp-directory fixture builder `Tests/ImageViewerMacAppTests/Support/SelectionFixtureBuilder.swift`. It creates:
  - N image files;
  - a nested folder with known byte sizes;
  - a symlinked file;
  - a read-only subfolder;
  - a `.cbz` copied from the existing archive fixtures.

---

## Phase 2: User Story 1 — macOS 26 Platform Baseline (Priority: P1) 🎯 MVP

**Goal**: Raise the minimum OS to `macOS 26` everywhere, with no final `macOS 15` build
(FR-000 revised, FR-001–FR-005).

**Independent Test**: quickstart.md → Phase ① validation steps 1–4. CI shows only `macos-26` jobs.
Both bundles report `LSMinimumSystemVersion 26.0`.

### Release-version fix (moved from the dropped PR ⓪ into PR ①)

- [X] T004 [US1] Add a failing test in `packaging/verify/test_verify_repo_governance.py`. It asserts that `.github/workflows/release.yml` passes `IMAGEVIEWER_VERSION` derived from the tag, with the leading `v` stripped, to `packaging/macos/package-macos.sh` (research R5)
- [X] T005 [US1] Make T004 pass:
  - in `.github/workflows/release.yml`, export `IMAGEVIEWER_VERSION="${TAG#v}"` for the packaging step;
  - add the matching rule to `packaging/verify/verify-repo-governance.py`;
  - change the default `VERSION` in `packaging/macos/package-macos.sh:7` to `2.0.0-alpha.1`.
- [X] T006 [US1] ~~Publish the final `macOS 15` release~~. Dropped by the user on 2026-12-22 (FR-000 revised). `packaging/release-notes.md.in` instead states that `macOS 15` and earlier are not supported.

### Tests for PR ① (write first, must fail)

- [X] T007 [P] [US1] Add failing tests to `packaging/verify/test_verify_repo_governance.py` for the `PlatformBaseline` audit rules (data-model.md §8 `PlatformBaseline.minimumOS`, `PlatformBaseline.runners`, contract C10). Each case must fail on a fixture repo:
  - a workflow containing `macos-15`;
  - a plist template whose minimum is not `26.0`;
  - a `Package.swift` without `.macOS(.v26)`;
  - a ko/en README or CAPABILITIES or FIRST_LAUNCH that still claims `macOS 15+`.

  Also add a case that fails when any source file contains `#available(macOS 15` or `#available(macOS 26` with no newer version (FR-003, research R3).
- [X] T008 [P] [US1] Add failing expectations to `packaging/verify/assert-macos-bundle.sh`: both the app and the XPC must report `LSMinimumSystemVersion` `26.0`, at lines 20 and 74 (FR-001). Confirm it fails against a bundle built from the current templates

### Implementation for PR ①

- [X] T009 [US1] In `Package.swift`, set `// swift-tools-version: 6.2` and `platforms: [.macOS(.v26)]` (research R1, FR-001). Confirm local `swift build --build-tests` and `swift test --skip-build` pass
- [X] T010 [P] [US1] Set `LSMinimumSystemVersion` to `26.0` in `packaging/macos/Info.plist.in` and `packaging/macos/DecoderService.Info.plist.in`. T008 passes
- [X] T011 [US1] Restrict CI to `macos-26`:
  - `.github/workflows/ci.yml`: matrix `[macos-26]` and the header comment;
  - `.github/workflows/dependency-audit.yml`: job name `Governance Audit (macos-26)` and `runs-on: macos-26`;
  - `.github/workflows/release.yml`: every `runs-on` and matrix becomes `macos-26`, header comment included (FR-002).
- [X] T012 [US1] Update `packaging/release-notes.md.in` and `packaging/verify/render-release-notes.py`:
  - remove `@MACOS_15_STATUS@` and the `macos-15-arm64` record;
  - state `macOS 26+`;
  - list `macOS 15` and earlier as not supported (FR-000 revised; no build pointer, since none exists).

  Run the existing render test, or add one in `packaging/verify/test_verify_repo_governance.py`.
- [X] T013 [US1] Implement the T007 rules in `packaging/verify/verify-repo-governance.py`. The audit passes on the repo after T009–T012 and T014
- [X] T014 [P] [US1] Update the bilingual docs (FR-004, FR-005), keeping ko/en parity:
  - `README.md` / `README.en.md`: badge and support line become `macOS 26+`;
  - `docs/CAPABILITIES.md` / `.en.md`: Core tier becomes `macOS 26+ arm64`, and `macOS 15` is added as excluded;
  - `docs/FIRST_LAUNCH.md` / `.en.md`: system requirements;
  - `docs/ROADMAP.md` / `.en.md`: 018 status, and the Xcode 16.4 / `macos-15` pitfall marked historical;
  - `CHANGELOG.md` / `.en.md`: a "Changed: minimum macOS 26" entry.
- [X] T015 [US1] Open PR ①. While its CI runs on `macos-26`:
  1. ⚠ APPROVAL (given 2026-12-22): change the "Protect main" ruleset's required contexts to `Build, Test & Sanitizers (macos-26)` and `Governance Audit (macos-26)`, and remove both `macos-15` contexts (research R4, quickstart M5).
  2. Verify with `gh api repos/{owner}/{repo}/rulesets/{id}`.
  3. Merge when green (squash, never `--admin`).

**Checkpoint**: `main` targets `macOS 26` only, and every required check is `macos-26`. PR ② work starts here.

---

## Phase 3: Foundational — Phase ② Prerequisites (blocks US2–US4)

### Tests (write first, must fail)

- [X] T016 [P] Extend `Tests/ImageViewerCoreTests/Persistence/SettingsStoreTests.swift` with failing tests. Cover:
  - decoding a pre-018 `settings.json` gives the defaults for all nine fields;
  - out-of-range or corrupt values normalize to the defaults;
  - a round trip preserves the values;
  - the file stays `<= 64 KB`.

  Fields under test (data-model.md §1):
  - `AppSettings.rotationLockEnabled`
  - `AppSettings.zoomLockEnabled`
  - `AppSettings.lockedQuarterTurns` (`0…3`)
  - `AppSettings.lockedZoomScale` (finite, clamped)
  - `AppSettings.rightDragGesturesEnabled`
  - `AppSettings.wheelMode` (unknown → `.navigate`)
  - `AppSettings.wheelSensitivity` (`1…5`, default `3`)
  - `AppSettings.edgeClickNavigationEnabled`
  - `AppSettings.hoverTooltipsEnabled`
- [X] T017 [P] Extend `Tests/ImageViewerCoreTests/Navigation/ShortcutGateTests.swift` with failing tests for data-model.md §4 (contract C3). Cover:
  - `GalleryCommand.goUpKey` and `GalleryCommand.historyBackKey` mirror the enable rules of `goUp` and `historyBack`;
  - `ShortcutContext.isNewFolderPromptOverlay` and `isTextInputFocused` deny every new command.

### Implementation

- [X] T018 Add the nine fields and the `WheelMode` enum to `Sources/ImageViewerCore/Persistence/SettingsStore.swift`, using `decodeIfPresent` with defaults and `normalized()` clamping. Cite data-model.md §1: `AppSettings.lockedQuarterTurns`, `AppSettings.lockedZoomScale`, `AppSettings.wheelMode`, `AppSettings.wheelSensitivity`. T016 passes
- [X] T019 Add `goUpKey`, `historyBackKey`, and `ShortcutContext.isNewFolderPromptOverlay` to `Sources/ImageViewerCore/Navigation/ShortcutGate.swift` (data-model.md §4). T017 passes. Existing `017` gate tests still pass

**Checkpoint**: settings and gate ready. US2, US3, and US4 can proceed (US3 after the US2 classifier).

---

## Phase 4: User Story 2 — Hold-to-Zoom & View Locks (Priority: P2)

**Goal**: Hold left for 100% and hold right for fit (temporary). Rotation and zoom locks carry
across images (FR-006–FR-008, Q4: A).

**Independent Test**: quickstart.md rows "Hold-to-zoom", "Hold-to-fit", "Rotation lock", and
"Zoom lock follows user".

### Tests (write first, must fail)

- [X] T020 [P] [US2] Add failing tests to `Tests/ImageViewerCoreTests/Input/PointerPressClassifierTests.swift` for data-model.md §3 `PointerPressClassifier.holdDelay` (`300 ms`) and `PointerPressClassifier.dragThreshold` (`4 pt`), contract C1. Cover:
  - hold, click, and drag are exclusive per press;
  - hold fires on `tick` at ≥ 300 ms with no movement;
  - movement ≥ 4 pt before 300 ms becomes a drag;
  - release before 300 ms is a click;
  - a right press held still for ≥ 300 ms is a hold whether gestures are on or off (it never becomes a gesture).

  Drive time with a test `MonotonicClock`.
- [X] T021 [P] [US2] Add failing tests to `Tests/ImageViewerCoreTests/Domain/ViewLockPolicyTests.swift` for data-model.md §2 `ViewLockState.quarterTurns` and `ViewLockState.zoomScale` (contract C4). Cover:
  - rotation lock applies the locked turns;
  - zoom lock applies the locked scale centered;
  - a value outside `ViewTransform.minZoom…maxZoom` clamps to the nearest limit and reports `clamped`;
  - with locks off, the default is returned unchanged;
  - `updating(after:)` follows the user's value (Q4: A);
  - hold-to-zoom transforms are never recorded;
  - video entries skip the policy.
- [X] T022 [P] [US2] Add failing integration tests to `Tests/ImageViewerMacAppTests/ViewLockFlowTests.swift`. With `MacViewerModel` on a real fixture folder:
  - lock, rotate, then next ×5, container jump, and history back keep 90° on every image;
  - zoom lock at 200%, zoom to 300%, then next gives 300%;
  - the locks survive a settings save/reload;
  - releasing a hold restores the prior `ViewTransform` exactly;
  - the hold transform is applied within `PerfBudget.scaled(.milliseconds(100))` after the 300 ms threshold fires (SC-004).

### Implementation

- [X] T023 [P] [US2] Implement `Sources/ImageViewerCore/Input/PointerPressClassifier.swift` (data-model.md §3). T020 passes
- [X] T024 [P] [US2] Implement `Sources/ImageViewerCore/Domain/ViewLockPolicy.swift` with `ViewLockState` (data-model.md §2 `ViewLockState.quarterTurns`, `ViewLockState.zoomScale`). T021 passes
- [X] T025 [US2] In `Sources/ImageViewerMacApp/Rendering/ImageCanvasView.swift`:
  - feed left and right mouse down/drag/up into `PointerPressClassifier` with a cancellable 300 ms timer behind `MonotonicClock` (research R6);
  - apply a temporary overlay transform on `beginHold`, and restore on `endHold`;
  - keep double-click (fullscreen) and zoomed-in panning unchanged.
- [X] T026 [US2] In `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`:
  - route every image change through `ViewLockPolicy.initialTransform` (next/previous, wheel, container jump, history, boundary advance, thumbnail click);
  - update the locks on user rotate/zoom;
  - add View menu toggles Rotation Lock `⌥⌘R` and Zoom Lock `⌥⌘Z` (research R9);
  - show a localized, VoiceOver-labelled lock indicator and post a clamp notice;
  - call `noteNonBoundaryInput()` on hold.

  T022 passes.
- [X] T027 [P] [US2] Add a shortcut-uniqueness test in `Tests/ImageViewerMacAppTests/MenuShortcutUniquenessTests.swift` that enumerates every menu `keyboardShortcut` and asserts there are no duplicates, so `⌥⌘R` and `⌥⌘Z` cannot collide (research R9)
- [X] T028 [P] [US2] Add ko/en strings for the lock menu items, the indicator, the clamp notice, and "lock not applied to video" in `Sources/ImageViewerMacApp/Resources/{ko,en}.lproj/Localizable.strings`. `LocalizationParityTests` passes

**Checkpoint**: US2 works with default settings. No existing `013`–`017` test changes (SC-009).

---

## Phase 5: User Story 3 — Right-Drag Gestures, Wheel Mode, Edge Click & Tooltips (Priority: P2)

**Goal**: Optional mouse conveniences, all off or unchanged by default (FR-009–FR-013, Q3: A).

**Independent Test**: quickstart.md rows "Gestures", "`W`/`S`", "Wheel zoom", and "Edge click".

### Tests (write first, must fail)

- [X] T029 [P] [US3] Add failing tests to `Tests/ImageViewerCoreTests/Input/RightDragGestureRecognizerTests.swift` for data-model.md §3 `RightDragGestureRecognizer` (contract C2). Cover:
  - the 40 pt threshold and the dominant-axis ratio of 2;
  - each direction maps to its command (left → `containerJumpPrevious`, right → `containerJumpNext`, up → `goUp`, down → `historyBack`);
  - a live `.pending` direction while dragging;
  - dragging back below the threshold cancels;
  - nothing happens while disabled;
  - in browser mode, the recognizer is never engaged and a right click on a card opens its context menu (follow-up Q5: B).
- [X] T030 [P] [US3] Add failing tests to `Tests/ImageViewerCoreTests/Input/WheelInputRouterTests.swift` for data-model.md §3 `WheelInputRouter` with `AppSettings.wheelSensitivity` (`1…5`) and `AppSettings.wheelMode` (contract C5). Cover:
  - sensitivity 3 in navigate mode matches the existing `WheelNavigationDebouncer` on the existing fixture sequences;
  - the threshold and zoom-rate multiplier tables;
  - `⌥` inverts the mode;
  - phased precise (trackpad) events give `.passthrough`;
  - zoomed-in navigate mode still pans.
- [X] T031 [P] [US3] Add failing tests to `Tests/ImageViewerCoreTests/Input/EdgeClickZoneTests.swift` for the 15% edges (data-model.md §3 `EdgeClickZone`). Cover:
  - fit only;
  - single view only, so browser mode returns `nil` (follow-up Q5: B);
  - disabled returns `nil`;
  - points exactly on the boundary.
- [X] T032 [P] [US3] Add failing tests to `Tests/ImageViewerMacAppTests/GestureFlowTests.swift`:
  - `W`/`S` and gesture commands run the same actions as `⌘↑`/`⌘[` through the gate;
  - they are suppressed while the `⌘F` bar or any overlay has focus;
  - gestures disarm the `017` boundary confirmation;
  - edge-click next keeps it armed (data-model.md §4);
  - with gestures on, a real `ImageCanvasView` fed synthetic right-button events opens no context menu after a committed or cancelled drag, and still opens it after a clean right click (SC-006, contract C2).

### Implementation

- [X] T033 [P] [US3] Implement `Sources/ImageViewerCore/Input/RightDragGestureRecognizer.swift`. T029 passes
- [X] T034 [P] [US3] Implement `Sources/ImageViewerCore/Input/WheelInputRouter.swift`, wrapping `WheelNavigationDebouncer` with a scaled threshold (research R8). T030 passes
- [X] T035 [P] [US3] Implement `Sources/ImageViewerCore/Input/EdgeClickZone.swift`. T031 passes
- [X] T036 [US3] In `Sources/ImageViewerMacApp/Rendering/ImageCanvasView.swift`:
  - add `rightMouseDown`/`rightMouseDragged`/`rightMouseUp` handling when gestures are on, with a live hint overlay, and keep the context menu on a clean right click;
  - route `scrollWheel` through `WheelInputRouter`, with zoom anchored at the pointer;
  - hit-test edge clicks via `EdgeClickZone`;
  - handle unmodified `W`/`S` in `keyDown` through `ShortcutGate`.
- [X] T037 [US3] Wire the routed commands and `noteNonBoundaryInput()` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` and `Sources/ImageViewerMacApp/App/GalleryNavigationModel.swift`. Handle `W`/`S` in browser mode too. T032 passes
- [X] T038 [US3] Add a Mouse section to `Sources/ImageViewerMacApp/App/GallerySettingsSection.swift`:
  - right-drag gestures toggle;
  - wheel mode picker;
  - sensitivity 1–5;
  - edge click toggle;
  - hover tooltips toggle (FR-013, which hides `.help()` text while keeping accessibility labels).

  Apply the tooltip setting in `UnifiedToolbarView.swift` and the canvas controls.
- [X] T039 [P] [US3] Add ko/en strings for the gesture hints, settings labels, and `W`/`S` menu hints in `Localizable.strings`. Parity test passes

**Checkpoint**: US3 is off by default. `013`/`016` wheel and trackpad tests are unchanged.

---

## Phase 6: User Story 4 — Multi-Select, New Folder from Selection & Show Info (Priority: P3)

**Goal**: Select many items, act on them together with one Undo, group them into a new folder,
and see totals (FR-014–FR-018, Q2: B).

**Independent Test**: quickstart.md rows "Multi-select" through "Show Info".

### Tests (write first, must fail)

- [X] T040 [P] [US4] Add failing tests to `Tests/ImageViewerCoreTests/Domain/BrowserSelectionTests.swift` for data-model.md §5 `BrowserSelection.ids` (ordered, unique, visible only) and `BrowserSelection.anchor` (nil or member), contract C6. Cover:
  - toggle;
  - a range extended forward and backward;
  - select-all;
  - clear;
  - `retain(only:)` after filtering;
  - a range with no anchor.
- [X] T041 [P] [US4] Add failing tests to `Tests/ImageViewerCoreTests/Domain/GroupIntoFolderPlanTests.swift` for data-model.md §7 `GroupIntoFolderPlan` validation reasons:
  - `insideArchive`
  - `containsFolderOrArchive`
  - `crossVolume`
  - `readOnlyLocation`
  - `empty`
  - `symlink`

  Also cover `uniqueFolderName` with the `015` rename rules and the ` 2`/` 3` suffixes.
- [X] T042 [P] [US4] Add failing tests to `Tests/ImageViewerCoreTests/Domain/FileOrganizationModelsTests.swift`:
  - `UndoableActionRecord.batch` replays in reverse order;
  - `UndoableActionRecord.groupIntoFolder` keeps every `GroupedMove.originalURL` and `GroupedMove.movedURL` (data-model.md §7);
  - existing cases are unchanged.
- [X] T043 [P] [US4] Add failing tests to `Tests/ImageViewerCoreTests/Domain/SelectionInfoSummaryTests.swift` for data-model.md §6. Cover:
  - `SelectionInfoSummary.kindCounts` and `SelectionInfoSummary.immediateBytes`;
  - each `SelectionInfoSummary.folderBytes` state transition;
  - `totalBytes` before and after completion;
  - `single` is present only for exactly one image;
  - inside an archive, `immediateBytes` sums `ArchiveEntryDescriptor.uncompressedSize`, and `archiveCompressedBytes` sums `ArchiveEntryDescriptor.compressedSize` (follow-up Q4: B).
- [X] T044 [P] [US4] Add failing tests to `Tests/ImageViewerMacAppTests/GroupIntoFolderFlowTests.swift`, using real temp directories from T003 (contract C8). Cover:
  - success moves N files, and `⌘Z` restores them and moves the empty folder to the Trash;
  - an injected failure at item k (a read-only or locked file) rolls back to 0 displaced files and moves the folder to the Trash;
  - a non-empty folder is never trashed or removed by Undo;
  - no code path calls `removeItem` (permanent delete) on user content (Constitution VII);
  - nothing is overwritten.
- [X] T045 [P] [US4] Add failing tests to `Tests/ImageViewerMacAppTests/BatchActionFlowTests.swift` (contract C7). Cover:
  - batch Trash with one confirmation, and one `⌘Z` restores all;
  - batch Move/Copy;
  - batch color tags;
  - every mutating action is disabled inside a `.cbz`;
  - no permanent-delete command exists in menus or key bindings (FR-018).
- [X] T046 [P] [US4] Add failing tests to `Tests/ImageViewerMacAppTests/FolderSizeCalculatorTests.swift` for data-model.md §6 `FolderSizeCalculator`. Cover:
  - the exact sum on the T003 nested fixture;
  - symlinks are skipped;
  - the calculator never leaves `root`;
  - cancellation stops it within one 256-entry batch;
  - an unreadable subfolder gives a partial result.
- [X] T047 [P] [US4] Add failing perf tests:
  - `Tests/ImageViewerPerfTests/ShowInfoPerfTests.swift`: 1,000 files in `<= PerfBudget.scaled(.seconds(1))` (SC-007);
  - `Tests/ImageViewerPerfTests/GroupIntoFolderPerfTests.swift`: 500 files, 0 loss, one Undo restores 500 (SC-008).

  *Implemented in `Tests/ImageViewerMacAppTests/SelectionPerfTests.swift`: both budgets need app-layer types (`FolderSizeCalculator`, the group executor), and the perf target depends on Core only.*

### Implementation

- [X] T048 [P] [US4] Implement `Sources/ImageViewerCore/Domain/BrowserSelection.swift`. T040 passes
- [X] T049 [P] [US4] Implement `Sources/ImageViewerCore/Domain/GroupIntoFolderPlan.swift`. T041 passes
- [X] T050 [P] [US4] Extend `UndoableActionRecord` with `batch` and `groupIntoFolder`, and add `GroupedMove`, in `Sources/ImageViewerCore/Domain/FileOrganizationModels.swift`. T042 passes
- [X] T051 [P] [US4] Implement `Sources/ImageViewerCore/Domain/SelectionInfoSummary.swift`. T043 passes
- [X] T052 [US4] In `Sources/ImageViewerMacApp/Platform/FileOrganizationService.swift`:
  - add `createFolder(named:in:)`, which refuses to overwrite;
  - add `trashFolderIfEmpty(_:)`, which uses `FileManager.trashItem` and never `removeItem`;
  - add a group executor that validates, creates the folder, moves each file, and rolls back on failure (data-model.md §7 group executor state, research R11).

  T044 passes.
- [X] T053 [P] [US4] Implement `Sources/ImageViewerMacApp/Platform/FolderSizeCalculator.swift` (research R12). T046 passes
- [X] T054 [US4] Add the selection to `Sources/ImageViewerMacApp/App/GalleryBrowserModel.swift`:
  - clear it on container, filter, or sort generation changes;
  - add batch Trash and Move recorded as one `UndoableActionRecord.batch`;
  - add batch Copy and color tags, which are not recorded in Undo (FR-015, as in `015`);
  - add the group action recorded as `groupIntoFolder`;
  - make `⌘Z` replay both.

  Extend the existing Undo handler in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`. T045 passes.
- [X] T055 [US4] In `Sources/ImageViewerMacApp/App/ThumbnailBrowserView.swift` and `Sources/ImageViewerMacApp/App/BrowserCardView.swift`:
  - `⌘`-click toggles and `Shift`-click extends;
  - `⌘A` and `Esc` are handled through the gate;
  - empty-space click clears;
  - selected styling plus the `isSelected` accessibility trait;
  - an "N selected" label in the toolbar summary (`UnifiedToolbarView.swift`).
- [X] T056 [US4] Add the browser card context menu with:
  - Show Info;
  - New Folder from Selection, disabled with a localized reason from `GroupIntoFolderPlan`;
  - Move to Trash, Copy to…, Move to…, Tags, and Reveal.

  Inside an archive, only Show Info and Reveal parent archive stay enabled (contract C7). Do this in `BrowserCardView.swift`.
- [X] T057 [P] [US4] Add `Sources/ImageViewerMacApp/App/NewFolderPromptOverlay.swift`:
  - a name field prefilled with the unique default;
  - `015` validation errors shown inline;
  - `isNewFolderPromptOverlay` set in the gate context while it is open.
- [X] T058 [P] [US4] Add `Sources/ImageViewerMacApp/App/SelectionInfoPopover.swift`:
  - immediate totals;
  - a "Calculating…" row that updates;
  - the task is cancelled when the popover closes or the selection changes;
  - for a single image, the `ImageInfoSnapshot` fields from XPC `inspectMetadata`;
  - redacted basenames only (contract C9).
- [X] T059 [P] [US4] Add an `NSHostingView` bounds test for the popover and the prompt overlay at 640/1280 pt in `Tests/ImageViewerMacAppTests/SelectionInfoLayoutBoundsTests.swift`. Implement until it passes
- [X] T060 [P] [US4] Add ko/en strings for selection counts, menu items, disabled reasons, the folder prompt, Show Info labels, and "Calculating…". Parity test passes
- [X] T061 [US4] Make the T047 perf tests pass, profiling if needed. Do not loosen the budgets
- [X] T066 [P] [US4] Add failing tests to `Tests/ImageViewerMacAppTests/BatchOperationRunnerFlowTests.swift` for data-model.md §7 `BatchOperationRunner` (FR-015a, contract C7), using real temp directories and a test `MonotonicClock`. Cover:
  - progress is published only after `1 s`;
  - cancel at item k rolls back each kind (Trash → restored, Move → moved back, Copy → created copies moved to the Trash, Group → files back and the empty folder in the Trash);
  - a cancelled batch stores no Undo record;
  - a rollback step that fails stops and reports both errors;
  - batch Trash with `n >= 2` confirms even when `AppSettings.confirmBeforeTrash` is false, and `n == 1` follows the setting (follow-up Q1: B);
  - partial Undo after emptying part of the Trash restores the rest, reports the failed count and the first three names, and clears the slot (follow-up Q3: A).
- [X] T067 [US4] Implement `Sources/ImageViewerMacApp/Platform/BatchOperationRunner.swift` (data-model.md §7). Route the T052 group executor and the T054 batch actions through it, and extend the Undo handler for partial results. T066 passes
- [X] T068 [P] [US4] Add `Sources/ImageViewerMacApp/App/BatchProgressOverlay.swift`: `n` of total, a Cancel button, VoiceOver progress updates, and the overlay flag set in the `ShortcutGate` context. Add ko/en strings for progress, cancel, rollback, and partial-Undo notices. Parity and bounds tests pass

**Checkpoint**: US4 is done. A plain click still opens the item (`017` Q4).

---

## Phase 7: Polish & Cross-Cutting

- [X] T062 [P] Run the full quickstart.md automated block: build, tests, TSan, ASan, governance unittest and audit, packaging, and bundle assert. Fix any failure at its root cause
- [X] T063 [P] Regression sweep: confirm the `013`–`017` flow suites pass unchanged with all new settings at their defaults (SC-009)
- [X] T064 [P] Update docs for Phase ②:
  - `docs/CAPABILITIES.md` / `.en.md` (new interactions);
  - `docs/ROADMAP.md` / `.en.md` (018 done, 019 next);
  - `CHANGELOG.md` / `.en.md` (Added: hold-to-zoom, locks, gestures, wheel/edge options, multi-select, New Folder from Selection, Show Info).
- [X] T065 Record the manual checks M1–M5 (quickstart.md) in the PR ② description as pending or done, per Constitution VI

---

## Dependencies & Execution Order

- **Phase 1** → everything.
- **Phase 2 (US1)**: T004 → T005 → T006 (dropped) → T007/T008 → T009–T014 → T015 (⚠ APPROVAL). This phase is independent of Phases 3–6.
- **Phase 3** must finish after Phase 2 merges, because PR ② builds on the `macOS 26` baseline. It blocks US2–US4.
- **US2** (Phase 4) → **US3** (Phase 5). Both edit `ImageCanvasView.swift`, and US3's right-button handling builds on the US2 classifier.
- **US4** (Phase 6) depends only on Phase 3. It can run in parallel with US2 and US3 because it touches different files. Exception: T054 edits the `ImageViewerApp.swift` Undo handler, so it runs after T026 and T037.
- **Phase 7** runs after all stories.

## Parallel Examples

- **Phase 2**: T007 and T008 together. After that, T010 and T014 in parallel with T009.
- **US2**: T020, T021, T022 (tests) together. Then T023 and T024 together.
- **US3**: T029, T030, T031, T032 together. Then T033, T034, T035 together.
- **US4**: T040–T047 and T066 (tests) together. Then T048–T051 and T053 together. Then T057, T058, and T068 together. T067 runs after T052 and T054.

## Implementation Strategy

1. **MVP = Phase 2 (US1)**. It removes the `macOS 15` CI tax right away (SC-001–SC-003) and can ship as `v2.0.0-alpha.2`-or-later on its own.
2. **Phase ② increments**: US2 (locks and hold) → US3 (mouse options) → US4 (multi-select). Each increment is independently testable with default settings unchanged. They ship together in PR ② (Q5: A).
