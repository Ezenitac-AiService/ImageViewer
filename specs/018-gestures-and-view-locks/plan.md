# Implementation Plan: Gestures, View Locks, Multi-Select & macOS 26 Baseline (`018`)

**Branch**: `018-gestures-and-view-locks` | **Date**: 2026-12-22 | **Spec**: [spec.md](./spec.md)

## Summary

`018` ships in two phases (Q5: A).

**Phase ① — Platform baseline (US1, FR-000–FR-005).** The final `macOS 15` pre-release was
dropped on 2026-12-22 (FR-000 revised) because the `macos-15` runner queue was blocking merges.
This phase has these steps:

1. Make `release.yml` pass the tag version to the bundle (R5), in the same pull request.
2. Raise the minimum OS to `macOS 26` across the manifest (tools-version `6.2`, R1), both
   `Info.plist` templates, bundle assertions, all three workflows, release-note rendering, and the
   bilingual docs (R2).
3. Move the `main` ruleset's required checks to the `macos-26`-only job names in the same window
   (R4).

There are no availability guards to delete (R3).

**Phase ② — Interactions (US2–US4, FR-006–FR-021).** Phase ② adds pure, testable Core types:

- `PointerPressClassifier` (hold-to-zoom),
- `RightDragGestureRecognizer`,
- `ViewLockPolicy`,
- `WheelInputRouter`,
- `EdgeClickZone`,
- `BrowserSelection`,
- `SelectionInfoSummary`,
- `GroupIntoFolderPlan`.

`ImageCanvasView` and the browser views feed them raw events. Batch Trash/Move and
New Folder from Selection go through one Undo slot (`batch` and `groupIntoFolder` cases, R11).
Folder sizes in Show Info are summed in a cancellable background task (Q2: B, R12). All new
settings default to today's behavior (FR-020). Phase ② is verified on `macos-26` only.

## Technical Context

**Language/Version**: Swift 6 strict concurrency (`.swiftLanguageMode(.v6)`). Manifest moves to
`swift-tools-version: 6.2` (R1). Local toolchain is Swift `6.4.4` with SDK `27.3`. Target is
Apple Silicon `arm64`, `macOS 26.0+`.

**Primary Dependencies**: None external. Apple `Foundation`, `AppKit`, `SwiftUI`, and `ImageIO`
(untrusted parsing stays in `DecoderService.xpc`). Existing IPC `inspectMetadata` is used for
single-image Show Info.

**Storage**: `settings.json` via `SettingsStore`. New fields are backward-compatible and
default-normalized; `schemaVersion` stays `1`, the same approach as `017`
([data-model.md](./data-model.md) §1). Selection, gesture state, and folder-size results live in
memory only.

**Testing**: Swift Testing. Core classifiers are driven by synthetic event timelines through
`MonotonicClock`. Group/Undo tests use real temp directories. Perf tests use
`PerfBudget`: Core-only ones in `ImageViewerPerfTests`, app-layer ones in
`ImageViewerMacAppTests/SelectionPerfTests.swift`. Shell/Python tests cover the governance audit and
release-note rendering. TSan/ASan run with an isolated `--scratch-path`.

**Target Platform**: `macOS 26+` on Apple Silicon. CI runs on the `macos-26` runner only. After
Phase ① merges, no `macos-15` jobs remain (Constitution `v5.0.0`).

**Project Type**: Native desktop app (SwiftUI + AppKit) with a shared Core library and a sandboxed
XPC decoder helper.

**Performance Goals**:

- Hold-to-zoom shows within `100 ms` after the `300 ms` threshold (SC-004).
- Show Info for 1,000 files completes within `1 s`, and the immediate part appears within `1 s`
  even when folders are selected (SC-007).
- New Folder from Selection moves 500 files without loss, and one `⌘Z` restores them (SC-008).
- Controls respond within `100 ms` (constitution floor), also while an operation covers `10,000`
  selected items; work still running after `1 s` shows progress (FR-015a, FR-015b).

**Constraints**:

- Zero new entitlements or XPC selectors.
- Every mutation refuses symlinks, refuses cross-volume moves, and only touches authorized
  locations.
- No permanent delete.
- Archives stay read-only.
- Korean/English strings stay in parity.
- Paths are redacted with `LogRedactor` in UI and logs.
- Trackpad behavior is unchanged.

**Scale/Scope**:

- Selections of up to `10,000` items (folder cap).
- Groups of up to `10,000` files, with the per-item rollback record held in memory.
- About 8 new Core types, about 6 modified app files, 10 new settings, and 4 new Undo cases
  (`batch`, `groupIntoFolder`, `containerTrash`, `containerMove`).

## Constitution Check (`v5.1.0`)

*GATE: passed before Phase 0 and after Phase 1 against `v5.0.0`. Re-checked on 2026-12-22 against
`v5.1.0`. PASS means the design complies. OPEN means the design complies but the code does not yet;
the named tasks close the gap and MUST finish before PR ② merges.*

| Principle / Gate | Status | Evidence / Notes |
|------------------|--------|------------------|
| I. Korean communication | PASS | Replies and commits are in Korean. New UI strings ship in both `ko`/`en` `Localizable.strings`. Release notes are bilingual. |
| II. English specs/code, VoiceOver text | PASS | All artifacts and identifiers are in English. New controls, indicators, and notices have localized VoiceOver text (FR-021); hearing it read aloud is still a manual check (M2). |
| III. TDD | PASS | Every new Core type gets failing tests first. Workflow/bundle changes are covered by governance-audit tests (`test_verify_repo_governance.py` asserts no `macos-15` and a minimum of `26.0`). The browser is rendered while its list shrinks and empties (T093). |
| IV. No mocks/bypass | PASS | The timer is behind the existing `MonotonicClock`, with a real implementation in production. File operations run on real temp directories. A placeholder `macos-15` CI job is explicitly rejected (R4). |
| V. Evidence-based | PASS | R1 (measured manifest probe), R2/R4/R5 (file lines and the GitHub API ruleset), R6/R7/R10/R11 (code lines). Claims based only on documentation are marked **[DOC]**. |
| VI. Skeptical verification, packaged-app check | OPEN: T091 | Residual risks are listed: Xcode on the runner, Finder size parity, gesture feel, VoiceOver for hint/indicator, ruleset timing. Manual checks are in quickstart M1–M5. The packaged-app check is not complete. |
| VII. Zero Trust, reversible file operations | OPEN: T082, T083, T084, T096 | Folder sizing skips symlinks and stays under the authorized root. The group operation validates every item first, then moves atomically per item with rollback. No main-process metadata parsing. Settings follow the default-or-clamp rule (FR-020). Folder items and folder creation are inside the `v5.1.0` write scope. Open: menu commands, including Rename, ignore the selection (T082), some file commands run while an overlay is open (T083), and a failed folder copy leaves a partial folder (T084). Batch Trash and Move have no test that fails midway (T096). |
| VIII. License / clean-room | PASS | Interaction patterns follow common conventions. No third-party code. Zero dependencies. |
| Target Platforms | PASS | Phase ① implements the constitution's `macOS 26+` minimum. No `macOS 15` build is published (FR-000 revised). |
| Build/Lint/Test & Launch gates | PASS | After Phase ①, every gate runs on `macos-26` only. |
| Responsiveness at scale | OPEN: T081, T095 | Batches already run off the main actor with progress after `1 s`. Undo (`18.4 s`), tags (`3.4 s`), and menu validation (`0.14 s`) at 10,000 items still block it (FR-015b). The other selection operations have no budgeted test at that scale (T095). |
| Default behavior stability | PASS | Every new setting defaults to the existing behavior (FR-020, SC-009). |
| Traceability & convergence | OPEN: T092 | Late fixes are recorded as T093 and T094. Full verification repeats as the last open task. |

**Gate result**: the design passes `v5.1.0`. Implementation is OPEN until T081–T084, T091,
T092, T095, and T096 are done. Complexity Tracking is empty.

*Post-Design Re-Check (after Phase 1)*: **PASS**. The data model adds settings fields and Undo
cases only. Contracts add no XPC selector, entitlement, or
`NSSecureCoding` class; existing JSON replies may gain optional fields (T072, T088). The ruleset change
(R4) is an operational step that needs the user's approval and is not a code bypass.

## Project Structure

### Documentation (this feature)

```text
specs/018-gestures-and-view-locks/
├── spec.md
├── plan.md              # this file
├── research.md          # Phase 0
├── data-model.md        # Phase 1
├── quickstart.md        # Phase 1
├── contracts/
│   └── input-selection-contracts.md
├── checklists/requirements.md
└── tasks.md             # /speckit-tasks (not created here)
```

### Source Code (repository root)

```text
Package.swift                                   # ① tools 6.2, .macOS(.v26)
packaging/
├── macos/Info.plist.in                         # ① LSMinimumSystemVersion 26.0
├── macos/DecoderService.Info.plist.in          # ① 26.0
├── release-notes.md.in                         # ① macOS 26+, 15 excluded, last-15 pointer
└── verify/
    ├── assert-macos-bundle.sh                  # ① expect 26.0
    ├── render-release-notes.py                 # ① drop macos-15 record
    ├── verify-repo-governance.py               # ① forbid macos-15 runners / min-OS 15
    └── test_verify_repo_governance.py          # ① tests for the above
.github/workflows/{ci,release,dependency-audit}.yml   # ① macos-26 only (release: pass IMAGEVIEWER_VERSION first)
README*.md, CHANGELOG*.md, docs/{CAPABILITIES,FIRST_LAUNCH,ROADMAP}*.md   # ① ko/en parity

Sources/ImageViewerCore/
├── Input/                                      # ② new
│   ├── PointerPressClassifier.swift            # hold vs click vs drag (300 ms, drag threshold)
│   ├── RightDragGestureRecognizer.swift        # 40 pt dominant-axis gestures → GalleryCommand
│   ├── WheelInputRouter.swift                  # mode, ⌥ inversion, sensitivity → debouncer/zoom
│   └── EdgeClickZone.swift                     # 15% edge hit test at fit
├── Domain/
│   ├── ViewLockPolicy.swift                    # ② lock state → next transform, clamp
│   ├── BrowserSelection.swift                  # ② toggle/range/all/clear, anchor
│   ├── SelectionInfoSummary.swift              # ② count/size/kinds, folder calc state
│   ├── GroupIntoFolderPlan.swift               # ② validation + unique name
│   └── FileOrganizationModels.swift            # ② UndoableActionRecord: 4 new cases
├── Navigation/ShortcutGate.swift               # ② goUpKey, historyBackKey, gesture/edge gating, new-folder prompt
└── Persistence/SettingsStore.swift             # ② 10 new fields + normalization

Sources/ImageViewerMacApp/
├── Rendering/ImageCanvasView.swift             # ② right-mouse overrides, hold timer, routing
├── App/ImageViewerApp.swift                    # ② lock menu items, W/S, lock indicator, routing via ViewLockPolicy
├── App/SelectionController.swift               # ② new: selection, batch actions, Show Info
├── App/ViewLockController.swift                # ② new: locks, hold-to-zoom, lock indicator
├── App/CanvasInputSupport.swift                # ② new: gesture hints, wheel zoom, canvas menu
├── App/BrowserCardContextMenu.swift            # ② new
├── App/GalleryBrowserModel.swift               # ② clears the selection on sort changes
├── App/ThumbnailBrowserView.swift / BrowserCardView.swift  # ② ⌘/Shift click, selected styling, context menu
├── App/SelectionInfoPopover.swift              # ② new
├── App/NewFolderPromptOverlay.swift            # ② new (name prompt, text-focus gate)
├── App/GallerySettingsSection.swift            # ② mouse & lock settings UI
├── Platform/FileOrganizationService.swift      # ② createFolder, trashFolderIfEmpty (never removeItem), group executor
├── Platform/BatchOperationRunner.swift         # ② progress after 1 s, cancel with full rollback, partial Undo
├── App/BatchProgressOverlay.swift              # ② progress/cancel overlay
├── Platform/FolderSizeCalculator.swift         # ② cancellable recursive sum
└── Resources/{ko,en}.lproj/Localizable.strings # ② strings

Tests/
├── ImageViewerCoreTests/                       # ② classifier, recognizer, router, edge, lock, selection, plan, gate, settings
└── ImageViewerMacAppTests/                     # ② group/undo on temp dirs, folder size, popover/overlay bounds,
                                                #   SelectionPerfTests (ShowInfo 1k, group 500, 10k scale)
```

**Structure Decision**: Keep the existing three-target layout (`ImageViewerCore`,
`ImageViewerMacApp`, `ImageViewerDecoderService`). Add one Core subfolder, `Input/`, for pointer
classifiers. Phase ① touches only build, packaging, CI, and docs. Phase ② touches Core and app
code.

## Delivery & Operational Sequence

1. **PR ① (US1)**: baseline change plus the `release.yml` tag-version fix (R5). PR ⓪ and the
   final `macOS 15` release were dropped (FR-000 revised, 2026-12-22). The user approved the
   ruleset update (R4) on 2026-12-22; it is applied while PR ①'s CI runs, then PR ① merges.
2. **PR ② (US2–US4)**: interactions, verified on `macos-26` only.
3. **Release** `v2.0.0-alpha.1` (`macOS 26`): only after a separate user approval for the tag and
   for publishing the draft.

## Complexity Tracking

No constitution violations.
