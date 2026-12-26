# Tasks: Two-Page Spread View

**Input**: Design documents from `/specs/020-two-page-spread-view/`
**Prerequisites**: [plan.md](./plan.md), [spec.md](./spec.md), [research.md](./research.md), [data-model.md](./data-model.md), [contracts/spread-layout-contract.md](./contracts/spread-layout-contract.md), [quickstart.md](./quickstart.md)

**Tests**: Required per Constitution Principle III (Classical TDD — NON-NEGOTIABLE). Write failing tests FIRST and observe failure before implementing production code.

**Organization**: Tasks are grouped by user story (`US1`–`US4`) in priority order so each story can be built and verified independently.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies on incomplete tasks)
- **[Story]**: User story label (`[US1]`, `[US2]`, `[US3]`, `[US4]`)
- Every task includes exact repository-relative file paths and explicit `data-model.md` citations for constrained fields

---

## Phase 1: Setup (Shared Infrastructure)

**Purpose**: Prepare localization baselines and verify clean test baseline on branch `020-two-page-spread-view`.

- [X] T001 Verify existing baseline tests pass before edits by running `swift test --filter MenuShortcutUniquenessTests && swift test --filter LocalizationParityTests` in repository root

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Core pure Swift 6 domain types, settings defaults, and per-window/tab session options required by all user stories.

**⚠️ CRITICAL**: Complete Phase 2 before starting User Story implementation.

### Tests for Foundational Phase (Write FIRST, verify FAIL)

- [X] T002 [P] Add unit tests for `AppSettings` round-trip persistence, legacy JSON fallback defaults, and `SessionViewOptions` overlay/adopt isolation for `pageLayoutMode`, `readingDirection`, and `spreadPairingOffset` in `Tests/ImageViewerCoreTests/Persistence/SpreadSettingsTests.swift`

### Implementation for Foundational Phase

- [X] T003 Create core spread domain enums (`PageLayoutMode`, `ReadingDirection`, `SpreadPairingOffset`), `SpreadConfiguration` (`autoWideAspectThreshold`, `wideMergedAspectMultiplier`), `SpreadItemDescriptor`, and `PageSpread` in `Sources/ImageViewerCore/Domain/PageSpread.swift` per [data-model.md](./data-model.md) (`PageLayoutMode.single|twoPage|autoWhenWide`, `ReadingDirection.leftToRight|rightToLeft`, `SpreadPairingOffset.oddEven|shiftedEvenOdd`, `SpreadConfiguration.autoWideAspectThreshold`, `SpreadConfiguration.wideMergedAspectMultiplier`, `SpreadItemDescriptor.index`, `SpreadItemDescriptor.mediaKind`, `SpreadItemDescriptor.frameCount`, `SpreadItemDescriptor.pixelWidth`, `SpreadItemDescriptor.pixelHeight`, `SpreadItemDescriptor.exifOrientation`, `PageSpread.solo|pair`)
- [X] T004 Extend `AppSettings` with backward-compatible `decodeIfPresent ?? default` fields in `Sources/ImageViewerCore/Persistence/SettingsStore.swift` per [data-model.md](./data-model.md) (`AppSettings.pageLayoutMode`, `AppSettings.readingDirection`, `AppSettings.spreadPairingOffset`)
- [X] T005 Extend `SessionViewOptions` (`init(defaults:)`, `overlay(on:)`, `adopt(changesFrom:to:)`) with per-window/tab spread fields in `Sources/ImageViewerCore/Session/SessionViewOptions.swift` per [data-model.md](./data-model.md) (`SessionViewOptions.pageLayoutMode`, `SessionViewOptions.readingDirection`, `SessionViewOptions.spreadPairingOffset`)
- [X] T006 Verify foundational tests pass by running `swift test --filter SpreadSettingsTests`

**Checkpoint**: Pure domain types, `AppSettings` JSON persistence, and `SessionViewOptions` are ready and green.

---

## Phase 3: User Story 1 - View Two Pages Side-by-Side Across All Four Combinations (Priority: P1) 🎯 MVP

**Goal**: Deliver all four Reading Direction (`LTR`/`RTL`) × Pairing Offset (`Odd+Even`/`Shifted Even+Odd`) combinations side-by-side on the canvas with concurrent generation-checked decoding and accurate spread indicator text.

**Independent Test**: Open a folder/archive of 6+ numbered portrait images on a wide viewport, toggle through all 4 combinations, and confirm left/right slot order matches `[1|2]`, `[1] → [2|3]`, `[2|1]`, and `[1] → [3|2]` with anchor page preserved.

### Tests for User Story 1 (Write FIRST, verify FAIL)

- [X] T007 [P] [US1] Write failing unit tests for all 4 combinations (odd/even counts, 1-item folder, cover-first offset `1`, direction toggle keeping anchor visible, pairing offset toggle keeping anchor visible, `displayLabel`, `voiceOverLabel`) in `Tests/ImageViewerCoreTests/Domain/SpreadPlannerTests.swift`
- [X] T008 [P] [US1] Write failing integration/state tests for dual-page spread state, concurrent decode generation race rejection (stale completion discarded), and cached direction/offset swap in `Tests/ImageViewerMacAppTests/SpreadFlowTests.swift`

### Implementation for User Story 1

- [X] T009 [US1] Implement `SpreadPlanner.buildSpreads`, `SpreadPlanner.resolveSpread`, `SpreadPlanner.displayLabel`, and `SpreadPlanner.voiceOverLabel` (contract C1 in [spread-layout-contract.md](./contracts/spread-layout-contract.md)) in `Sources/ImageViewerCore/Domain/PageSpread.swift`
- [X] T010 [US1] Create `SpreadCanvasView` composing two `ImageCanvasView` surfaces side-by-side (`HStack(spacing: 0)`) at matched proportional height with shared fit/zoom/pan/rotation transform and combined-rect input forwarding in `Sources/ImageViewerMacApp/Rendering/SpreadCanvasView.swift`
- [X] T011 [US1] Add `secondaryImage`/`secondarySurface`/`secondaryEntryID`, `activeSpread`, concurrent generation-checked partner decode using existing `IsolatedDecoderClient` and `LRUDecodedCache` (`<= 8` entries), and `SpreadCanvasView` routing (keeping existing `ImageCanvasView` unchanged for solo spreads) in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`
- [X] T012 [US1] Update active page counter / status label to display `SpreadPlanner.displayLabel` (e.g., `1–2 / 10` LTR, `2–1 / 10` RTL, `1 / 10` solo) in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`
- [X] T013 [US1] Verify US1 tests pass by running `swift test --filter SpreadPlannerTests && swift test --filter SpreadFlowTests`

**Checkpoint**: User Story 1 MVP is fully functional and independently verifiable across all 4 spread combinations.

---

## Phase 4: User Story 2 - Navigate Spreads Intuitively by Reading Direction (Priority: P2)

**Goal**: Make spread navigation move cleanly without skipping or repeating pages, reverse horizontal inputs (`←`/`→`, outer edge clicks, horizontal scroll wheel) in RTL, keep vertical inputs (`↑`/`↓` at fit zoom, vertical scroll wheel) direction-independent, and provide one-action `Shift Page Pairing`.

**Independent Test**: On a 7-page sequence across all 4 cases, step forward/backward verifying every spread is visited exactly once per direction; confirm RTL flips horizontal inputs while `↑`/`↓` (fit zoom) and vertical wheel remain consistent; confirm `⌥⌘P` shifts pairing by 1 keeping anchor visible.

### Tests for User Story 2 (Write FIRST, verify FAIL)

- [X] T014 [P] [US2] Write failing unit tests for `SpreadPlanner.nextAnchor` and `SpreadPlanner.previousAnchor` exact-inverse round-trips across all 4 cases and boundary `nil` returns in `Tests/ImageViewerCoreTests/Domain/SpreadPlannerTests.swift`
- [X] T015 [P] [US2] Write failing unit tests for RTL vs LTR outer-edge click inversion (default parameter backward compatibility) in `Tests/ImageViewerCoreTests/Input/EdgeClickZoneSpreadTests.swift`
- [X] T016 [P] [US2] Write failing unit tests for consistent vertical wheel (`down=next`, `up=previous`) and direction-aware horizontal wheel routing (LTR vs RTL) in `Tests/ImageViewerCoreTests/Input/WheelInputSpreadTests.swift`

### Implementation for User Story 2

- [X] T017 [US2] Implement `SpreadPlanner.nextAnchor` and `SpreadPlanner.previousAnchor` (contract C1) in `Sources/ImageViewerCore/Domain/PageSpread.swift`
- [X] T018 [P] [US2] Add `readingDirection: ReadingDirection = .leftToRight` handling to `EdgeClickZone.action(...)` (contract C2) in `Sources/ImageViewerCore/Input/EdgeClickZone.swift`
- [X] T019 [P] [US2] Add `WheelInputRouter.routeHorizontal(deltaX:readingDirection:...)` helper (contract C2) in `Sources/ImageViewerCore/Input/WheelInputRouter.swift`
- [X] T020 [US2] Wire spread-aware navigation (`navigateHorizontal`, `navigateVertical`, `runEdgeClick`, wheel handler, `shiftPagePairing` toggling `SpreadPairingOffset` per [data-model.md](./data-model.md)) and sibling-container boundary preservation in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`
- [X] T021 [US2] Wire `↑`/`↓` plain arrow keys (fit-zoom vertical spread navigation vs zoomed vertical pan), direction-aware `←`/`→`, and `⌥⌘P` (`Shift Page Pairing`) in `Sources/ImageViewerMacApp/App/ViewerCommands.swift` and `Sources/ImageViewerMacApp/Rendering/SpreadCanvasView.swift`
- [X] T022 [US2] Verify US2 tests pass by running `swift test --filter SpreadPlannerTests && swift test --filter EdgeClickZoneSpreadTests && swift test --filter WheelInputSpreadTests && swift test --filter MenuShortcutUniquenessTests`

**Checkpoint**: Full directional navigation, wheel/edge-click parity, and `Shift Page Pairing` work across all 4 cases.

---

## Phase 5: User Story 3 - Automatic Wide-Viewport Activation and Wide-Image Safety (Priority: P2)

**Goal**: Automatically activate 2-page mode when `viewportWidth / viewportHeight >= 1.2` in `Auto When Wide` mode, display wide merged double-page scans solo and resume pairing immediately after, and display videos and animated multi-frame images (`frameCount > 1`) solo.

**Independent Test**: Resize across the `1.2` ratio threshold in `Auto When Wide` mode keeping anchor visible; step across a mixed sequence containing portrait pages, a wide landscape spread, a video, and an animated GIF; verify solo display and resumed pairing after the wide image.

### Tests for User Story 3 (Write FIRST, verify FAIL)

- [X] T023 [P] [US3] Write failing unit tests for `isViewportWide` boundary values (`1.19`, `1.20`, `1.5`, zero/non-finite height), merged double-page spread detection with EXIF + `quarterTurns` rotation (including no-known-portrait-baseline fallback, near-square single-page non-false-positive, and `>= 1.35×` median portrait baseline), resume-after-solo pairing, video solo, and animated image (`frameCount > 1`) solo in `Tests/ImageViewerCoreTests/Domain/SpreadPlannerTests.swift`

### Implementation for User Story 3

- [X] T024 [US3] Implement `SpreadPlanner.isViewportWide` (`autoWideAspectThreshold == 1.2`) and `SpreadPlanner.isWideMergedSpread` (median portrait baseline × `1.35` with unknown-dimension safety) and wire solo-required checks (`mediaKind != .image`, `frameCount > 1`, wide merged spread) into `buildSpreads` in `Sources/ImageViewerCore/Domain/PageSpread.swift`
- [X] T025 [US3] Track live canvas viewport size on `MacViewerModel` (`GeometryReader`), pass known item dimensions/frame counts/EXIF orientations into `SpreadItemDescriptor`, and preserve anchor page across resize transitions without blank frames in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`
- [X] T026 [US3] Verify US3 tests pass by running `swift test --filter SpreadPlannerTests && swift test --filter SpreadFlowTests`

**Checkpoint**: `Auto When Wide` resizing, merged spread solo + resume pairing, video solo, and animated GIF solo all pass cleanly.

---

## Phase 6: User Story 4 - Controls, Persistence, Localization, and Accessibility (Priority: P3)

**Goal**: Expose discoverable menu/Settings controls, independent per-tab/window behavior, complete synchronized `ko`/`en` localization, VoiceOver spread announcements, and automated `NSHostingView` layout-bounds verification.

**Independent Test**: Change spread options in Tab A while Tab B stays single-page; verify Settings section renders without clipping in both `ko` and `en`; verify `LocalizationParityTests` and VoiceOver labels pass.

### Tests for User Story 4 (Write FIRST, verify FAIL)

- [X] T027 [P] [US4] Write failing `NSHostingView` layout-bounds tests (`layoutSubtreeIfNeeded()` + `fittingSize`) for `SpreadSettingsSection` in both `ko` and `en` in `Tests/ImageViewerMacAppTests/SpreadSettingsLayoutTests.swift`
- [X] T028 [P] [US4] Add tab-isolation and `AppSettings` default restoration tests for spread options in `Tests/ImageViewerMacAppTests/SpreadFlowTests.swift`

### Implementation for User Story 4

- [X] T029 [P] [US4] Add synchronized English spread labels, menu titles, tooltips, and VoiceOver format strings in `Sources/ImageViewerMacApp/Resources/en.lproj/Localizable.strings`
- [X] T030 [P] [US4] Add synchronized Korean spread labels, menu titles, tooltips, and VoiceOver format strings in `Sources/ImageViewerMacApp/Resources/ko.lproj/Localizable.strings`
- [X] T031 [US4] Add `View → Page Spread` submenu (`PageLayoutMode`, `ReadingDirection`, `SpreadPairingOffset`, `Shift Page Pairing`) in `Sources/ImageViewerMacApp/App/ViewerCommands.swift`
- [X] T032 [US4] Add `SpreadSettingsSection` using `AppSettingsHub` bindings and `.fixedSize(horizontal: false, vertical: true)` in `Sources/ImageViewerMacApp/App/GallerySettingsSection.swift` and wire it into the Settings view in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`
- [X] T033 [US4] Emit VoiceOver spread change announcements via `AccessibilityAnnouncer` when spread page numbers or layout/direction/offset change in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`
- [X] T034 [US4] Verify US4 tests pass by running `swift test --filter SpreadSettingsLayoutTests && swift test --filter SpreadFlowTests && swift test --filter LocalizationParityTests && swift test --filter MenuShortcutUniquenessTests`

**Checkpoint**: Controls, persistence, tab isolation, localization (`ko`/`en`), VoiceOver, and layout bounds are all green.

---

## Phase 7: Polish & Cross-Cutting Concerns

**Purpose**: Full verification suite, isolated sanitizer runs, and packaged-app checklist per Constitution Principles III & VI.

- [X] T035 Run full test suite (`swift test`) and isolated sanitizer checks (`swift test --sanitize=thread --scratch-path .build-tsan && swift test --sanitize=address --scratch-path .build-asan`) after final code edit
- [ ] T036 Run [quickstart.md](./quickstart.md) verification steps (disposable fixtures: 4 combinations, `←`/`→`/`↑`/`↓`/edge/wheel navigation, `⌥⌘P`, `Auto When Wide` resize, wide image & GIF solo, tab isolation, `ko`/`en` switch) and disclose any unverified packaged-app/hardware checks in the final report

---

## Dependencies & Execution Order

### Phase Dependencies

- **Phase 1 (Setup)**: Starts immediately.
- **Phase 2 (Foundational)**: Depends on Phase 1 — **blocks all user stories**.
- **Phase 3 (US1 — P1 🎯 MVP)**: Depends on Phase 2.
- **Phase 4 (US2 — P2)**: Depends on Phase 3 (`SpreadPlanner`, `SpreadCanvasView`, `ImageViewerApp` spread state).
- **Phase 5 (US3 — P2)**: Depends on Phase 3 (`SpreadPlanner` and `ImageViewerApp` spread state); can proceed independently of US2 if desired.
- **Phase 6 (US4 — P3)**: Depends on Phases 3–5 for complete menu/settings wiring (`ko`/`en` strings T029–T030 can be written in parallel).
- **Phase 7 (Polish)**: Depends on all desired phases completing.

### Parallel Opportunities

- Phase 2: `T002` before `T003`–`T005`; `T003`, `T004`, `T005` touch separate files.
- Phase 3: `T007` and `T008` in parallel (separate test files).
- Phase 4: `T014`, `T015`, `T016` in parallel; `T018` and `T019` in parallel (`EdgeClickZone.swift` vs `WheelInputRouter.swift`).
- Phase 6: `T027`, `T028`, `T029`, `T030` all touch separate files and can run in parallel.

---

## Implementation Strategy

1. **MVP First (Phases 1 → 2 → 3)**: Deliver working side-by-side viewing for all 4 combinations with concurrent generation-checked decoding and spread indicator label. Stop and verify US1 tests pass.
2. **Navigation & Adaptation (Phases 4 → 5)**: Add RTL-aware horizontal navigation, direction-independent vertical fit-zoom navigation, `Shift Page Pairing` (`⌥⌘P`), `Auto When Wide` (`>= 1.2`), and solo rules for merged spreads/videos/GIFs.
3. **Polish & UX (Phases 6 → 7)**: Add Settings section, View submenu, `ko`/`en` parity, VoiceOver announcements, layout-bounds tests, full test suite, and isolated TSan/ASan verification.

## Phase 8: Convergence

- [X] T037 Connect scroll-wheel handling (`deltaY` consistent vertical navigation + `deltaX` direction-aware routing via `WheelInputRouter.routeHorizontal`) inside `Sources/ImageViewerMacApp/Rendering/SpreadCanvasView.swift` (reusing the `CanvasHostNSView.scrollWheel` AppKit event pattern from `ImageCanvasView.swift`) and `Sources/ImageViewerMacApp/Rendering/ImageCanvasView.swift` so `onWheelNavigate` and horizontal wheel navigation work in both paired and solo views per FR-008 (partial)
- [X] T038 Re-check `activeSpread?.partner(of:)` immediately after storing `knownSpreadMetadata[partnerID]` in `Sources/ImageViewerMacApp/App/SpreadViewController.swift` and clear `secondaryImage`/`secondarySurface`/`secondaryEntryID` if newly decoded partner metadata (`frameCount > 1` or wide merged spread) forces solo display per FR-009 (partial)
- [X] T039 Pass the active `readingDirection` from `ImageViewerApp.swift` into `ImageCanvasView` / `CanvasMouseOptions` so `EdgeClickZone.action(...)` at `Sources/ImageViewerMacApp/Rendering/ImageCanvasView.swift` reverses outer-edge clicks on solo pages (cover, trailing page, wide spread) when RTL is active per FR-008 (partial)
- [X] T040 Add an explicit stale-generation partner-decode rejection test verifying out-of-order `generationID` completions never overwrite `secondarySurface` in `Tests/ImageViewerMacAppTests/SpreadFlowTests.swift` per FR-011 / SC-005 (partial)
- [ ] T041 Run isolated sanitizer checks (`swift test --sanitize=thread --scratch-path .build-tsan --filter "Spread"` and `swift test --sanitize=address --scratch-path .build-asan --filter "Spread"`) in an environment with writable Swift module cache and complete the packaged-app disposable-fixture walkthrough in `specs/020-two-page-spread-view/quickstart.md` (consolidates verification remaining from `T035` and `T036`) per Constitution III / Constitution VI (partial)
