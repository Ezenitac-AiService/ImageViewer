# Tasks: Independent Windows, Tabs, Always on Top & On-Device Text/QR Recognition

**Input**: Design documents from `specs/019-tabs-and-vision-tools/`

**Prerequisites**: [plan.md](./plan.md), [spec.md](./spec.md), [research.md](./research.md) (R1–R15), [data-model.md](./data-model.md), [contracts/session-recognition-contracts.md](./contracts/session-recognition-contracts.md) (C1–C10), [quickstart.md](./quickstart.md)

**Tests**: REQUIRED (Constitution III). Every test task is written first and MUST fail for the expected reason before its implementation task starts.

**Organization**: Tasks are grouped by user story. The stories ship in three pull requests (spec, Delivery):

| Pull request | Phases | Stories |
|--------------|--------|---------|
| ① Independent windows | 1–3, 9–11 | US1 |
| ② Tabs, restoring, Always on Top | 4–5 | US2, US5 |
| ③ Recognition | 6–8 | US3, US4 |

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependency on an unfinished task)
- **[Story]**: The user story the task belongs to
- "Test support" files are real fixtures and in-memory doubles for system boundaries only, never mocks of owned logic (Constitution IV)

## Path Conventions

- `Sources/ImageViewerCore/` (Core), `Sources/ImageViewerMacApp/` (App), `Sources/ImageViewerDecoderService/` (Helper)
- `Tests/ImageViewerCoreTests/`, `Tests/ImageViewerMacAppTests/`, `Tests/ImageViewerPerfTests/`

---

## Phase 1: Setup

**Purpose**: A known starting point and shared test fixtures

- [X] T001 Run the automated block of `specs/019-tabs-and-vision-tools/quickstart.md` on the unchanged branch and record test counts and any failure in the "Verification log" at the end of `specs/019-tabs-and-vision-tools/tasks.md`
- [X] T002 [P] Add `Tests/ImageViewerMacAppTests/Support/SessionFixtureBuilder.swift`: temporary folders `A` and `B` with equal file names and different pictures, a `.zip`, and a helper that makes several `MacViewerModel`s with one temporary settings file

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Move code without changing behavior, then take app-wide state out of the model

**⚠️ CRITICAL**: No user story can start before this phase is complete

### Move only (no behavior change)

- [X] T003 Move `ImageViewerAppDelegate` out of `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` into `Sources/ImageViewerMacApp/App/ImageViewerAppDelegate.swift`. No other change; all tests pass unchanged
- [X] T004 Move the menu commands out of `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` into `Sources/ImageViewerMacApp/App/ViewerCommands.swift`. No other change; `Tests/ImageViewerMacAppTests/MenuShortcutUniquenessTests.swift` still finds every shortcut (depends on T003)

### Tests first

- [X] T005 [P] Write failing tests in `Tests/ImageViewerCoreTests/Session/SessionViewOptionsTests.swift`: `init(defaults:)` and `overlay(on:)` are inverse for every field of data-model.md §1 `SessionViewOptions`, card size and lock values are clamped as in settings, and no app-wide field is touched
- [X] T006 [P] Write failing tests in `Tests/ImageViewerMacAppTests/AppSettingsHubTests.swift`: an app-wide change reaches every session, a per-tab change stays in its session and becomes the default for a new one, the thumbnail strip mode, HDR display, and filename sort order changed from a session reach every session, the last folder is the one opened most recently in any tab, interleaved changes from two sessions lose nothing, and a failed save keeps the values and reports the error (C1, FR-001a)
- [X] T007 [P] Write failing tests in `Tests/ImageViewerMacAppTests/FolderAccessGrantTests.swift`: access starts once per root, stays while any holder remains, stops exactly once after the last, and a root without scope is safe (R6)

### Implementation

- [X] T008 [P] Implement `Sources/ImageViewerCore/Session/SessionViewOptions.swift` with data-model.md `SessionViewOptions.sortKey`, `SessionViewOptions.sortAscending`, `SessionViewOptions.layoutStyle`, `SessionViewOptions.cardSize`, `SessionViewOptions.locks`, and `SessionViewOptions.isRecursive`. T005 passes
- [X] T009 [P] Implement `Sources/ImageViewerMacApp/Platform/FolderAccessGrant.swift` (data-model.md §1 `FolderAccessGrant`). T007 passes
- [X] T010 Implement `Sources/ImageViewerMacApp/App/AppSettingsHub.swift` as the only writer of settings (data-model.md §1 `AppSettingsHub`). The hub tests of T006 pass (depends on T008)
- [X] T011 Make `MacViewerModel` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` take the hub and its own `SessionViewOptions`; `settings` returns the hub's settings with the options laid over them. Route every write in `ViewLockController.swift`, `GalleryFilterModel.swift`, `GalleryBrowserModel.swift`, and `updateSettings` through the hub, so an automatic "subfolders off" stays in the tab (depends on T010). The session tests of T006 pass, including the last opened folder
- [X] T012 Replace the direct start/stop of folder access in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` and `Sources/ImageViewerMacApp/App/SelectionController.swift` with `FolderAccessGrant`, including the Undo destination (depends on T009, T011)
- [X] T013 Bind `SettingsView` and `Sources/ImageViewerMacApp/App/GallerySettingsSection.swift` to `AppSettingsHub`, so Settings works with no viewer window open. Extend the existing layout-bounds tests in `Tests/ImageViewerMacAppTests/SidebarLayoutBoundsTests.swift` for Settings without a session (depends on T011)
- [X] T014 Run the full test suite. Every existing test passes without a weakened check (FR-024, SC-011); record it in the Verification log of `specs/019-tabs-and-vision-tools/tasks.md` (depends on T004, T012, T013)

**Checkpoint**: One window behaves exactly as before, and the model holds no app-wide state

---

## Phase 3: User Story 1 - Independent Windows (Priority: P1) 🎯 MVP

**Goal**: Each window keeps its own folder, image, zoom, and selection

**Independent Test**: Open two folders from Finder, browse in one window, and confirm that the other does not change

### Tests for User Story 1 (write first, must fail) ⚠️

- [X] T015 [P] [US1] Write failing tests in `Tests/ImageViewerCoreTests/Session/FolderChangeTests.swift` for data-model.md §1 `FolderChange`: removals, renames, additions, the current item staying, following its rename, or moving to its neighbor, equal names in other folders untouched, and detecting a removed root
- [X] T016 [P] [US1] Write failing tests in `Tests/ImageViewerMacAppTests/FileOperationLockTests.swift` for C4: one owner, release only by the owner, and release after success, failure, cancel, and failed rollback. Confirming a single or batch Trash while another session holds the lock moves nothing
- [X] T017 [P] [US1] Write failing tests in `Tests/ImageViewerMacAppTests/SessionIsolationTests.swift` for C1, FR-001, and SC-001: 3 sessions, 100 mixed actions in one (navigate, zoom, rotate, lock, sort, layout, card size, filter, select, history), and every compared value of the other two is equal
- [X] T018 [P] [US1] Write failing tests in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` for C4: two sessions on one folder see Trash, Rename, Move, and Undo of each other; `⌘Z` affects only the front session; other sessions' commands are disabled with a reason during an operation; an injected failure at each item leaves all lists equal to the disk (SC-010). Also: a Trash confirmation whose items changed asks again, for one and for several items; a session whose folder was trashed or moved elsewhere shows the missing-folder state and offers the nearest existing parent, and that view fits in `ko` and `en`
- [X] T019 [P] [US1] Write failing tests in `Tests/ImageViewerMacAppTests/WindowRoutingTests.swift` for C2 and C3 with real windows: front session, Settings or a panel as key window, fullscreen of one window, several folders in one request with the limit of 10 and its notice, several images from one folder, and a location that is already open. Also: one image file starts in single-file mode and its neighbors are not read. Windows cannot be joined as tabs yet, whatever the system "Prefer tabs" setting is
- [X] T020 [P] [US1] Rewrite the two `LastWindowGuard` tests of `Tests/ImageViewerMacAppTests/BatchOperationRunnerFlowTests.swift` as `Tests/ImageViewerMacAppTests/ViewerWindowCloseTests.swift` against the window controller. Keep every assertion, and add: closing the window that owns the operation ends it safely while other windows stay open
- [X] T021 [P] [US1] Write a failing budget test in `Tests/ImageViewerMacAppTests/FolderChangePerfTests.swift`: a change of 10,000 items reaches a second session within `PerfBudget.scaled(1 s)` and never blocks the main actor longer than `PerfBudget.scaled(100 ms)`

### Implementation for User Story 1

- [X] T022 [P] [US1] Implement `Sources/ImageViewerCore/Session/FolderChange.swift` with data-model.md `FolderChange.directories`, `FolderChange.removed`, `FolderChange.renamed`, `FolderChange.added`, `FolderChange.tags`, `FolderChange.changesContainers`, and `FolderChange.origin`. T015 passes
- [X] T023 [P] [US1] Implement `Sources/ImageViewerMacApp/Platform/FileOperationLock.swift` with data-model.md `FileOperationLock.owner`. The lock tests of T016 pass
- [X] T024 [US1] Take the lock in every file-changing command of `Sources/ImageViewerMacApp/App/FileCommandController.swift` and `Sources/ImageViewerMacApp/App/SelectionController.swift` (Trash, Undo, Rename, Move, Copy, group, tags), and show the localized reason in menus, card menus, and the canvas menu (FR-005; depends on T023). Check the lock and the items again when a Trash is confirmed. The Trash confirmation tests of T016 and T018 pass
- [X] T025 [US1] Publish a `FolderChange` after each operation, and apply it in every other session: removals and renames directly, additions through a scan off the main actor. Refresh thumbnails and the sidebar tree. Color tags are passed on as well. Files: `Sources/ImageViewerMacApp/App/SelectionController.swift`, `Sources/ImageViewerMacApp/App/GalleryBrowserModel.swift`. T021 and the list tests of T018 pass (FR-004; depends on T022, T024)
- [X] T026 [US1] Show the missing-folder state with "Open parent folder" when a session's own folder is trashed or moved elsewhere, in `Sources/ImageViewerMacApp/App/GalleryNavigationModel.swift` and `MainViewerView` (data-model.md `MissingLocation.name`, `MissingLocation.path`, and `MissingLocation.nearestParent`; spec Edge Case "Deleted current folder"; depends on T025). The missing-folder tests of T018 pass
- [X] T027 [US1] Implement `Sources/ImageViewerMacApp/App/ViewerWindowController.swift` (data-model.md §2 `ViewerTab`): one window, one model, title without the full path, and `windowShouldClose` that ends the window's own operation safely first. Remove `Sources/ImageViewerMacApp/App/LastWindowGuard.swift`. Turn window tabbing off until T049, because the rules for hidden tabs come with PR ②. T020 passes (R2)
- [X] T028 [US1] Implement `Sources/ImageViewerMacApp/App/FrontSession.swift` (data-model.md §2 `FrontSession`) and make `Sources/ImageViewerMacApp/App/ViewerCommands.swift` act on it, with only Open…, Settings, and Quit available when no window is open (New Tab and Reopen Closed Tab follow in T053) (FR-002; depends on T027)
- [X] T029 [US1] Implement opening in `Sources/ImageViewerMacApp/App/WindowCoordinator.swift`: one new window per requested item, limit of 10 with a notice, images of one folder together, one image file in single-file mode, and no empty window at start (C3, FR-003; depends on T027)
- [X] T030 [US1] Change `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` to a single `Settings` scene, and make `Sources/ImageViewerMacApp/App/ImageViewerAppDelegate.swift` open windows through the coordinator, route keys, mouse buttons, and cursor hiding to the event's window, keep fullscreen state per window, and end the owning session's operation before quitting. T017 and T019 pass (depends on T028, T029)
- [X] T031 [US1] Add a test to `Tests/ImageViewerMacAppTests/IsolatedDecoderClientTests.swift` that records R8: after the helper is lost, a second session shows its file as failed once, does not retry by itself, and works again on the next selection
- [X] T032 [P] [US1] Add the new `ko` and `en` strings with VoiceOver text to `Sources/ImageViewerMacApp/Resources/ko.lproj/Localizable.strings` and `Sources/ImageViewerMacApp/Resources/en.lproj/Localizable.strings`. `LocalizationParityTests` passes (FR-023)

### Finish pull request ①

- [X] T033 [US1] Update `CHANGELOG.md`, `CHANGELOG.en.md`, `docs/ROADMAP.md`, `docs/ROADMAP.en.md`, `docs/CAPABILITIES.md`, and `docs/CAPABILITIES.en.md`: `018` with PR #24–#26 as merged, and independent windows (FR-025)
- [X] T034 [US1] Check steps 1–11 of "PR ①" in `specs/019-tabs-and-vision-tools/quickstart.md` in the packaged app on disposable files. Record results and what was not checked in the Verification log of `specs/019-tabs-and-vision-tools/tasks.md` (depends on T026, T030, T032)
- [X] T035 [US1] After the last edit, run the full automated block of `specs/019-tabs-and-vision-tools/quickstart.md`: tests, TSan, ASan, governance, packaging. No test skipped or weakened. Record it in the Verification log (depends on T031, T033, T034)

**Checkpoint**: PR ① can be merged and released alone after Phases 9, 10, and 11 (T084–T103)

---

## Phase 4: User Story 2 - Tabs (Priority: P2)

**Goal**: Folders and archives in tabs that keep their state, reopen after closing, and optionally return after a restart

**Independent Test**: Open a folder card in a new tab, switch, close one tab, and reopen it with `⌘⇧T`

### Prove the open point first

- [ ] T036 [US2] In a packaged build with window tabbing turned on and a temporary menu item, check that selecting a tab makes its window key, `FrontSession` follows, and `⌘W` closes only the front tab (open point of R2). Record the result in `specs/019-tabs-and-vision-tools/research.md` R2 and remove the temporary changes. If it fails, stop and return to planning

### Tests for User Story 2 (write first, must fail) ⚠️

- [ ] T037 [P] [US2] Write failing tests in `Tests/ImageViewerCoreTests/Session/ClosedTabStackTests.swift`: newest first, the limit, the dropped record releasing its grant, unavailable records reported one by one, and no password in a record (data-model.md §3 `ClosedTabStack`)
- [ ] T038 [P] [US2] Write failing tests in `Tests/ImageViewerCoreTests/Persistence/SavedWindowListTests.swift`: round trip, shared grants, the writer with 41 tabs and with a file that would be too large, and every hostile file of C6
- [ ] T039 [P] [US2] Extend `Tests/ImageViewerCoreTests/Persistence/SettingsStoreTests.swift` with failing tests for the defaults and unknown values of data-model.md `AppSettings.finderOpenTarget` and `AppSettings.restoreWindowsAndTabs`
- [ ] T040 [P] [US2] Write failing tests in `Tests/ImageViewerMacAppTests/TabFlowTests.swift` for C5 with real windows: background tab order, `⌘T`, closing and reopening, an unavailable location, titles, state after 100 rounds over 10 tabs, detaching, and merging (SC-002 state part, SC-004). Also: with the system "Prefer tabs" setting on "Always", joined windows keep their own sessions. Also: a reopened tab and a `⌘T` tab open directly after the current tab and in front, or in a new window when none is open, and closing a window with several tabs records each of them (FR-008)
- [ ] T041 [P] [US2] Write failing tests in `Tests/ImageViewerMacAppTests/TabInputTests.swift`: wheel click, `⌥⌘`-click, card menu, sidebar menu, favorite menu, up to 10 selected cards, no selection change, no tab from turning the wheel, and `⌘`-click and `Shift`-click as in `018` (FR-006). Also: tab commands do nothing while a prompt is open in the front tab, and are available with no window open as in C2
- [ ] T042 [P] [US2] Write failing tests in `Tests/ImageViewerMacAppTests/HiddenTabTests.swift` for FR-011: no player, browsing or loading task, full-size image, or cached thumbnail while hidden; a preview within its limit; video and slideshow resume only if they were running; an unanswered prompt survives, unless its file (rename) or the tab's own folder, archive, or file is gone, or the tab opens another location; a folder changed while hidden is current on return before file commands are enabled. A file renamed or a folder trashed while hidden is followed or reported on return. A Trash confirmation, a New Folder prompt, and an Undo step of a hidden tab never act on another file that got the name of theirs meanwhile (`FileWatch`). A selected file that was trashed or moved while the tab was hidden is not selected on return, even if another file has its name now, and a renamed one stays selected. A change of the subfolder option, filename sort order, or folder preview while hidden reads nothing until the tab returns, and then follows the spec Edge Cases "Subfolder listing" and "Unanswered prompt". A running file operation finishes while its tab is hidden
- [ ] T043 [P] [US2] Write failing tests in `Tests/ImageViewerMacAppTests/WindowRestoreTests.swift` for C6 and SC-004a: 3 windows with 20 tabs return in order, only front tabs load, missing locations are skipped with one notice, turning the setting off empties the file, and a run without a normal quit restores nothing. Also: 41 tabs with the notice for the one not saved, items opened from Finder during restoring, and the first image at most `PerfBudget.scaled(500 ms)` later than without restoring. Also: a restored tab whose folder goes away before it is first shown gives the missing-folder state
- [ ] T044 [P] [US2] Write failing budget tests in `Tests/ImageViewerMacAppTests/TabPerfTests.swift`: a tab switch shows a picture within `PerfBudget.scaled(200 ms)`, and 10 tabs on large images stay within `150 MB` above one tab (SC-002, SC-003). Also: returning to a tab whose folder of 10,000 items changed while it was hidden never blocks the main actor longer than `PerfBudget.scaled(100 ms)`, and neither does the change itself when it reaches the hidden tab with all 10,000 items selected (FR-004, Constitution "Responsiveness at scale")

### Implementation for User Story 2

- [ ] T045 [P] [US2] Implement `Sources/ImageViewerCore/Session/ClosedTabStack.swift` (data-model.md §3 `ClosedTabStack`, `ClosedTabRecord.location`, `ClosedTabRecord.currentItemID`, `ClosedTabRecord.viewMode`, `ClosedTabRecord.grant`, and `ClosedTabRecord.openedAsSingleFile`). T037 passes
- [ ] T046 [P] [US2] Implement `Sources/ImageViewerCore/Persistence/SavedWindowList.swift` with data-model.md `SavedWindowList.version`, `SavedWindowList.omittedCount`, `SavedWindowList.grants`, `SavedWindowList.windows[].frontTab`, and `SavedWindowList.windows[].tabs[]`, including their file limits. T038 passes
- [ ] T047 [P] [US2] Add data-model.md `AppSettings.finderOpenTarget` and `AppSettings.restoreWindowsAndTabs` to `Sources/ImageViewerCore/Persistence/SettingsStore.swift`. T039 passes
- [ ] T048 [US2] Add background and front tabs, `⌘T`, the "+" button, `⌘⇧T`, and closing records to `Sources/ImageViewerMacApp/App/WindowCoordinator.swift` and `Sources/ImageViewerMacApp/App/ViewerWindowController.swift`. T040 passes with window tabbing turned on for tests only (FR-007–FR-010; depends on T036, T045)
- [ ] T049 [US2] Implement the hidden and visible rules of data-model.md §2 `ViewerTab` in `Sources/ImageViewerMacApp/App/ViewerWindowController.swift`, `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`, and `Sources/ImageViewerMacApp/Rendering/ThumbnailCoordinator.swift`. Apply a `FolderChange` to a hidden session as in data-model.md §1 `FolderChange` (`Sources/ImageViewerMacApp/App/SharedFileChanges.swift`), and rescan a changed folder on return, also after an app-wide option that needs a new listing changed. Then turn window tabbing on for the app with one tabbing identifier. T040, T042, and T044 pass (R7; depends on T048)
- [ ] T050 [US2] Add "Open in New Tab", wheel click, and `⌥⌘`-click in `Sources/ImageViewerMacApp/App/ThumbnailBrowserView.swift`, `Sources/ImageViewerMacApp/App/SelectionController.swift`, and `Sources/ImageViewerMacApp/App/GallerySidebarView.swift`. A new tab holds the same `FolderAccessGrant`. The opening tests of T041 pass (depends on T048)
- [ ] T051 [US2] Restore windows and tabs in `Sources/ImageViewerMacApp/App/WindowCoordinator.swift` and `Sources/ImageViewerMacApp/App/ImageViewerAppDelegate.swift`: write on a normal quit, read once, empty the file at once, give skipped and unsaved tabs in one notice, and check every entry with the existing path guard. T043 passes (FR-008a, R9; depends on T046, T047, T049)
- [ ] T052 [US2] Write the routing and layout-bounds tests first and see them fail. Follow the Finder setting when opening, and add both settings to `Sources/ImageViewerMacApp/App/GallerySettingsSection.swift` with layout-bounds tests in `Tests/ImageViewerMacAppTests/SidebarLayoutBoundsTests.swift`. Extend `Tests/ImageViewerMacAppTests/WindowRoutingTests.swift` for the New Tab choice (FR-003; depends on T047, T048)
- [ ] T053 [US2] Add the tab commands to `Sources/ImageViewerMacApp/App/ViewerCommands.swift`, disabled while a prompt is open in the front tab, with `ko` and `en` strings and VoiceOver text in `Sources/ImageViewerMacApp/Resources/`. T041, `MenuShortcutUniquenessTests`, and `LocalizationParityTests` pass (FR-023; depends on T048)

**Checkpoint**: Tabs work. US5 can be added before the pull request is opened

---

## Phase 5: User Story 5 - Always on Top (Priority: P3, ships in PR ②)

**Goal**: Keep one viewer window above other apps

**Independent Test**: Turn the option on, click a window of another app over the viewer, and confirm that the viewer stays visible

### Tests for User Story 5 (write first, must fail) ⚠️

- [ ] T054 [P] [US5] Write failing tests in `Tests/ImageViewerMacAppTests/AlwaysOnTopTests.swift` for C10: per window, the same level for every tab, a tab dragged out keeps the state, and a tab joining a window takes that window's state, for on and off, after fullscreen, and off for new windows

### Implementation for User Story 5

- [ ] T055 [US5] Implement the option in `Sources/ImageViewerMacApp/App/ViewerWindowController.swift` and `Sources/ImageViewerMacApp/App/WindowCoordinator.swift`, with a checked menu item in `Sources/ImageViewerMacApp/App/ViewerCommands.swift` and its strings. T054 passes (FR-022, R14; depends on T053)

### Finish pull request ②

- [ ] T056 [US2] Update `CHANGELOG.md`, `CHANGELOG.en.md`, `docs/ROADMAP.md`, `docs/ROADMAP.en.md`, `docs/CAPABILITIES.md`, and `docs/CAPABILITIES.en.md` for tabs, restoring, and Always on Top (FR-025)
- [ ] T057 [US2] Check steps 1–14 of "PR ②" in `specs/019-tabs-and-vision-tools/quickstart.md` in the packaged app, and record results, measured memory, and what was not checked in the Verification log of `specs/019-tabs-and-vision-tools/tasks.md` (depends on T050, T051, T052, T055)
- [ ] T058 [US2] After the last edit, run the full automated block of `specs/019-tabs-and-vision-tools/quickstart.md` and record it in the Verification log (depends on T056, T057)

**Checkpoint**: PR ② can be merged and released alone

---

## Phase 6: User Story 3 - Copy Text from an Image (Priority: P2)

**Goal**: Select and copy Korean and English text in an image, on this Mac only

**Independent Test**: Run "Recognize Text" on a known image, select part of the text, copy, and paste

### Prove the open point first

- [ ] T059 [US3] Prove in a packaged build that text recognition runs inside the real `DecoderService.xpc` with unchanged entitlements, and measure first and later runs (open point of R12). Record the result in `specs/019-tabs-and-vision-tools/research.md` R12. If it fails, stop and return to planning

### Tests for User Story 3 (write first, must fail) ⚠️

- [ ] T060 [US3] Add `Tests/ImageViewerMacAppTests/Support/RecognitionFixtureBuilder.swift`, which draws Korean, English, mixed, blank, and QR test images at run time, so no binary files are added
- [ ] T061 [P] [US3] Write failing tests in `Tests/ImageViewerCoreTests/Domain/RecognitionModelsTests.swift` for data-model.md §4 `RecognizedTextLine` and `TextSelection`: reading order, selection across lines, copy of everything, limits, and boxes that are not finite or outside `0…1`
- [ ] T062 [P] [US3] Write failing tests in `Tests/ImageViewerMacAppTests/ImageRecognizerTests.swift`: Korean, English, and mixed text without a language choice (FR-013, SC-006), the fixed language order, blank and extreme images, rotated photos, and the size limits of the reply (depends on T060)
- [ ] T063 [P] [US3] Extend `Tests/ImageViewerMacAppTests/IsolatedDecoderClientTests.swift` with failing tests for C7: wrong generation, oversized and broken replies, cancel and timeout without effect on decoding, and a file that changed after it was shown
- [ ] T064 [P] [US3] Write failing tests in `Tests/ImageViewerMacAppTests/RecognitionFlowTests.swift` for C8 and data-model.md §4 `RecognitionState`: progress after `500 ms`, "preparing" after `3 s`, `Esc`, item change, hidden tab, animated image paused, unavailable for videos and in the browser, plain and encrypted archives, `⌘C` routing, and no recognized content in logs or messages
- [ ] T065 [P] [US3] Write failing layout and geometry tests in `Tests/ImageViewerMacAppTests/RecognitionOverlayTests.swift`: boxes stay on their pixels for zoom, pan, and all four rotations, and the overlay fits in `ko` and `en`, and it renders while its marks grow, shrink, and become empty at once (Constitution III)
- [ ] T072 [P] [US3] Write a failing budget test in `Tests/ImageViewerMacAppTests/RecognitionPerfTests.swift`: after one preparing run, a 12-megapixel page finishes within `PerfBudget.scaled(3 s)`, and the main actor is never blocked longer than `PerfBudget.scaled(100 ms)` (SC-005; depends on T060)

### Implementation for User Story 3

- [ ] T066 [P] [US3] Implement `Sources/ImageViewerCore/Domain/RecognitionModels.swift` with data-model.md `RecognizedTextLine.text`, `RecognizedTextLine.box`, `RecognizedTextLine.characterBoxes`, `TextSelection.anchor`, and `TextSelection.focus`, including the limits of §4. T061 passes
- [ ] T067 [US3] Implement text recognition in `Sources/ImageViewerDecoderService/ImageRecognizer.swift`, Korean before English, on the frame decoded from the file handle. T062 passes (FR-013, R10; depends on T059, T066)
- [ ] T068 [US3] Add the text call of C7 to `Sources/ImageViewerCore/IPC/DecoderXPCProtocol.swift`, the helper's service object in `Sources/ImageViewerDecoderService/`, and `Sources/ImageViewerMacApp/IPC/IsolatedDecoderClient.swift`, on its own connection with a `60 s` limit and a check for a changed file. T063 passes (FR-019, FR-021; depends on T067)
- [ ] T069 [US3] Implement `Sources/ImageViewerMacApp/App/RecognitionController.swift` (data-model.md §4 `RecognitionState`). T064 and T072 pass (FR-012, FR-015, FR-020; depends on T068)
- [ ] T070 [US3] Implement `Sources/ImageViewerMacApp/App/RecognitionOverlay.swift`: marks, selection by dragging, `⌘A`, `⌘C`, and text readable by VoiceOver. T065 passes (FR-014, FR-023; depends on T069)
- [ ] T071 [US3] Add "Recognize Text" (`⇧⌘E`) to `Sources/ImageViewerMacApp/App/ViewerCommands.swift` and the canvas menu, with `ko` and `en` strings in `Sources/ImageViewerMacApp/Resources/`. `MenuShortcutUniquenessTests` and `LocalizationParityTests` pass (depends on T070)

**Checkpoint**: Text recognition works without the QR command

---

## Phase 7: User Story 4 - Read QR Codes Safely (Priority: P3, ships in PR ③)

**Goal**: See what a QR code contains and decide what to do with it

**Independent Test**: Read a web-address code, a plain-text code, and an unsafe code, and compare the offered actions

### Tests for User Story 4 (write first, must fail) ⚠️

- [ ] T073 [P] [US4] Write failing tests in `Tests/ImageViewerCoreTests/Domain/CodeActionTests.swift` for every row of C9, look-alike hosts, control and direction characters, and content above the display limit (SC-008)
- [ ] T074 [P] [US4] Extend `Tests/ImageViewerMacAppTests/ImageRecognizerTests.swift` with failing tests for 20 QR images (rotated, small, several codes) and the enlarged second try (SC-007)
- [ ] T075 [P] [US4] Write failing tests in `Tests/ImageViewerMacAppTests/QRCodeFlowTests.swift`: choosing one of several codes, copying the complete content, confirmation with Cancel as default, nothing opened without it (recorded at the system boundary), and no code found, and the code marks render while they grow, shrink, and become empty at once (Constitution III). Also: layout-bounds tests of the confirmation in `ko` and `en`

### Implementation for User Story 4

- [ ] T076 [US4] Add data-model.md `RecognizedCode.content`, `RecognizedCode.displayContent`, `RecognizedCode.box`, and `CodeAction` to `Sources/ImageViewerCore/Domain/RecognitionModels.swift`. T073 passes (FR-017, FR-018)
- [ ] T077 [US4] Add QR reading to `Sources/ImageViewerDecoderService/ImageRecognizer.swift` and its call to `Sources/ImageViewerCore/IPC/DecoderXPCProtocol.swift` and `Sources/ImageViewerMacApp/IPC/IsolatedDecoderClient.swift`. T074 passes (R11; depends on T076)
- [ ] T078 [US4] Show codes in `Sources/ImageViewerMacApp/App/RecognitionOverlay.swift`, add `Sources/ImageViewerMacApp/App/QRConfirmationOverlay.swift`, and hand the address to the browser through a narrow protocol in `Sources/ImageViewerMacApp/Platform/MacPlatformAdapters.swift`. T075 passes (FR-016, FR-017, R13; depends on T077)
- [ ] T079 [US4] Add "Read QR Code" (`⇧⌘K`) to `Sources/ImageViewerMacApp/App/ViewerCommands.swift` and the canvas menu, with `ko` and `en` strings and VoiceOver text in `Sources/ImageViewerMacApp/Resources/`. `MenuShortcutUniquenessTests` and `LocalizationParityTests` pass (FR-023; depends on T078)

**Checkpoint**: All five stories work

---

## Phase 8: Polish & Finish pull request ③

- [ ] T080 [P] Write the tests first and see them fail. Add checks to `packaging/verify/verify-repo-governance.py` with tests in `packaging/verify/test_verify_repo_governance.py`: no network entitlement in either entitlements file, and `Vision` imported only in `Sources/ImageViewerDecoderService/` (FR-019, FR-021)
- [ ] T081 Update `CHANGELOG.md`, `CHANGELOG.en.md`, `docs/ROADMAP.md`, `docs/ROADMAP.en.md`, `docs/CAPABILITIES.md`, and `docs/CAPABILITIES.en.md`: recognition, and `019` as implemented (FR-025)
- [ ] T082 Check steps 1–8 of "PR ③" in `specs/019-tabs-and-vision-tools/quickstart.md` in the packaged app, including no network connection (SC-009). Record results and the open manual checks M1–M3 in the Verification log of `specs/019-tabs-and-vision-tools/tasks.md` (depends on T071, T072, T079)
- [ ] T083 After the last edit, run the full automated block of `specs/019-tabs-and-vision-tools/quickstart.md` and record it in the Verification log. No test skipped or weakened (depends on T080, T081, T082)

---

## Dependencies & Execution Order

### Phase dependencies

```text
Phase 1 → Phase 2 → Phase 3 → Phases 9–11 (US1, PR ①)  ─┬→ Phase 4 (US2) → Phase 5 (US5)   PR ②
                                                        └→ Phase 6 (US3) → Phase 7 (US4) → Phase 8   PR ③
```

- **US1** blocks every other story.
- **US2** and **US3** are independent of each other. If PR ③ is ready first, T064's hidden-tab case moves to PR ②.
- **US5** needs only US1 for a single window. Its tab rules need US2, so it follows US2.
- **US4** uses the helper connection and the overlay of US3.

### Within a story

- The proof task (T036, T059) comes first and can stop the pull request.
- Tests before implementation, Core types before app code, and the full automated run after the last edit.

### Tasks that share files

These never run at the same time: T003, T004, T011, T012, T013, T026, T030, T049, T084, T090, T092, T093, T095, T097, T098, T099, T100 (`ImageViewerApp.swift`); T048, T051, T052, T055 (`WindowCoordinator.swift`); T028, T053, T055, T071, T079 (`ViewerCommands.swift`); T084, T085, T086, T088, T090, T091, T092, T093, T095, T097, T098, T099, T100, T101, T103 (`SessionFileChangeTests.swift`); T049, T085, T091, T097, T098, T099, T100, T101, T103 (`SharedFileChanges.swift`); T086, T092, T097, T099, T100, T103 (`SelectionController.swift`); T097, T100, T103 (`FolderChangePerfTests.swift`).

## Parallel Opportunities

- **Phase 2**: T005, T006, T007 together, then T008 and T009 together
- **US1**: T015–T021 together, then T022, T023, and T032 together
- **US2**: T037–T044 together after T036, then T045, T046, T047 together
- **US3**: T060 first, then T061–T065 and T072 together; T066 as soon as T061 fails as expected
- **US4**: T073, T074, T075 together
- After PR ① is ready, US2 and US3 can proceed side by side

## Parallel Example: User Story 1

```bash
# Tests in separate files:
Task: "FolderChange tests in Tests/ImageViewerCoreTests/Session/FolderChangeTests.swift"
Task: "FileOperationLock tests in Tests/ImageViewerMacAppTests/FileOperationLockTests.swift"
Task: "Isolation tests in Tests/ImageViewerMacAppTests/SessionIsolationTests.swift"

# Then the independent types:
Task: "FolderChange in Sources/ImageViewerCore/Session/FolderChange.swift"
Task: "FileOperationLock in Sources/ImageViewerMacApp/Platform/FileOperationLock.swift"
```

## Implementation Strategy

### MVP first

1. Phases 1–3 and 9–11 (T001–T035, T084–T103): independent windows. This fixes a defect users can see today.
2. Stop, check the packaged app, and open PR ①.

### Incremental delivery

1. PR ② adds tabs, restoring, and Always on Top.
2. PR ③ adds text and QR recognition.
3. Work on the next pull request continues while the checks of the previous one run.

## Verification log

Filled in by T001, T014, T034, T035, T057, T058, T082, T083, T089, T094, T096, and T102.

### PR ① Independent windows (2026-12-23, Apple Silicon, macOS 27.3)

- **T001 baseline** (`6e9eb14`, before any change): `swift test` 413 tests passed (5 + 203 + 205); governance
  unit tests and audit passed. TSan, ASan, and packaging were not run again on the baseline.
- **T014 foundation**: 427 tests passed after the settings hub, per-tab options, and shared folder access.
- **Deviations from the task text**: the shared-change code and the missing-folder view are in
  `Sources/ImageViewerMacApp/App/SharedFileChanges.swift`, not in `GalleryBrowserModel.swift` and
  `GalleryNavigationModel.swift`. The canvas menu has no file-changing command, so it shows no lock reason.
  `FolderChange` also carries `tags` and `changesContainers` (data-model.md updated).
- **T021 budget** (debug build, 10,000 items): removal 0.04 s, new listing 0.60 s, longest main-actor block
  0.03 s. The test waits until other suites leave the main actor and takes the best of up to 3 attempts; the
  budgets are unchanged.
- **T034 packaged app** (release build with its own bundle ID, sandboxed, disposable files):

| Step | Result |
|------|--------|
| 1 | Pass: one window with `A`, picture visible |
| 2 | Pass: second window; the first unchanged |
| 3 | Pass for zoom, rotation, zoom lock, browser mode, and selection. Sort, layout, and filter were not changed by hand; `SessionIsolationTests` covers them |
| 4, 5 | Pass: the other window updated; its Undo was disabled; Undo in the first window restored the image |
| 6 | Pass with 9,000 files: commands disabled with the reason; browsing worked |
| 7 | Pass: closed after about 3,300 of 9,000 files; all 9,000 were back before the window closed; the others stayed |
| 8 | Pass: quit after about 5,400 of 9,000 files; all were back before the app ended |
| 9 | Pass with "subfolders" and "card metadata line". Language and wheel mode were not changed by hand; `AppSettingsHubTests` covers them |
| 10 | Pass: one window entered and left fullscreen; the others kept their place |
| 11 | Pass: three items, one trashed elsewhere, asked again with two |

  Also checked: 12 folders in one request opened 10 windows and the notice "2" was shown; a folder trashed
  elsewhere showed the missing-folder view and came back after Undo.
  **Found and fixed**: windows past the edge of the screen all opened on the same spot.
  **Not checked by hand**: VoiceOver, English in the packaged app, mouse side buttons, a second display, and
  "Open parent folder" in the sandbox.
- **T035 final run**: `swift test` 461 tests passed (5 + 241 + 215); TSan and ASan 461 each, no data race or
  memory error; governance unit tests and audit passed; packaging passed with unchanged entitlements. A first
  TSan run failed one new test, which did not wait for the undoing window to finish. The test was corrected,
  not the budget or the expectation, and all three test runs were repeated. Packaging ran before that test-only edit.

- **T084–T091** (after convergence): the tests of T084, T085, T086, T090, and T091 failed first for the expected
  reasons. Deviations: a rename that is confirmed after the window opened another folder now changes only its own
  file (found while fixing T084). T087 needed no code change; the `cascade` test covers 16 windows. The other cases of
  T088 passed at once. Its scroll test sets the scroll position directly, because scroll animations do not run in
  windows that are off screen.
- **T089 final run**: 471 tests passed (5 + 251 + 215); TSan and ASan 471 each, no data race or memory error;
  governance unit tests and audit passed; packaging passed with unchanged entitlements. The test bundles ran side by
  side, with the timing tests last. Packaged app (own bundle ID, sandboxed, disposable files):

| Step | Result |
|------|--------|
| 12 | Pass in single view: the prompt closed with the message; no other file was renamed |
| 13 | Pass: the image and the playable video returned after Undo. The clip has no sound track |
| 14 | Pass: the player disappeared, and the video returned after Undo. Sound was not checked |
| 15 | Pass: the window with the new folder showed the missing state; both images were back |
| 16 | Pass for the archive opened alone and from its folder: the prompt closed and asked again after Undo |

  **Open observation**: seen once, the New Folder prompt opened from the card menu did not have keyboard focus, so a
  typed name was ignored. The prompt's code is unchanged since `018`, but `019` changed how windows are created. The
  cause is not known, and it was not compared with an older version.
- **T092–T101, T103** (after the second and third convergence): the new tests failed first for the expected reasons.
  Notes on the code: `FolderChange.restores(_:)` was removed together with its two test lines, because `FileWatch`
  replaces it. `prepareChange` compares the files of a large change off the main actor. Before that, a move of 10,000
  items blocked it for 185 ms (budget 100 ms). While it runs, the window opens nothing else. Two older tests now wait for
  the listing, which no longer runs on the main actor; their expectations are unchanged. The subfolder budget test uses
  9,999 + 1 files, because a listing ends at 10,000 entries. Longest main-actor block (debug build, 10,000 items): move
  56 ms, Trash 66 ms, Undo 45 ms, new folder 25 ms, removal of selected items 76 ms, open prompt with Undo step 56 ms,
  subfolder option 61 ms.
- **T094 cause**: a defect of `018`. While the card's context menu closes, it can take the keyboard focus back from the
  new name field. In the packaged app the field had no focus in 2 of 10 tries, and once in a build of `main`. The
  prompts for New Folder and Rename now ask for the focus again for half a second (`promptFocus` in
  `NewFolderPromptOverlay.swift`): 20 of 20 tries had it. `FilterBarFocusTests` covers the repeated request, not the
  menu itself. Letters typed in about the first 0.3 s, while the menu is still closing, are lost in both builds.
- **T096 packaged app** (own bundle ID, sandboxed, disposable files, after the last source edit):

| Step | Result |
|------|--------|
| 4, 5 | Pass |
| 9 | Pass: wheel mode "Zoom" worked in both open windows, and an error message followed the language in both. All other texts keep the system language; see "Found" |
| 11 | Pass: asked again with two images |
| 12 | Pass from a browser card: the prompt closed with the message; no file was renamed |
| 13 | Pass: the image and the playing video returned after Undo |
| 14 | Pass: the picture stopped in both windows, and the app kept no open handle on the video. The clip has no sound track |
| 15 | Pass: the folder had the typed name; both images were back |
| 16 | Pass: the prompt closed, and the app asked for the password again after Undo |
| 17 | Pass with "Open…" for the Trash and the New Folder prompt: no file moved |
| 18 | Pass: the fourth image stayed, the other image returned, and the Rename prompt closed with the new message |
| 19 | Pass: Undo did nothing while `A` was missing; then `A` returned at the fourth image, and at last the other image |
| 20 | Pass: asked again with one image, and Undo gave the message. Compared by file contents |
| 21 | Pass: the missing state stayed after the copy |
| 22 | Pass: the first image returned and kept its name and contents. Window 2 was opened after the rename |
| 23 | Pass: no selection after the Trash and after the new folder appeared |

  **Not checked by hand**: dropping a folder into the window in step 17 (`SessionFileChangeTests` covers that open
  path), sound, VoiceOver, English as the system language, and going back from wheel mode "Zoom" to image change (the
  setting was restored, but the picture was zoomed in, where the wheel moves the picture).
  **Found, the same on `main`, not changed here**: the language setting changes only error messages, while menus,
  prompts, and Settings follow the system language. The Settings window is 1,028 points high and does not scroll, so on
  a screen 877 points high its lower part, with the language setting, is out of reach of the mouse.
- **T102 final run**: 509 tests passed (5 + 222 + 282); TSan and ASan 509 each, no data race or memory error;
  governance unit tests and audit passed; packaging passed with unchanged entitlements. The test bundles ran side by
  side, with the timing tests last. No source or test file changed after T096.

## Phase 9: Convergence

**Purpose**: Gaps found in pull request ①. Complete this phase before pull request ① merges and before T036.
For T084–T086, T090, and T091, write each test first and see it fail. T087 and T088 confirm existing behavior. If a test
of T088 fails, add a fix task before T089.

- [X] T084 [US1] CRITICAL: Keep the Rename prompt on the file it was opened for. Today `renameEntry` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` falls back to the current entry, so when another window trashes or moves that file, confirming renames its neighbor. Fix the target when the prompt opens; when the file goes away elsewhere, close the prompt with the existing "missing" message, and when it is renamed elsewhere, keep the prompt and its text and follow the same file. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` for single view and a browser card, per Constitution VII "Clear intent", FR-001, and spec Edge Case "Change while a rename prompt is open" (contradicts)
- [X] T085 [US1] Reopen a single image or video as it was when its file returns after Undo in another window. Today `reopenLocation()` in `Sources/ImageViewerMacApp/App/SharedFileChanges.swift` opens a video as an image and gives up the `FolderAccessGrant` of both. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` with a recording access registry: media kind and access are the same as before, per FR-004 and spec Edge Case "Deleted current folder" (partial)
- [X] T086 [US1] Stop the player when a change made elsewhere empties the list. Today `showCurrentEntry()` in `Sources/ImageViewerMacApp/App/SelectionController.swift` leaves a video loaded after its file, the last item of the folder, was trashed in another window. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` with a playable clip made at run time, per FR-004 (partial)
- [X] T087 [US1] Map the window position fix found during T034 to its requirement: `WindowCoordinator.cascadedFrame(after:on:)` in `Sources/ImageViewerMacApp/App/WindowCoordinator.swift`, so that up to 10 windows opened at once never cover each other exactly. Confirm that the `cascade` test in `Tests/ImageViewerMacAppTests/WindowRoutingTests.swift` covers it; no code change expected, per FR-003 and Constitution "Traceability & Convergence Gate" (partial)
- [X] T088 [US1] Add the missing cases of T018 to `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift`: a folder moved elsewhere, and an archive and a single file trashed elsewhere, each show the missing-folder state. They work today, so these tests pass at once, per T018 and FR-004 (partial). Also: a single file renamed elsewhere stays open under its new name, and confirming New Folder from Selection after one of its files went away moves nothing. In `Tests/ImageViewerMacAppTests/SessionIsolationTests.swift`, with real windows, actions in one window leave the scroll position of another unchanged (FR-001, C1)
- [X] T090 [US1] Show the missing-folder state when Undo of New Folder from Selection in another window trashes the folder that a window shows. Today `performMultiItemUndo` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` does not report that folder as removed. Report it only when it really went to the Trash. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift`, per FR-004 and spec Edge Case "Deleted current folder" (partial)
- [X] T091 [US1] Close the archive password prompt when its archive is trashed or moved in another window. Today `loseLocation()` in `Sources/ImageViewerMacApp/App/SharedFileChanges.swift` closes every other prompt but leaves this one over the missing-folder view. Also forget the typed password. When the archive returns, the app asks again. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift`, for an archive opened alone and from its folder, per FR-004 and spec Edge Case "Unanswered prompt" (partial)
- [X] T089 [US1] After the last edit of T084–T088, T090, and T091, run the full automated block of `specs/019-tabs-and-vision-tools/quickstart.md` (tests, TSan, ASan, governance, packaging) and check steps 12–16 of "PR ①" in the packaged app on disposable files. Record the results in the Verification log of `specs/019-tabs-and-vision-tools/tasks.md`, per Constitution "Traceability & Convergence Gate" (missing)

## Phase 10: Convergence

**Purpose**: Gaps found in pull request ① after Phase 9. Complete this phase before pull request ① merges and before
T036. For T092, T093, T095, T097, and T098, write each test first and see it fail. Order of Phases 10 and 11: T092, T093, T094,
T095, T099, T100, T101, T103, T097, T098, T096, T102.

- [X] T092 [US1] CRITICAL: Never apply an open prompt to files of another folder. Today a Trash confirmation for several items and the New Folder from Selection prompt stay open when the window opens other content (drop, "Open…"), and `confirmBatchTrash()` and `confirmNewFolder()` in `Sources/ImageViewerMacApp/App/SelectionController.swift` find their items by name only, so confirming moves files of the new folder that have the same names. Close every open file prompt (Trash for one or several items, New Folder, Rename) in all four open paths of `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` as soon as the window starts to open another folder, archive, or file, before an archive is read, and compare file URLs when confirming as a second guard. An opening that fails leaves the prompt closed. Opening the location already shown closes it too; only when the app itself lists the same location again does the prompt stay. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` with folders `A` and `B` that hold equal names, for each prompt and for a folder, an archive (also while it is still being read, and a damaged one), an image, and a video. Change the T084 test "A Rename prompt never renames a file of a folder opened meanwhile" so that it expects the closed prompt, and that nothing is renamed in either folder. Add the fix to `CHANGELOG.md` and `CHANGELOG.en.md`, because `main` has the same defect (FR-025), per Constitution VII "Clear intent", spec Edge Case "Unanswered prompt", and C4 (contradicts)
- [X] T093 [US1] Clear the Undo step when the window opens a single video, as it does for a folder, an archive, and an image. Today `openSingleVideo` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` keeps it, so `⌘Z` afterwards puts an image of the earlier folder into the video's list and shows it. A video that returns after Undo in another window (T085) still opens as before and keeps its Undo step (T098). Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift`, and add the fix to `CHANGELOG.md` and `CHANGELOG.en.md`, per FR-005, FR-025, and spec Edge Case "Undo after closing" (partial)
- [X] T094 [US1] Give the name field of the New Folder from Selection prompt the keyboard focus when it opens from a card's context menu. Seen once in T089: the typed name was ignored. A prompt opened without the menu gets the focus in a window test, so first repeat the case in the packaged app, compare it with a build of `main`, and record the cause; then fix it in `Sources/ImageViewerMacApp/App/NewFolderPromptOverlay.swift` or where the cause is. Add a test in `Tests/ImageViewerMacAppTests/` if the cause can be reproduced there, otherwise say so in the Verification log. If `main` has the focus, `019` broke it (FR-024). If `main` lacks it too, it is a defect of `018` (`018` FR-016), fixed here and added to `CHANGELOG.md` and `CHANGELOG.en.md`. If it cannot be repeated in 10 tries in the packaged app, change no code and record that, per FR-024 (partial)
- [X] T095 [US1] Say that the file is missing when a Trash confirmation for one item is confirmed after another window trashed, moved, or renamed the file. Today `executeMoveToTrash` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` moves nothing, which is right, but says that the file is outside the allowed folder. Use `error.trashMissing`, and keep the present message for symlinks and files that are really outside. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift`, per spec Edge Case "Change while a Trash confirmation is open" (partial)
- [X] T097 [US1] Keep the state of every window when the app lists its folder again. Today `settingsDidChange(from:)` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` opens the folder again like a new one when the subfolder option changes: every window goes to its first image, loses its selection and its Undo step, and reads the folder on the main actor. List it off the main actor as `relistCurrentFolder()` in `Sources/ImageViewerMacApp/App/SharedFileChanges.swift` does, also for the change that waits for a running operation (`applyDeferredRecursiveListing`). Keep the current item, the selected items that are still listed, and the Undo step. A current item that is no longer listed gives way to the item now at its place, or the last one. Undo of a file that the list no longer covers restores the file without showing it. Close a Rename prompt whose file is no longer listed, and let a Trash confirmation for one or several items and the New Folder prompt treat such a file as gone. All of them use one new `ko` and `en` message that says the file is no longer in the list, because `error.trashMissing` would wrongly say that it is missing (`Sources/ImageViewerMacApp/App/SelectionController.swift`). A filename sort order changed in the toolbar of one window no longer clears the selection of the others (`Sources/ImageViewerMacApp/App/AppSettingsHub.swift`). Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` with two windows: turning the option on and off, also while an operation runs; the current item, the selection, and the Undo step are kept; the item shown when the current one is no longer listed; Undo of a file that is no longer listed; each prompt with its message; and a filename sort order changed in the toolbar, which clears the selection only in that window, and in Settings, which clears it in both. Also in `Tests/ImageViewerMacAppTests/FolderChangePerfTests.swift`: with 3 windows on 10,000 files each, changing the option never blocks the main actor longer than `PerfBudget.scaled(100 ms)`. Add the change to `CHANGELOG.md` and `CHANGELOG.en.md`, per Constitution VII "Clear intent" and "Responsiveness at scale", FR-001, FR-001a, FR-005, FR-023, FR-025, and spec Edge Cases "Subfolder listing" and "Unanswered prompt" (partial; depends on T092, T099, T101, T103)
- [X] T098 [US1] Bring a window back as it was when its folder, archive, image, or video returns. Today `reopenLocation()` in `Sources/ImageViewerMacApp/App/SharedFileChanges.swift` goes to the first item and discards the Undo step, and `⌘Z` stays enabled while the location is missing, so a failed Undo of several files uses up the step. Keep the item in data-model.md `MissingLocation.currentItemID`, keep the Undo step, and disable Undo in `Sources/ImageViewerMacApp/App/FileCommandController.swift` while the location is missing. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` for all four kinds, and for an item that no longer exists, where the first item is shown. Reopen only when the item itself returns: today `FolderChange.restores(_:)` in `Sources/ImageViewerCore/Session/FolderChange.swift` takes every added item with the same location for it, so a copy of another file or folder with that name opens instead. Use `FileWatch` (T099), and test it for a file and a folder, for a copy and for a different item that another Undo put in the same place. Also test that Undo is disabled while the location is missing, and that the step still works after the location returns. Add the change to `CHANGELOG.md` and `CHANGELOG.en.md`, per FR-004, FR-005, FR-025, and spec Edge Cases "Deleted current folder" and "Undo after closing" (partial; depends on T093, T099, T100)
- [X] T096 [US1] After the last edit of T092–T095, T097–T101, and T103, check steps 4, 5, 9, and 11–23 of "PR ①" in `specs/019-tabs-and-vision-tools/quickstart.md` in the packaged app on disposable files. Record the results and what was not checked in the Verification log of `specs/019-tabs-and-vision-tools/tasks.md`, per Constitution VI "Packaged-App Check Before Merge" (missing; depends on T094, T095, T097, T098)

## Phase 11: Convergence

**Purpose**: Gaps found in pull request ① with two windows on one folder, after Phase 10 was written. The main cases of T099,
T100, T101, and T103 (for a folder) were reproduced with tests in a disposable copy. The cases with a third window and with a
failed rollback were found by reading the code and the rules, so their tests must show them first. Complete this phase before pull request ① merges and before T036. Write each test first and
see it fail. The order is given in Phase 10. On `main` all windows share one model, so the cases with
several windows cannot occur there and need no changelog entry. The failed rollbacks of T100 and T103 can occur there with one
window, so add those fixes to `CHANGELOG.md` and `CHANGELOG.en.md` (FR-025).

- [X] T099 [US1] CRITICAL: Never let a confirmation act on a file that took the name of the file it was opened for. Today, when another window trashes, moves, or renames a file of an open Trash confirmation (one or several items) or New Folder from Selection prompt, and then gives another file the same name, `confirmMoveToTrash()` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` and `confirmBatchTrash()` and `confirmNewFolder()` in `Sources/ImageViewerMacApp/App/SelectionController.swift` move the other file without asking again. The URL comparison of T092 does not catch this, because the URL is the same. Implement `Sources/ImageViewerCore/Session/FileWatch.swift` with data-model.md `FileWatch.path` and `FileWatch.state`, and add data-model.md `FolderChange.operation` and `FolderChange.undoes` to `Sources/ImageViewerCore/Session/FolderChange.swift`. Every Undo step keeps the number of its operation, also when only one window is open and nothing is published. After a failed rollback, report the items that are no longer in their place as removed; today only their folders are reported. Update the watches of the open prompts in `receive(_:)` of `Sources/ImageViewerMacApp/App/SharedFileChanges.swift`, and treat a file that is not `present` as gone when the user confirms. Test first in `Tests/ImageViewerCoreTests/Session/FileWatchTests.swift` for every state change, also through a folder above, for an Undo that reverses another operation, and for an item that Undo could not put back, and in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` for all three prompts, comparing file contents, for a file that came back through Undo, for a different file that the Undo of a third window put in the same place, and for a failed rollback, per Constitution VII "Clear intent" and spec Edge Cases "Another file takes the name", "Change while a Trash confirmation is open", and "Change while the New Folder from Selection prompt is open" (contradicts; depends on T092)
- [X] T100 [US1] Undo only the files that the window's own operation changed. Today, when another window trashes, moves, or renames a file that was renamed, moved, or grouped here, and then gives another file the same name, `restoreUndoRecord(_:)` and `restoreFile(of:trash:organizer:)` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` rename or move that other file. Keep a `FileWatch` (T099) for the present location of each file of the Undo step and of the folder made by New Folder from Selection, and update them in `receive(_:)` of `Sources/ImageViewerMacApp/App/SharedFileChanges.swift`, also while the window's own location is missing, where `receive(_:)` returns early today. Apply the changes of the window itself to them too, also when it is the only window: a failed rollback keeps the earlier Undo step but can take its files away. `⌘Z` leaves the file or the empty folder that took the name alone, restores the other items of the step, and reports the missing ones with the existing messages; a step for one file that is gone stays. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` for Rename, Move of one and of several items, and New Folder from Selection (also when another empty folder got the name of the new folder), comparing file contents, and for a file that came back through Undo, after which `⌘Z` works again, with three windows for a different file that another Undo put in the same place, and for a failed rollback of the window itself that took the file away before another file got its name. Extend `Tests/ImageViewerMacAppTests/FolderChangePerfTests.swift`: a change of 10,000 items reaches a session with an open Trash confirmation and an Undo step of 10,000 files each without blocking the main actor longer than `PerfBudget.scaled(100 ms)`. Per FR-005, spec Edge Cases "Another file takes the name" and "Undo after closing", and Constitution VII "Reversible File Operations" and "Responsiveness at scale" (contradicts; depends on T099)
- [X] T101 [US1] Never bring back a file that the window itself trashed, moved, or renamed while its folder was being listed again. Today `runRelisting()` in `Sources/ImageViewerMacApp/App/SharedFileChanges.swift` starts over only for a change made in another window, so a listing read before an operation of its own window replaces the newer list, and the trashed file is shown as usable. Start over after an operation of the window itself as well, including Undo. T097 uses this path for more cases. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` with a folder large enough that the operation falls into the listing, per FR-004 (partial)
- [X] T103 [US1] Take a folder or an archive out of the selection when another window trashes or moves it. Today `applyToList(_:root:)` in `Sources/ImageViewerMacApp/App/SharedFileChanges.swift` returns before it cleans the selection when no image left the list, so the label "1 selected" stays, and another folder that gets the same name becomes selected. Apply the removals and renames of the `FolderChange` to the selection and to the focused card directly, before the cards are read again. Do the same when New Folder from Selection fails in the window itself and cannot be rolled back: today `confirmNewFolder()` in `Sources/ImageViewerMacApp/App/SelectionController.swift` then keeps the lost files selected. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` for a folder card and an archive card, trashed and moved, in a folder with and without images, each followed by a different item with the same name, for a renamed image that stays selected, and for a failed rollback with one window. Extend `Tests/ImageViewerMacAppTests/FolderChangePerfTests.swift`: removing 10,000 selected items never blocks the main actor of the other window longer than `PerfBudget.scaled(100 ms)`. Per FR-004, Constitution VII "Clear intent" and "Responsiveness at scale", and spec Edge Case "Another file takes the name" (contradicts; depends on T099, T101)
- [X] T102 [US1] After T096 and the last edit, run the full automated block of `specs/019-tabs-and-vision-tools/quickstart.md`: tests, TSan, ASan, governance, packaging. No test skipped or weakened. If a source file changed after T096, repeat the steps of T096 that it affects. Record it in the Verification log of `specs/019-tabs-and-vision-tools/tasks.md`, per Constitution "Traceability & Convergence Gate" (missing; depends on T096)
