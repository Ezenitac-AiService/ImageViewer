---

description: "Actionable TDD-ordered task list for 018-gestures-and-view-locks"
---

# Tasks: Gestures, View Locks, Multi-Select & macOS 26 Baseline (`018-gestures-and-view-locks`)

**Input**: Design documents from `specs/018-gestures-and-view-locks/`

**Prerequisites**: `plan.md`, `spec.md`, `research.md`, `data-model.md`, `contracts/input-selection-contracts.md`, `quickstart.md`, Constitution `v5.1.0`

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
| PR ② | US2–US4 (Phases 3–10) | `macos-26` only |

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
- [X] T010 [P] [US1] Set `LSMinimumSystemVersion` to `26.0` in `packaging/macos/Info.plist.in` and `packaging/macos/DecoderService.Info.plist.in`. T008 passes (data-model.md §8 `PlatformBaseline.minimumOS`)
- [X] T011 [US1] Restrict CI to `macos-26`:
  - `.github/workflows/ci.yml`: matrix `[macos-26]` and the header comment;
  - `.github/workflows/dependency-audit.yml`: job name `Governance Audit (macos-26)` and `runs-on: macos-26`;
  - `.github/workflows/release.yml`: every `runs-on` and matrix becomes `macos-26`, header comment included (FR-002).
- [X] T012 [US1] Update `packaging/release-notes.md.in` and `packaging/verify/render-release-notes.py`:
  - remove `@MACOS_15_STATUS@` and the `macos-15-arm64` record;
  - state `macOS 26+`;
  - list `macOS 15` and earlier as not supported (FR-000 revised; no build pointer, since none exists).

  Run the existing render test, or add one in `packaging/verify/test_verify_repo_governance.py`.
- [X] T013 [US1] Implement the T007 rules in `packaging/verify/verify-repo-governance.py`. The audit passes on the repo after T009–T012 and T014 (data-model.md §8 `PlatformBaseline.minimumOS`, `PlatformBaseline.runners`)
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
  - missing, unreadable, or unknown values normalize to the defaults, and out-of-range numbers clamp to the nearest limit;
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

- [X] T023 [P] [US2] Implement `Sources/ImageViewerCore/Input/PointerPressClassifier.swift` (data-model.md §3 `PointerPressClassifier.holdDelay`, `PointerPressClassifier.dragThreshold`). T020 passes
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

- [X] T033 [P] [US3] Implement `Sources/ImageViewerCore/Input/RightDragGestureRecognizer.swift`. T029 passes (data-model.md §3 `RightDragGestureRecognizer.commitThreshold`, `RightDragGestureRecognizer.dominantAxisRatio`)
- [X] T034 [P] [US3] Implement `Sources/ImageViewerCore/Input/WheelInputRouter.swift`, wrapping `WheelNavigationDebouncer` with a scaled threshold (research R8). T030 passes (data-model.md §3 `WheelInputRouter.thresholdMultipliers`, `WheelInputRouter.zoomRateMultipliers`)
- [X] T035 [P] [US3] Implement `Sources/ImageViewerCore/Input/EdgeClickZone.swift`. T031 passes (data-model.md §3 `EdgeClickZone.edgeFraction`)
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

- [X] T048 [P] [US4] Implement `Sources/ImageViewerCore/Domain/BrowserSelection.swift`. T040 passes (data-model.md §5 `BrowserSelection.ids`, `BrowserSelection.anchor`)
- [X] T049 [P] [US4] Implement `Sources/ImageViewerCore/Domain/GroupIntoFolderPlan.swift`. T041 passes (data-model.md §7 `GroupIntoFolderPlan` disabled reasons)
- [X] T050 [P] [US4] Extend `UndoableActionRecord` with `batch` and `groupIntoFolder`, and add `GroupedMove`, in `Sources/ImageViewerCore/Domain/FileOrganizationModels.swift`. T042 passes (data-model.md §7 `GroupedMove.originalURL`, `GroupedMove.movedURL`)
- [X] T051 [P] [US4] Implement `Sources/ImageViewerCore/Domain/SelectionInfoSummary.swift`. T043 passes (data-model.md §6 `SelectionInfoSummary.folderBytes`, `SelectionInfoSummary.single`, `SelectionInfoSummary.archiveCompressedBytes`)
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
- **Phase 8** runs after Phase 7. **Phase 9** runs after Phase 8, in task order: T085 before T089 (both change the zoom scale), then T095 and T096 (T095 after T081, T096 after T084), and T090–T092 last. T093, T094, T097, and T098 are already done and block nothing.
- **Phase 10** runs after Phase 9, in this order: T099, T101, T102 (all change `BatchOperationRunner.swift` or `ImageViewerApp.swift`), T105, then T100, T103, and T104 in any order, then T106, T109, T110, T107, and T108.

## Parallel Examples

- **Phase 2**: T007 and T008 together. After that, T010 and T014 in parallel with T009.
- **US2**: T020, T021, T022 (tests) together. Then T023 and T024 together.
- **US3**: T029, T030, T031, T032 together. Then T033, T034, T035 together.
- **US4**: T040–T047 and T066 (tests) together. Then T048–T051 and T053 together. Then T057, T058, and T068 together. T067 runs after T052 and T054.

## Implementation Strategy

1. **MVP = Phase 2 (US1)**. It removes the `macOS 15` CI tax right away (SC-001–SC-003) and can ship as `v2.0.0-alpha.1` or later on its own.
2. **Phase ② increments**: US2 (locks and hold) → US3 (mouse options) → US4 (multi-select). Each increment is independently testable with default settings unchanged. They ship together in PR ② (Q5: A).

## Phase 8: Convergence

- [X] T069 [US4] Apply batch Move to Trash, Move to…, Copy to…, and color tags to every selected item, folders and archives included (or disable the action with a localized reason), instead of silently skipping them in `mediaEntries(_:)`. The confirmation count and names cover the whole selection, and one `⌘Z` restores it. Write failing mixed-selection tests first in `Tests/ImageViewerMacAppTests/BatchActionFlowTests.swift`. Files: `Sources/ImageViewerMacApp/App/SelectionController.swift`, `Sources/ImageViewerMacApp/App/BrowserCardContextMenu.swift` per FR-015, US4/AC8, contract C7 (partial)
- [X] T070 [US4] Run each batch item's file operation off the main actor in `Sources/ImageViewerMacApp/Platform/BatchOperationRunner.swift`, and publish progress from the clock rather than only after an item finishes, so a batch whose current item takes longer than `1 s` (for example one large cross-volume copy) shows progress and a responsive Cancel button. Write a failing slow-item test first in `Tests/ImageViewerMacAppTests/BatchOperationRunnerFlowTests.swift` per FR-015a, plan: controls respond within `100 ms` (partial)
- [X] T071 [US4] Block re-entrant input while a batch runs: gate `browserClick` on every `hasBlockingFocus` flag except text focus (a click still opens a card while the `⌘F` field has focus, `017`), and refuse New Folder from Selection (`requestNewFolderFromSelection`, `confirmNewFolder`) while `batchRunner.isRunning`, so the session container and the shared runner cannot change mid-batch. Write failing tests first. File: `Sources/ImageViewerMacApp/App/SelectionController.swift` per FR-019, FR-015a (partial)
- [X] T072 [US4] Show the available EXIF camera fields (at least make, model, lens, exposure, aperture, and ISO) for a single image in Show Info. Add optional, bounded, sanitized fields to the existing `inspectMetadata` payload parsed inside `DecoderService.xpc`, with no new XPC selector and old payloads still decoding. Missing fields are omitted, and labels ship in ko/en. Files: `Sources/ImageViewerCore/IPC/DecoderIPCModels.swift`, `Sources/ImageViewerDecoderService/IsolatedImageDecoder.swift`, `Sources/ImageViewerMacApp/App/SelectionInfoPopover.swift` per FR-017, US4/AC3, contract C9 (missing) (data-model.md §6 `SelectionInfoSummary.singleCamera`)
- [X] T073 [US4] Surface `FolderSizeCalculator.Result.isPartial` in Show Info: when a subfolder could not be read, keep the sum but show the localized "some folder sizes could not be read" note instead of presenting it as complete. Files: `Sources/ImageViewerMacApp/App/SelectionController.swift`, `Sources/ImageViewerCore/Domain/SelectionInfoSummary.swift` per FR-017, data-model.md §6 `FolderSizeCalculator` (partial)
- [X] T074 [US4] Cancel the folder-size task and close Show Info on every selection change (`⌘`-click, `Shift`-click, `⌘A`, and the filter, sort, and container clears), not only through `clearBrowserSelection()` and popover dismissal. Files: `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`, `Sources/ImageViewerMacApp/App/SelectionController.swift` per FR-017, contract C9 (partial)
- [X] T075 [US4] Reveal the whole selection with one Finder call that selects every item, instead of one `activateFileViewerSelecting` call per item capped at 20. Files: `Sources/ImageViewerMacApp/App/SelectionController.swift`, `Sources/ImageViewerMacApp/Platform/FileOrganizationService.swift` per FR-015 (partial)
- [X] T076 [US2] Post the clamp notice when the saved locked zoom is out of range. `AppSettings` normalization clamps the value on load, so `ViewLockPolicy` never reports `clamped` for an edited settings file. Write a failing test first that loads such a file. Files: `Sources/ImageViewerCore/Persistence/SettingsStore.swift`, `Sources/ImageViewerMacApp/App/ViewLockController.swift` per contract C4, Edge Case "Zoom lock beyond limits" (partial)
- [X] T077 [US4] Reject over-length folder names (more than 255 UTF-16 units, the limit measured on APFS; a byte limit would reject valid Korean names) in `GroupIntoFolderPlan.isValidFolderName`, so the prompt shows the inline error and stays open. File: `Sources/ImageViewerCore/Domain/GroupIntoFolderPlan.swift` per Edge Case "Name collisions" (partial) (data-model.md §7 `GroupIntoFolderPlan.maxNameLength`)
- [X] T078 [US3] Wrap the right-drag gesture description in the Mouse settings, which is cut off after one line in the packaged app, and extend the `NSHostingView` bounds test to assert its full height in both languages. File: `Sources/ImageViewerMacApp/App/GallerySettingsSection.swift` per FR-020, Constitution III (partial)
- [X] T079 [US3] Refresh the Info HUD zoom percentage after wheel zoom: `zoomAnchored` skips the `refreshInfoZoom()` call that `zoomBy` makes. File: `Sources/ImageViewerMacApp/App/CanvasInputSupport.swift` per FR-011 (partial)
- [X] T080 [US4] Replace the quadratic lookups in `mediaEntries(_:)` and `BrowserSelection.extend(to:in:)` with set or dictionary lookups. Each measured about `0.2 s` at the planned `10,000`-item scale, over the `100 ms` response floor. Add a budgeted perf test. Files: `Sources/ImageViewerMacApp/App/SelectionController.swift`, `Sources/ImageViewerCore/Domain/BrowserSelection.swift` per plan: Scale/Scope, Performance Goals (partial)

## Phase 9: Convergence

- [X] T081 [US4] CRITICAL: Keep the UI responsive (`<= 100 ms`) at the planned `10,000`-item scale. Measured on the main actor with 10,000 files: `⌘Z` after a batch Trash `18.4 s`, color tags `3.4 s`, `groupValidation(for:)` while building the card menu `0.14 s`. Run Undo file operations and tag reads/writes off the main actor, apply each result to the session once (no per-item `insertRestoredEntry`), and keep partial-Undo and single-slot semantics. Show progress after `1 s` without a Cancel button, and block other file actions while they run. Write failing tests first: budgets in `Tests/ImageViewerMacAppTests/SelectionPerfTests.swift`, and progress after `1 s`, no Cancel, and blocked file actions in `Tests/ImageViewerMacAppTests/BatchOperationRunnerFlowTests.swift`. Add ko/en progress titles for Undo and tagging. Files: `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`, `Sources/ImageViewerMacApp/App/SelectionController.swift`, `Sources/ImageViewerMacApp/App/BrowserCardContextMenu.swift`, `Sources/ImageViewerMacApp/Platform/BatchOperationRunner.swift`, `Sources/ImageViewerMacApp/App/BatchProgressOverlay.swift`, `Sources/ImageViewerMacApp/Resources/{ko,en}.lproj/Localizable.strings` per FR-015b, Constitution: Responsiveness floor, plan: Scale/Scope (contradicts)
- [X] T082 [US4] Make the menu-bar commands act on the browser selection when there is one: Move to Trash (`⌘⌫`), Reveal, Move to…, Copy to…, Tags, and Rename. Today they act on `session.currentEntry`, so `⌘⌫` with three other cards selected targets an unselected file. Rename acts on the one selected image or video, and is disabled with a localized ko/en reason for two or more items, or for a folder or archive. Two or more items always confirm. Also verify in the packaged app that the plain Delete key reaches the browser: it showed no confirmation in one check. Write failing tests first in `Tests/ImageViewerMacAppTests/BatchActionFlowTests.swift`, one case per command. Files: `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`, `Sources/ImageViewerMacApp/Resources/{ko,en}.lproj/Localizable.strings` per FR-015, US4/AC8, contract C7, Constitution VII, quickstart "Batch Trash + Undo" (contradicts)
- [X] T083 [US4] Disable the file commands (`⌘⌫`, `⌘Z`, Rename, Move to…, Copy to…, Tags, New Folder from Selection) while any modal overlay is open (single and batch Trash confirmation, archive password, Rename, New Folder name prompt, batch progress), in the menu bar, the card menu, and the model methods they call, and leave `⌘⌫` and `⌘Z` to the text field while any text field has focus. `requestMoveToTrash()` currently starts with the prompt open, because neither it nor the menu item checks `newFolderPrompt`; Tags checks no overlay at all. Write failing tests first in `Tests/ImageViewerMacAppTests/BatchActionFlowTests.swift`, one case per overlay and command. Files: `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`, `Sources/ImageViewerMacApp/App/SelectionController.swift`, `Sources/ImageViewerMacApp/App/BrowserCardContextMenu.swift` per FR-019, Edge Case "Modal and text-input guards", Constitution VII (partial)
- [X] T084 [US4] Clean up the item that was being copied when a batch Copy fails: copying a folder with one unreadable file leaves a partial folder at the destination, which rollback misses and which blocks a retry with a name collision. Move only what this copy created to the Trash (never `removeItem`), and report both errors if that fails. Write a failing test first with a real unreadable file in `Tests/ImageViewerMacAppTests/BatchOperationRunnerFlowTests.swift`. Files: `Sources/ImageViewerMacApp/Platform/FileOrganizationService.swift`, `Sources/ImageViewerMacApp/App/SelectionController.swift` per FR-015a, Constitution VII (partial)
- [X] T085 [US2] Carry the fit mode with the zoom lock. Locking at Actual Size (`⌘1`) records `1.0` as a manual scale, so the next image opens at fit size instead of 100%. Locking at fit also yields `.manual`, so edge click stops working although the image is at fit zoom. Persist the mode as data-model.md §1 `AppSettings.lockedFitMode` and apply it through data-model.md §2 `ViewLockState.fitMode`. Write failing tests first in `Tests/ImageViewerCoreTests/Persistence/SettingsStoreTests.swift` (a missing or unknown `lockedFitMode` gives the default, and a round trip keeps it), `Tests/ImageViewerCoreTests/Domain/ViewLockPolicyTests.swift`, and `Tests/ImageViewerMacAppTests/ViewLockFlowTests.swift`, including a 100-image sequence that keeps the locked rotation and zoom (SC-005). Files: `Sources/ImageViewerCore/Domain/ViewLockPolicy.swift`, `Sources/ImageViewerCore/Persistence/SettingsStore.swift`, `Sources/ImageViewerMacApp/App/ViewLockController.swift` per FR-007, FR-012, US2/AC5, US3/AC7 (partial)
- [X] T086 [US2] Keep the lock indicator visible while the Info HUD (`⌘I`) is open: both are placed at the top trailing corner of the same `ZStack`, and the HUD is drawn over the indicator. First write a failing `NSHostingView` layout test in `Tests/ImageViewerMacAppTests/ViewLockIndicatorLayoutTests.swift` asserting that the two frames do not intersect at 640 and 1280 pt, in both languages. File: `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` per FR-008, Constitution III (partial)
- [X] T087 [US4] Support Move to Trash from a browser card in single-file mode with the `015` single-file rules. `runBatchTrash` accepts only `.folder` sessions and shows the unrelated "archive is read-only" error. Write a failing test first. File: `Sources/ImageViewerMacApp/App/SelectionController.swift` per FR-015 (partial)
- [X] T088 [US4] Show dimensions, and capture date and camera fields when available, for a single image inside a `.zip`/`.cbz`. `showInfo` skips metadata for archive sessions. Write failing tests first in `Tests/ImageViewerMacAppTests/SelectionConvergenceTests.swift`: a single archive image shows its dimensions and camera fields, and missing fields are omitted. Add a negative security test with hostile EXIF in an archive entry: over-long text, control characters, and out-of-range numbers are bounded or omitted (Constitution VII). Use the existing archive-entry decode path in `DecoderService.xpc` with no new selector and no parsing in the main process. Files: `Sources/ImageViewerMacApp/App/SelectionController.swift`, `Sources/ImageViewerDecoderService/IsolatedImageDecoder.swift` per FR-017, US4/AC3, contract C9 (partial)
- [X] T089 [US3] Start wheel zoom from the scale on screen. In Actual Size mode `zoomScale` is `1.0`, so the first wheel step switches to a manual scale relative to fit and the image jumps instead of zooming around the pointer. Convert the displayed scale to the equivalent manual scale first, clamped to `10%`–`3200%` of fit (Edge Case "Zoom lock beyond limits"). Write failing tests first, including a tiny image below the limit. Files: `Sources/ImageViewerMacApp/App/CanvasInputSupport.swift`, `Sources/ImageViewerMacApp/Rendering/ImageCanvasView.swift` per FR-011, US3/AC5 (partial)
- [X] T095 [US4] CRITICAL: Prove the `<= 100 ms` response floor at `10,000` selected items for the operations T081 does not cover: batch Trash, Move, Copy, New Folder from Selection, Show Info, and Reveal. Add one budgeted test per operation to `Tests/ImageViewerMacAppTests/SelectionPerfTests.swift` that measures how long the main actor is blocked, using real temp files and a recording presenter for the Finder call. Where a budget fails, move the per-item work off the main actor; do not loosen the budget. Files: `Sources/ImageViewerMacApp/App/SelectionController.swift`, `Sources/ImageViewerMacApp/Platform/BatchOperationRunner.swift` per Constitution: Responsiveness at scale, FR-015a, FR-016, FR-017 (missing)
- [X] T096 [US4] CRITICAL: Add tests that make batch Trash and batch Move fail midway on a real file error, in `Tests/ImageViewerMacAppTests/BatchOperationRunnerFlowTests.swift`. Each proves that no file is lost, displaced, or left partially written, that no Undo record is stored, and that the error names the item. Today only cancelling is tested for these two; T084 covers Copy, and `GroupIntoFolderFlowTests` covers New Folder from Selection. Fix any failure in `Sources/ImageViewerMacApp/App/SelectionController.swift` per FR-015a, Constitution VII (missing)
- [X] T090 Update the user-facing docs for Phase 9 in Korean and English: `CHANGELOG.md` / `CHANGELOG.en.md` and, where behavior is described, `docs/CAPABILITIES.md` / `docs/CAPABILITIES.en.md`, per Constitution I
- [X] T091 Check every row of the quickstart.md Phase ② table, and T069–T089 and T093–T098, in the packaged app on disposable fixtures. Rotation lock, `⌘A`, `W` with Korean input, T072, and T078 were checked before; repeat them if later edits touch them. Include batch Trash and `⌘Z` on a mixed selection and a browser that empties at once. Record the results and what stays unverified in the PR ② description, per Constitution VI. Result (2026-12-22): passed except the rows that could not be driven there, which PR ② lists as not checked in the app: right-button hold and drag gestures, a locked file mid-batch, partial Undo after emptying the Trash, and an external volume (all but the last covered by automated tests), plus M1, M2, and M4
- [X] T092 After the last edit, rerun the full quickstart.md automated block: build, tests, TSan, ASan, governance unittest and audit, packaging, and bundle assert. No test is skipped or weakened, per Constitution III
- [X] T093 [US4] Fix the browser crash ("Index out of range") when many cards disappear at once: rows and columns in `Sources/ImageViewerMacApp/App/ThumbnailBrowserView.swift` carry their cards by value. Covered by `Tests/ImageViewerMacAppTests/BrowserShrinkTests.swift`, which crashed before the fix. Recorded afterwards; the packaged-app check is part of T091, per FR-015, US4/AC8
- [X] T094 [US4] Show the capture time in Show Info as the camera's own clock time instead of converting it to the local time zone. File: `Sources/ImageViewerMacApp/App/SelectionInfoPopover.swift`, covered by `Tests/ImageViewerMacAppTests/SelectionConvergenceTests.swift`. Recorded afterwards, per FR-017
- [X] T097 [US4] Fix problems found while implementing this phase: (1) `PathGuard` and `SystemFinderTagOperator` trusted values cached in a listed `URL`, so a file replaced by a symlink passed the check, and tagging could write back stale tags; (2) decoding the current image right after a rollback or partial Undo cleared the message about it; (3) renaming a video, or undoing that, turned its entry into an image, and a recursive entry lost its folder in the ID; (4) `lockedZoomScale` of another mode could post a clamp notice. Files: `Sources/ImageViewerCore/Security/PathGuard.swift`, `Sources/ImageViewerCore/Session/ViewerSession.swift`, `Sources/ImageViewerMacApp/Platform/FileOrganizationService.swift`, `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`, covered by `GroupIntoFolderFlowTests`, `BatchOperationRunnerFlowTests`, `FileCommandFlowTests`, and `ViewLockPolicyTests`, per FR-015, FR-015a, Constitution VII
- [X] T098 [US4] Fix problems found in the packaged app: `⌘F` did not move the focus to the filter field, so typing and `⌘⌫` went to the browser; `⌘Z` did nothing in a text field, because the File menu owns the shortcut; the Tags submenu of a card did not look disabled inside an archive. Files: `Sources/ImageViewerMacApp/App/FilterBarView.swift`, `Sources/ImageViewerMacApp/App/FileCommandController.swift`, `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`, `Sources/ImageViewerMacApp/App/BrowserCardContextMenu.swift`, covered by `FileCommandFlowTests` (`⌘Z`) and the packaged-app check, per FR-015, FR-019

## Phase 10: Convergence

- [X] T099 [US4] CRITICAL: Never leave a half-finished batch when the app quits. The app delegate has no `applicationShouldTerminate`, so `⌘Q`, or closing the last window, during a batch Trash, Move, Copy, New Folder from Selection, or Undo ends the process with some files moved, no rollback, and no Undo record. Delay the quit while `batchRunner.isRunning`: cancel and roll back a cancellable batch, let Undo and tagging finish, then quit. Stay open and show the message when a rollback fails. Keep the last viewer window open while an operation runs (spec Edge Case "Quitting during a batch"). Write failing tests first in `Tests/ImageViewerMacAppTests/BatchOperationRunnerFlowTests.swift`. File: `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` per FR-015a, FR-015b, Constitution VII (partial)
- [X] T100 [US4] CRITICAL: Keep Copy File responsive for a large selection. `copyFiles(_:)` writes every URL to the pasteboard on the main actor; the same call on a private pasteboard measured `0.67 s` for 10,000 files (`0.12 s` for 1,000). Bring it within `100 ms` and add a budgeted 10,000-item test to `Tests/ImageViewerMacAppTests/SelectionPerfTests.swift` that uses the real presenter code on a private pasteboard, never the user's clipboard. Files: `Sources/ImageViewerMacApp/App/FileCommandController.swift`, `Sources/ImageViewerMacApp/Platform/FileOrganizationService.swift` per FR-015, Constitution: Responsiveness at scale (partial)
- [X] T101 [US4] CRITICAL: Show progress while a batch rolls back. In the `.failing` state `BatchProgressOverlay` draws nothing although input stays blocked, and in `.cancelling` it shows text without `n` of total. After `1 s`, show localized rollback progress (`n` of total, no Cancel) in both states. Write failing tests first in `Tests/ImageViewerMacAppTests/BatchOperationRunnerFlowTests.swift`. Files: `Sources/ImageViewerMacApp/Platform/BatchOperationRunner.swift`, `Sources/ImageViewerMacApp/App/BatchProgressOverlay.swift`, `Sources/ImageViewerMacApp/Resources/{ko,en}.lproj/Localizable.strings` per FR-015a, FR-021, Constitution: Responsiveness at scale (partial)
- [X] T102 [US4] CRITICAL: Localize the reasons in the rollback-failure message and name the file that could not be restored. `BatchOperationRunner.describe(_:)` puts Swift case names such as `permissionDenied` into the Korean and English text, and the rollback step's error has no item name. Cover the single-item Copy cleanup message too. Write failing tests first in `Tests/ImageViewerMacAppTests/BatchOperationRunnerFlowTests.swift`, in both languages. Files: `Sources/ImageViewerMacApp/Platform/BatchOperationRunner.swift`, `Sources/ImageViewerMacApp/Platform/FileOrganizationService.swift`, `Sources/ImageViewerMacApp/App/SelectionController.swift`, `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` per FR-015a, FR-021, Constitution II (partial)
- [X] T103 [US4] CRITICAL: Add the missing automated test for the `⌘F` focus fix of T098, and focus the field only in the key window. With two windows open, which happens when a folder is opened from Finder, the other window's filter field took the focus in the packaged app and typing was lost. Test one and two windows through `NSHostingView` in real windows, and the disabled Tags items of a card inside an archive. File: `Sources/ImageViewerMacApp/App/FilterBarView.swift` per T098, FR-019, Constitution III (partial)
- [X] T104 [US3] Support right-drag gestures while a video is shown in single view. `VideoCanvasView` handles no right-button events, so the gestures stop working when the user reaches a video. Show the same hint, and open no menu after a drag. Keep the player's own clicks, scrolling, and context menu unchanged, and nothing changes while the setting is off. Write a failing test first. File: `Sources/ImageViewerMacApp/Rendering/VideoCanvasView.swift` per FR-009, contract C2 (partial)
- [X] T105 [US4] Apply a change of the recursive-subfolders setting made during a batch once the batch ends. `updateSettings` saves the new value, but `openFolder` refuses to reload while a batch runs, so the list no longer matches the setting. Write a failing test first. File: `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` per FR-019, T071 (partial)
- [X] T106 Update the user-facing docs for Phase 10 in Korean and English: `CHANGELOG.md` / `CHANGELOG.en.md` and, where behavior is described, `docs/CAPABILITIES.md` / `docs/CAPABILITIES.en.md`, per Constitution I (partial)
- [X] T107 Check T099–T105, T109, and T110 in the packaged app on disposable fixtures, including the quickstart.md rows "Quit during a batch", "Two windows", and "Gestures on a video". Record the results and what stays unverified in the pull request, per Constitution VI (missing)
- [X] T109 [US4] Keep the sidebar as the user left it when another folder, archive, or file is opened; every open built a new `ViewerSession` and closed it. It still starts hidden at launch (`008`). Found by the user on 2026-12-22. Test in `Tests/ImageViewerMacAppTests/SidebarLayoutBoundsTests.swift`. File: `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` per `017` FR-002, `017` FR-007 (partial)
- [X] T110 [US4] Show the subfolders when a folder is chosen by its name in the sidebar tree. Only the small arrow opened them, expanding a child folded the whole tree because the root counted as open only while nothing else was, and the empty part of a row took no click. Found by the user on 2026-12-22. Test in `Tests/ImageViewerMacAppTests/SidebarLayoutBoundsTests.swift`. File: `Sources/ImageViewerMacApp/App/GallerySidebarView.swift` per `017` FR-007 (partial)
- [X] T108 After the last edit, rerun the full quickstart.md automated block: build, tests, TSan, ASan, governance unittest and audit, packaging, and bundle assert. No test is skipped or weakened. Then set the finished rows of the plan.md Constitution Check to PASS; this status-only edit needs no rerun, per Constitution III, Traceability & Convergence Gate (missing)

## Phase 11: Convergence

- [X] T111 [US4] Keep overlapping clipboard writes in order. Copy File for a selection writes off the main actor since T100, so a second Copy File, or Copy Image, started before the first one ends mixes with it: on a private pasteboard, 10,000 files followed 0.1 s later by 10 files left thousands of the first selection's files and not the newest copy, in 12 of 12 rounds. Run every write of the presenter one after another, skip a write that a newer copy has replaced, and leave exactly the newest copy on the pasteboard, still within `100 ms` on the main actor. Write a failing test first in `Tests/ImageViewerMacAppTests/SelectionPerfTests.swift` with the real presenter on a private pasteboard, never the user's clipboard. File: `Sources/ImageViewerMacApp/Platform/FileOrganizationService.swift` per FR-015, FR-015b, T100 (partial)
- [X] T112 [US4] Hold a viewer window that opens while an operation runs. `LastWindowGuard` takes over only the windows that exist when the operation starts, so a window opened later from Finder closes at once even when it is the last one, and the progress and a rollback-failure message are not seen. The files stay safe, because the quit itself still waits. Write a failing test first in `Tests/ImageViewerMacAppTests/BatchOperationRunnerFlowTests.swift`. File: `Sources/ImageViewerMacApp/App/LastWindowGuard.swift` per FR-015a, Edge Case "Quitting during a batch", T099 (partial)
- [X] T113 [US4] Refresh the sidebar tree after a file operation changes folders or archives. `FolderTreeModel` lists a folder once and keeps that list, and since T109 the sidebar stays open, so a folder made by New Folder from Selection is missing, and one sent to the Trash, moved, or restored by Undo is wrong. Reload the loaded levels off the main actor and keep the expanded folders. Write a failing test first in `Tests/ImageViewerMacAppTests/SidebarLayoutBoundsTests.swift`. Files: `Sources/ImageViewerMacApp/App/GallerySidebarView.swift`, `Sources/ImageViewerMacApp/App/SelectionController.swift` per FR-015, FR-016, `017` FR-007, T110 (partial)
- [X] T114 Update `CHANGELOG.md` / `CHANGELOG.en.md` for T111–T113 where the behavior is visible, and check the three fixes in the packaged app on disposable fixtures. Record the results and what stays unverified in the pull request, per Constitution I, Constitution VI (missing)
- [X] T115 After the last edit, rerun the full quickstart.md automated block: build, tests, TSan, ASan, governance unittest and audit, packaging, and bundle assert. No test is skipped or weakened, per Constitution III, Traceability & Convergence Gate (missing)
