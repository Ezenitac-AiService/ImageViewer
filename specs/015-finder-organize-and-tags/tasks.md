---

description: "Actionable TDD-ordered task list for 015-finder-organize-and-tags"
---

# Tasks: Finder Integration, File Organization & Color Tags (`015-finder-organize-and-tags`)

**Input**: Design documents from `specs/015-finder-organize-and-tags/`

**Prerequisites**: `plan.md`, `spec.md`, `research.md`, `data-model.md`, `contracts/finder-organize-contracts.md`, `quickstart.md`, Constitution `v4.4.0`

**Tests**: **MANDATORY** per Constitution Principle III (Red-Green-Refactor TDD).

---

## Phase 1: Foundational Core Models & Security Validators (TDD)

**Purpose**: Pure Swift 6 domain models, validation logic, and contract protocols used across all user stories.

### Tests (Red — Write First)

- [X] T001 [P] Write unit and negative security tests for `FinderColorTag` exact macOS ko/en alias mapping (`빨간색`..`회색`, `Gray`/`Grey`, `F1`) & custom tag preservation (`Q7: A`), `TagFilterState` OR matching (`Q5: A`), `RenameFilenameValidator` extension preservation (`Q6: A`) / APFS case-only rename (`F4`) / traversal / collision rejection, and `UndoableActionRecord` (`Q4: A`) in `Tests/ImageViewerCoreTests/Domain/FileOrganizationModelsTests.swift`

### Implementation (Green)

- [X] T002 Create `FinderColorTag` (`data-model.md`: `FinderColorTag.red`–`gray`, `F1`), `TagFilterState` (`data-model.md`: `TagFilterState.selectedColors`, `TagFilterState.includeUntagged`), `RenameFilenameValidator` (`F4`), `FileOrganizationError` (including `crossVolumeMoveUnsupported`, `F2`), and `UndoableActionRecord` (`data-model.md`: `.trash`, `.rename`, `.move`) in `Sources/ImageViewerCore/Domain/FileOrganizationModels.swift` (depends on T001)

**Checkpoint**: Core domain tests pass independently with zero AppKit/disk coupling.

---

## Phase 2: User Story 1 — Reveal in Finder & Clipboard Actions (Priority: P1) 🎯 MVP

**Goal**: Provide read-only Reveal in Finder, Copy File, and Copy Image actions (supporting parent archive reveal & Copy Image in `.zip`/`.cbz` mode per `Q3: A`).

**Independent Test**: Invoke Reveal in Finder, Copy File, and Copy Image on a local file and inside an archive session using protocol-backed test adapters.

### Tests (Red — Write First)

- [X] T003 [P] [US1] Write flow tests for Reveal in Finder (file & parent archive URL), Copy File, Copy Image, and archive read-only guards (`Q3: A`) in `Tests/ImageViewerMacAppTests/FileOrganizationFlowTests.swift`

### Implementation (Green)

- [X] T004 [US1] Implement narrow protocols (`FileOrganizing`, `FinderTagging`, `ClipboardAndFinderPresenting` per `contracts/finder-organize-contracts.md`) and production AppKit/Foundation implementations (`SystemFileOrganizer` with same-volume `volumeIdentifierKey` check `F2` & two-step UUID case-only rename `R2` with rollback on step-2 failure `A1`, `SystemFinderTagOperator` passing `[]` to clear tags `R3`, and `SystemClipboardAndFinderPresenter` with `clearContents()` + PNG `NSPasteboardItem` `R1` & `startAccessingSecurityScopedResource()` cleanup `F3`) in `Sources/ImageViewerMacApp/Platform/FileOrganizationService.swift`
- [X] T005 [US1] Add `revealCurrentInFinder()`, `copyCurrentFile()`, and `copyCurrentImage()` methods to `MacViewerModel` and wire `File`/`Edit` menu actions in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` (depends on T004)

**Checkpoint**: User Story 1 works read-only without mutating files on disk.

---

## Phase 3: User Story 2 — Explicit Rename, Move, Copy & Unified Undo (Priority: P1)

**Goal**: Enable safe, user-initiated Rename (extension preserved, `Q6: A`), Move to Folder, Copy to Folder, and unified single-slot `⌘Z` Undo across Trash, Rename, and Move (`Q4: A`).

**Independent Test**: Rename/move/copy regular files in a temp directory; verify collision failure, symlink/traversal rejection, archive read-only rejection, and single-slot `⌘Z` Undo restoring the last action.

### Tests (Red — Write First)

- [X] T006 [US2] Extend `Tests/ImageViewerMacAppTests/FileOrganizationFlowTests.swift` with Rename (extension preservation), Move/Copy collision fail-closed, archive read-only rejection, and unified single-slot `⌘Z` Undo tests covering Trash + Rename + Move (`Q4: A`)

### Implementation (Green)

- [X] T007 [US2] Create CLT-compatible in-window `ZStack` `RenameOverlay` (using `@Published` input on `MacViewerModel`, zero `@State`) in `Sources/ImageViewerMacApp/App/RenameOverlay.swift`
- [X] T008 [US2] Replace `lastTrashedRecord` with unified `lastUndoableAction: UndoableActionRecord?` (`Q4: A`), cancel in-flight `decodeTask` and purge stale thumbnail cache before Rename/Move (`A2`), retain destination folder security scope while `.move` occupies the Undo slot (`A3`), and wire `requestRename()`, `confirmRename()`, `moveCurrentToFolder()`, `copyCurrentToFolder()`, and `undoLastAction()` into `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` (depends on T002, T004, T007)

**Checkpoint**: User Stories 1 and 2 pass independently with safe single-slot `⌘Z` Undo.

---

## Phase 4: User Story 3 — Finder Color Tagging & OR Filter (Priority: P2)

**Goal**: Apply/remove 7 standard macOS Finder color tags while preserving unrelated custom tags (`Q7: A`), and filter folder listings using OR semantics (`Q5: A`).

**Independent Test**: Toggle color tags on files with existing custom tags, verify custom tags persist untouched, and verify OR filtering across sidebar, thumbnail strip, and browser views.

### Tests (Red — Write First)

- [X] T009 [US3] Extend `Tests/ImageViewerMacAppTests/FileOrganizationFlowTests.swift` with Finder tag toggle (preserving custom tags, `Q7: A`, exact Korean names `F1`), OR filter matching (`Q5: A`), `ContinuousClock` `1,000`-entry OR filtering `<= 100 ms` assertion (`SC-003`, `F5`), and `NSHostingView` layout-bounds check verifying zero clipping

### Implementation (Green)

- [X] T010 [US3] Add `entryTags`, `tagFilter`, `toggleColorTag(_:)`, `toggleTagFilter(_:)`, `clearTagFilter()`, and filtered entry projection across sidebar/thumbnail strip/browser in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` (depends on T002, T004)
- [X] T011 [P] [US3] Add synchronized `ko`/`en` strings for Reveal, Copy File/Image, Rename, Move, Copy to Folder, 7 Finder tag names, filter controls, and error messages in `Sources/ImageViewerMacApp/Resources/ko.lproj/Localizable.strings` and `Sources/ImageViewerMacApp/Resources/en.lproj/Localizable.strings`

**Checkpoint**: All 3 user stories work independently with 100% `ko`/`en` localization parity.

---

## Phase 5: Verification, Governance & Docs

- [X] T012 Run `swift test`, isolated `--scratch-path .build-tsan --sanitize=thread`, and `--scratch-path .build-asan --sanitize=address` (`SC-001`–`SC-005`)
- [X] T013 Run `packaging/macos/package-macos.sh`, `packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app`, `launch-check.sh`, `e2e-acceptance-check.py`, `test_verify_repo_governance.py`, and `verify-repo-governance.py`
- [X] T014 Update `docs/CAPABILITIES.md` and `docs/CAPABILITIES.en.md` to record Finder Reveal/Copy, Rename/Move/Copy, and 7-color Finder Tagging & OR filter (`Core`)

---

## Dependencies & Execution Order

- **Phase 1 (Foundational)**: T001 → T002 (blocks US1–US3)
- **Phase 2 (US1 — MVP)**: T003 → T004 → T005
- **Phase 3 (US2)**: T006 → T007 → T008 (depends on Phase 1 & T004)
- **Phase 4 (US3)**: T009 → T010, T011 [P] (depends on Phase 1 & T004)
- **Phase 5 (Polish & Verify)**: T012 → T013 → T014

### Parallel Opportunities
- `T001` and `T003` can run independently during initial test authoring.
- `T011` (`Localizable.strings`) can run in parallel with `T010`.

### Implementation Strategy (MVP First)
- Deliver **Phase 1 + Phase 2 (US1)** first as a read-only zero-risk MVP, then add **Phase 3 (US2)** disk organization + unified Undo, then **Phase 4 (US3)** Finder color tags & OR filtering, followed by full verification (**Phase 5**).

---

## Phase 6: Convergence

- [X] T015 [US3] Wire `model.filteredEntries` into `Sources/ImageViewerMacApp/App/ThumbnailStripView.swift` so active OR tag filtering hides non-matching entries in the bottom thumbnail strip per FR-002, US3/AC2 (partial)
- [X] T016 [US3] Wire `model.filteredEntries.map(\.entry)` into grid and waterfall branches in `Sources/ImageViewerMacApp/App/ThumbnailBrowserView.swift` so active OR tag filtering updates the browser view per FR-002, US3/AC2 (partial)
- [X] T017 [US3] Display active entry's Finder color tag indicators in `InfoHUDView` (`Sources/ImageViewerMacApp/App/ImageViewerApp.swift`) and add test assertion per US3/AC1 (partial)
