# Tasks: Independent Windows, Tabs, Always on Top & On-Device Text/QR Recognition

**Input**: Design documents from `specs/019-tabs-and-vision-tools/`

**Prerequisites**: [plan.md](./plan.md), [spec.md](./spec.md), [research.md](./research.md) (R1–R18), [data-model.md](./data-model.md), [contracts/session-recognition-contracts.md](./contracts/session-recognition-contracts.md) (C1–C10), [quickstart.md](./quickstart.md)

**Tests**: REQUIRED (Constitution III). Every test task is written first and MUST fail for the expected reason before its implementation task starts.

**Organization**: Tasks are grouped by user story. The stories ship in three pull requests, and five smaller ones follow from Phases 16 to 18 (spec, Delivery):

| Pull request | Phases | Stories |
|--------------|--------|---------|
| ① Independent windows | 1–3, 9–15 | US1 |
| ② Tabs, restoring, Always on Top | 4–5 | US2, US5 |
| ③ Recognition | 6–8, 16 (T115–T122, T125, T128) | US3, US4 |
| ④ Checks of a pull request | 16 (T123, T124) | none (Constitution `v6.0.0`) |
| `macOS 27` as the minimum | 17 (T131–T135) | none (FR-026) |
| ⑤ Locations that cannot be read or do not answer, and an old message over an empty folder | 16 (T114, T130, T127) | US1, US2 |
| ⑥ Corrections of behavior after `2.0.0-alpha.1` | 18 (T137, T138, T140, T143) | US1, US2, US4 |
| ⑦ Corrections of messages after `2.0.0-alpha.1` | 18 (T144, T136, T139, T142, T141) | US1, US2 |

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

**Checkpoint**: PR ① can be merged and released alone after Phases 9–15 (T084–T113)

---

## Phase 4: User Story 2 - Tabs (Priority: P2)

**Goal**: Folders and archives in tabs that keep their state, reopen after closing, and optionally return after a restart

**Independent Test**: Open a folder card in a new tab, switch, close one tab, and reopen it with `⌘⇧T`

### Prove the open point first

- [X] T036 [US2] In a packaged build with window tabbing turned on and a temporary menu item, check that selecting a tab makes its window key, `FrontSession` follows, and `⌘W` closes only the front tab (open point of R2). Record the result in `specs/019-tabs-and-vision-tools/research.md` R2 and remove the temporary changes. If it fails, stop and return to planning

### Tests for User Story 2 (write first, must fail) ⚠️

- [X] T037 [P] [US2] Write failing tests in `Tests/ImageViewerCoreTests/Session/ClosedTabStackTests.swift`: newest first, the limit, the dropped record releasing its grant, unavailable records reported one by one, and no password in a record (data-model.md §3 `ClosedTabStack`)
- [X] T038 [P] [US2] Write failing tests in `Tests/ImageViewerCoreTests/Persistence/SavedWindowListTests.swift`: round trip, shared grants, the writer with 41 tabs and with a file that would be too large, and every hostile file of C6
- [X] T039 [P] [US2] Extend `Tests/ImageViewerCoreTests/Persistence/SettingsStoreTests.swift` with failing tests for the defaults and unknown values of data-model.md `AppSettings.finderOpenTarget` and `AppSettings.restoreWindowsAndTabs`
- [X] T040 [P] [US2] Write failing tests in `Tests/ImageViewerMacAppTests/TabFlowTests.swift` for C5 with real windows: background tab order, `⌘T`, closing and reopening, an unavailable location, titles, state after 100 rounds over 10 tabs, detaching, and merging (SC-002 state part, SC-004). Also: with the system "Prefer tabs" setting on "Always", joined windows keep their own sessions. Also: a reopened tab and a `⌘T` tab open directly after the current tab and in front, or in a new window when none is open, and closing a window with several tabs records each of them (FR-008). A tab that is closed, or whose `⌘T` is pressed, while it opens an archive counts with the location that it shows, and a tab that has shown nothing yet with the location that it was made for
- [X] T041 [P] [US2] Write failing tests in `Tests/ImageViewerMacAppTests/TabInputTests.swift`: wheel click, `⌥⌘`-click, card menu, sidebar menu, favorite menu, up to 10 selected cards, no selection change, no tab from turning the wheel, and `⌘`-click and `Shift`-click as in `018` (FR-006). Also: tab commands do nothing while a prompt is open in the front tab, and are available with no window open as in C2
- [X] T042 [P] [US2] Write failing tests in `Tests/ImageViewerMacAppTests/HiddenTabTests.swift` for FR-011: no player, browsing or loading task, full-size image, or cached thumbnail while hidden; a preview within its limit; video and slideshow resume only if they were running; an unanswered prompt survives, unless its file (rename) or the tab's own folder, archive, or file is gone, or the tab opens another location; a folder changed while hidden is current on return before file commands are enabled. A file renamed or a folder trashed while hidden is followed or reported on return. A Trash confirmation, a New Folder prompt, and an Undo step of a hidden tab never act on another file that got the name of theirs meanwhile (`FileWatch`). A selected file that was trashed or moved while the tab was hidden is not selected on return, even if another file has its name now, and a renamed one stays selected. The same holds for the highlighted card, and no file shows the tags, size, or dates of another one on return. A change of the subfolder option, filename sort order, or folder preview while hidden reads nothing until the tab returns, and then follows the spec Edge Cases "Subfolder listing" and "Unanswered prompt". A running file operation finishes while its tab is hidden. An archive that is still being read when its tab is hidden is not read further; the tab opens it when it returns, or shows the missing-folder state if it went away meanwhile. The reading of capture dates stops while the tab is hidden and goes on when it returns, and the dates already read are kept
- [X] T043 [P] [US2] Write failing tests in `Tests/ImageViewerMacAppTests/WindowRestoreTests.swift` for C6 and SC-004a: 3 windows with 20 tabs return in order, only front tabs load, missing locations are skipped with one notice, turning the setting off empties the file, and a run without a normal quit restores nothing. Also: 41 tabs with the notice for the one not saved, items opened from Finder during restoring, and the first image at most `PerfBudget.scaled(500 ms)` later than without restoring. Also: a restored tab whose folder goes away before it is first shown gives the missing-folder state
- [X] T044 [P] [US2] Write failing budget tests in `Tests/ImageViewerMacAppTests/TabPerfTests.swift`: a tab switch shows a picture within `PerfBudget.scaled(200 ms)`, and 10 tabs on large images stay within `150 MB` above one tab (SC-002, SC-003). Also: returning to a tab whose folder of 10,000 items changed while it was hidden never blocks the main actor longer than `PerfBudget.scaled(100 ms)`, and neither does the change itself when it reaches the hidden tab with all 10,000 items selected (FR-004, Constitution "Responsiveness at scale")

### Implementation for User Story 2

- [X] T045 [P] [US2] Implement `Sources/ImageViewerCore/Session/ClosedTabStack.swift` (data-model.md §3 `ClosedTabStack`, `ClosedTabRecord.location`, `ClosedTabRecord.currentItemID`, `ClosedTabRecord.viewMode`, `ClosedTabRecord.grant`, and `ClosedTabRecord.openedAsSingleFile`). The record holds the location that the tab shows, not one that is still being opened, or the one that it was made for when it has shown nothing yet. T037 passes
- [X] T046 [P] [US2] Implement `Sources/ImageViewerCore/Persistence/SavedWindowList.swift` with data-model.md `SavedWindowList.version`, `SavedWindowList.omittedCount`, `SavedWindowList.grants`, `SavedWindowList.windows[].frontTab`, and `SavedWindowList.windows[].tabs[]`, including their file limits. T038 passes
- [X] T047 [P] [US2] Add data-model.md `AppSettings.finderOpenTarget` and `AppSettings.restoreWindowsAndTabs` to `Sources/ImageViewerCore/Persistence/SettingsStore.swift`. T039 passes
- [X] T048 [US2] Add background and front tabs, `⌘T`, the "+" button, `⌘⇧T`, and closing records to `Sources/ImageViewerMacApp/App/WindowCoordinator.swift` and `Sources/ImageViewerMacApp/App/ViewerWindowController.swift`. T040 passes with window tabbing turned on for tests only (FR-007–FR-010; depends on T036, T045)
- [X] T049 [US2] Implement the hidden and visible rules of data-model.md §2 `ViewerTab` in `Sources/ImageViewerMacApp/App/ViewerWindowController.swift`, `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`, and `Sources/ImageViewerMacApp/Rendering/ThumbnailCoordinator.swift`. Apply a `FolderChange` to a hidden session as in data-model.md §1 `FolderChange` (`Sources/ImageViewerMacApp/App/SharedFileChanges.swift`), and rescan a changed folder on return, also after an app-wide option that needs a new listing changed. Then turn window tabbing on for the app with one tabbing identifier. T040, T042, and T044 pass (R7; depends on T048)
- [X] T050 [US2] Add "Open in New Tab", wheel click, and `⌥⌘`-click in `Sources/ImageViewerMacApp/App/ThumbnailBrowserView.swift`, `Sources/ImageViewerMacApp/App/SelectionController.swift`, and `Sources/ImageViewerMacApp/App/GallerySidebarView.swift`. A new tab holds the same `FolderAccessGrant`. The opening tests of T041 pass (depends on T048)
- [X] T051 [US2] Restore windows and tabs in `Sources/ImageViewerMacApp/App/WindowCoordinator.swift` and `Sources/ImageViewerMacApp/App/ImageViewerAppDelegate.swift`: write on a normal quit, read once, empty the file at once, give skipped and unsaved tabs in one notice, and check every entry with the existing path guard. T043 passes (FR-008a, R9; depends on T046, T047, T049)
- [X] T052 [US2] Write the routing and layout-bounds tests first and see them fail. Follow the Finder setting when opening, and add both settings to `Sources/ImageViewerMacApp/App/GallerySettingsSection.swift` with layout-bounds tests in `Tests/ImageViewerMacAppTests/SidebarLayoutBoundsTests.swift`. Extend `Tests/ImageViewerMacAppTests/WindowRoutingTests.swift` for the New Tab choice (FR-003; depends on T047, T048)
- [X] T053 [US2] Add the tab commands to `Sources/ImageViewerMacApp/App/ViewerCommands.swift`, disabled while a prompt is open in the front tab, with `ko` and `en` strings and VoiceOver text in `Sources/ImageViewerMacApp/Resources/`. T041, `MenuShortcutUniquenessTests`, and `LocalizationParityTests` pass (FR-023; depends on T048)

**Checkpoint**: Tabs work. US5 can be added before the pull request is opened

---

## Phase 5: User Story 5 - Always on Top (Priority: P3, ships in PR ②)

**Goal**: Keep one viewer window above other apps

**Independent Test**: Turn the option on, click a window of another app over the viewer, and confirm that the viewer stays visible

### Tests for User Story 5 (write first, must fail) ⚠️

- [X] T054 [P] [US5] Write failing tests in `Tests/ImageViewerMacAppTests/AlwaysOnTopTests.swift` for C10: per window, the same level for every tab, a tab dragged out keeps the state, and a tab joining a window takes that window's state, for on and off, after fullscreen, and off for new windows

### Implementation for User Story 5

- [X] T055 [US5] Implement the option in `Sources/ImageViewerMacApp/App/ViewerWindowController.swift` and `Sources/ImageViewerMacApp/App/WindowCoordinator.swift`, with a checked menu item in `Sources/ImageViewerMacApp/App/ViewerCommands.swift` and its strings. T054 passes (FR-022, R14; depends on T053)

### Finish pull request ②

- [X] T056 [US2] Update `CHANGELOG.md`, `CHANGELOG.en.md`, `docs/ROADMAP.md`, `docs/ROADMAP.en.md`, `docs/CAPABILITIES.md`, and `docs/CAPABILITIES.en.md` for tabs, restoring, and Always on Top (FR-025)
- [X] T057 [US2] Check steps 1–14 of "PR ②" in `specs/019-tabs-and-vision-tools/quickstart.md` in the packaged app, and record results, measured memory, and what was not checked in the Verification log of `specs/019-tabs-and-vision-tools/tasks.md` (depends on T050, T051, T052, T055)
- [X] T058 [US2] After the last edit, run the full automated block of `specs/019-tabs-and-vision-tools/quickstart.md` and record it in the Verification log (depends on T056, T057)

**Checkpoint**: PR ② can be merged and released alone

---

## Phase 6: User Story 3 - Copy Text from an Image (Priority: P2)

**Goal**: Select and copy Korean and English text in an image, on this Mac only

**Independent Test**: Run "Recognize Text" on a known image, select part of the text, copy, and paste

### Prove the open point first

- [X] T059 [US3] Prove in a packaged build that text recognition runs inside the real `DecoderService.xpc` with unchanged entitlements, and measure first and later runs (open point of R12). Record the result in `specs/019-tabs-and-vision-tools/research.md` R12. If it fails, stop and return to planning

### Tests for User Story 3 (write first, must fail) ⚠️

- [X] T060 [US3] Add `Tests/ImageViewerMacAppTests/Support/RecognitionFixtureBuilder.swift`, which draws Korean, English, mixed, blank, and QR test images at run time, so no binary files are added
- [X] T061 [P] [US3] Write failing tests in `Tests/ImageViewerCoreTests/Domain/RecognitionModelsTests.swift` for data-model.md §4 `RecognizedTextLine` and `TextSelection`: reading order, selection across lines, copy of everything, limits, and boxes that are not finite or outside `0…1`
- [X] T062 [P] [US3] Write failing tests in `Tests/ImageViewerMacAppTests/ImageRecognizerTests.swift`: Korean, English, and mixed text without a language choice (FR-013, SC-006), the fixed language order, blank and extreme images, rotated photos, and the size limits of the reply (depends on T060)
- [X] T063 [P] [US3] Extend `Tests/ImageViewerMacAppTests/IsolatedDecoderClientTests.swift` with failing tests for C7: wrong generation, oversized and broken replies, cancel and timeout without effect on decoding, and a file that changed after it was shown
- [X] T064 [P] [US3] Write failing tests in `Tests/ImageViewerMacAppTests/RecognitionFlowTests.swift` for C8 and data-model.md §4 `RecognitionState`: progress after `500 ms`, "preparing" after `3 s`, `Esc`, item change, hidden tab, animated image paused, unavailable for videos and in the browser, plain and encrypted archives, `⌘C` routing, and no recognized content in logs or messages
- [X] T065 [P] [US3] Write failing layout and geometry tests in `Tests/ImageViewerMacAppTests/RecognitionOverlayTests.swift`: boxes stay on their pixels for zoom, pan, and all four rotations, and the overlay fits in `ko` and `en`, and it renders while its marks grow, shrink, and become empty at once (Constitution III)
- [X] T072 [P] [US3] Write a failing budget test in `Tests/ImageViewerMacAppTests/RecognitionPerfTests.swift`: after one preparing run, a 12-megapixel page finishes within `PerfBudget.scaled(3 s)`, and the main actor is never blocked longer than `PerfBudget.scaled(100 ms)` (SC-005; depends on T060)

### Implementation for User Story 3

- [X] T066 [P] [US3] Implement `Sources/ImageViewerCore/Domain/RecognitionModels.swift` with data-model.md `RecognizedTextLine.text`, `RecognizedTextLine.box`, `RecognizedTextLine.characterBoxes`, `TextSelection.anchor`, and `TextSelection.focus`, including the limits of §4. T061 passes
- [X] T067 [US3] Implement text recognition in `Sources/ImageViewerDecoderService/ImageRecognizer.swift`, Korean before English, on the frame decoded from the file handle. T062 passes (FR-013, R10; depends on T059, T066)
- [X] T068 [US3] Add the text call of C7 to `Sources/ImageViewerCore/IPC/DecoderXPCProtocol.swift`, the helper's service object in `Sources/ImageViewerDecoderService/`, and `Sources/ImageViewerMacApp/IPC/IsolatedDecoderClient.swift`, on its own connection with a `60 s` limit and a check for a changed file. T063 passes (FR-019, FR-021; depends on T067)
- [X] T069 [US3] Implement `Sources/ImageViewerMacApp/App/RecognitionController.swift` (data-model.md §4 `RecognitionState`). T064 and T072 pass (FR-012, FR-015, FR-020; depends on T068)
- [X] T070 [US3] Implement `Sources/ImageViewerMacApp/App/RecognitionOverlay.swift`: marks, selection by dragging, `⌘A`, `⌘C`, and text readable by VoiceOver. T065 passes (FR-014, FR-023; depends on T069)
- [X] T071 [US3] Add "Recognize Text" (`⇧⌘E`) to `Sources/ImageViewerMacApp/App/ViewerCommands.swift` and the canvas menu, with `ko` and `en` strings in `Sources/ImageViewerMacApp/Resources/`. `MenuShortcutUniquenessTests` and `LocalizationParityTests` pass (depends on T070)

**Checkpoint**: Text recognition works without the QR command

---

## Phase 7: User Story 4 - Read QR Codes Safely (Priority: P3, ships in PR ③)

**Goal**: See what a QR code contains and decide what to do with it

**Independent Test**: Read a web-address code, a plain-text code, and an unsafe code, and compare the offered actions

### Tests for User Story 4 (write first, must fail) ⚠️

- [X] T073 [P] [US4] Write failing tests in `Tests/ImageViewerCoreTests/Domain/CodeActionTests.swift` for every row of C9, look-alike hosts, control and direction characters, and content above the display limit (SC-008)
- [X] T074 [P] [US4] Extend `Tests/ImageViewerMacAppTests/ImageRecognizerTests.swift` with failing tests for 20 QR images (rotated, small, several codes) and the enlarged second try (SC-007)
- [X] T075 [P] [US4] Write failing tests in `Tests/ImageViewerMacAppTests/QRCodeFlowTests.swift`: choosing one of several codes, copying the complete content, confirmation with Cancel as default, nothing opened without it (recorded at the system boundary), and no code found, and the code marks render while they grow, shrink, and become empty at once (Constitution III). Also: layout-bounds tests of the confirmation in `ko` and `en`

### Implementation for User Story 4

- [X] T076 [US4] Add data-model.md `RecognizedCode.content`, `RecognizedCode.displayContent`, `RecognizedCode.box`, and `CodeAction` to `Sources/ImageViewerCore/Domain/RecognitionModels.swift`. T073 passes (FR-017, FR-018)
- [X] T077 [US4] Add QR reading to `Sources/ImageViewerDecoderService/ImageRecognizer.swift` and its call to `Sources/ImageViewerCore/IPC/DecoderXPCProtocol.swift` and `Sources/ImageViewerMacApp/IPC/IsolatedDecoderClient.swift`. T074 passes (R11; depends on T076)
- [X] T078 [US4] Show codes in `Sources/ImageViewerMacApp/App/RecognitionOverlay.swift`, add `Sources/ImageViewerMacApp/App/QRConfirmationOverlay.swift`, and hand the address to the browser through a narrow protocol in `Sources/ImageViewerMacApp/Platform/MacPlatformAdapters.swift`. T075 passes (FR-016, FR-017, R13; depends on T077)
- [X] T079 [US4] Add "Read QR Code" (`⇧⌘K`) to `Sources/ImageViewerMacApp/App/ViewerCommands.swift` and the canvas menu, with `ko` and `en` strings and VoiceOver text in `Sources/ImageViewerMacApp/Resources/`. `MenuShortcutUniquenessTests` and `LocalizationParityTests` pass (FR-023; depends on T078)

**Checkpoint**: All five stories work

---

## Phase 8: Polish & Finish pull request ③

- [X] T080 [P] Write the tests first and see them fail. Add checks to `packaging/verify/verify-repo-governance.py` with tests in `packaging/verify/test_verify_repo_governance.py`: no network entitlement in either entitlements file, and `Vision` imported only in `Sources/ImageViewerDecoderService/` (FR-019, FR-021)
- [X] T081 Update `CHANGELOG.md`, `CHANGELOG.en.md`, `docs/ROADMAP.md`, `docs/ROADMAP.en.md`, `docs/CAPABILITIES.md`, and `docs/CAPABILITIES.en.md`: recognition, and `019` as implemented (FR-025)
- [X] T082 Check steps 1–8 of "PR ③" in `specs/019-tabs-and-vision-tools/quickstart.md` in the packaged app, including no network connection (SC-009). Record results and the open manual checks M1–M3 in the Verification log of `specs/019-tabs-and-vision-tools/tasks.md` (depends on T071, T072, T079)
- [X] T083 After the last edit, run the full automated block of `specs/019-tabs-and-vision-tools/quickstart.md` and record it in the Verification log. No test skipped or weakened (depends on T080, T081, T082)

---

## Dependencies & Execution Order

### Phase dependencies

```text
Phase 1 → Phase 2 → Phase 3 → Phases 9–15 (US1, PR ①)  ─┬→ Phase 4 (US2) → Phase 5 (US5)   PR ②
                                                        └→ Phase 6 (US3) → Phase 7 (US4) → Phase 8 → Phase 16   PR ③
T123 → T124 (PR ④) → T128 (PR ③)        T131 → T132 → T133 → T135 → T134 (macOS 27) → T114 → T130 → T127 (PR ⑤)
T137 → T138 → T140 → T143 (PR ⑥, after PR ⑤) → T144 → T136 → T139 → T142 → T141 (PR ⑦)
```

- **US1** blocks every other story.
- **US2** and **US3** are independent of each other. If PR ③ is ready first, T064's hidden-tab case moves to PR ②.
- **US5** needs only US1 for a single window. Its tab rules need US2, so it follows US2.
- **US4** uses the helper connection and the overlay of US3.

### Within a story

- The proof task (T036, T059) comes first and can stop the pull request.
- Tests before implementation, Core types before app code, and the full automated run after the last edit.

### Tasks that share files

These never run at the same time: T003, T004, T011, T012, T013, T026, T030, T049, T084, T090, T092, T093, T095, T097, T098, T099, T100, T104, T105, T106, T109 (`ImageViewerApp.swift`); T048, T051, T052, T055 (`WindowCoordinator.swift`); T028, T053, T055, T071, T079 (`ViewerCommands.swift`); T084, T085, T086, T088, T090, T091, T092, T093, T095, T097, T098, T099, T100, T101, T103, T104, T105, T106, T108, T109, T110, T112 (`SessionFileChangeTests.swift`); T049, T085, T091, T097, T098, T099, T100, T101, T103, T104, T105, T106, T108, T109, T110, T111, T112 (`SharedFileChanges.swift`); T086, T092, T097, T099, T100, T103, T104, T106, T108, T109, T110 (`SelectionController.swift`); T097, T100, T103, T104, T106, T109 (`FolderChangePerfTests.swift`); T026, T105 (`GalleryNavigationModel.swift`); T108, T109, T110, T111, T112 (`ContainerScanCoordinator.swift`); T025, T109 (`GalleryBrowserModel.swift`); T050, T112 (`ThumbnailBrowserView.swift`).

In Phase 16: T115, T116, T117 (`QRCodeFlowTests.swift`). T114, T116 (`ko.lproj` and `en.lproj` `Localizable.strings`); T114, T123 (`WindowRestoreTests.swift`); T115, T118, T130 (`ImageViewerApp.swift`, `RecognitionFlowTests.swift`). The open tasks run after the pull request for `macOS 27`, in the order T114, T130, T127.

In Phase 18: T136, T137, T139, T142 (`ImageViewerApp.swift`); T136, T138, T139 (`GalleryNavigationModel.swift`); T136, T142 (`ko.lproj` and `en.lproj` `Localizable.strings`); T141, T143 (changelogs); T139, T140 (`HiddenTabTests.swift`); T139, T142 (`SessionFileChangeTests.swift`). They run one after another, in the order given there.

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

1. Phases 1–3 and 9–15 (T001–T035, T084–T113): independent windows. This fixes a defect users can see today.
2. Stop, check the packaged app, and open PR ①.

### Incremental delivery

1. PR ② adds tabs, restoring, and Always on Top.
2. PR ④ shortens the checks, then PR ③ adds text and QR recognition.
3. Work on the next pull request continues while the checks of the previous one run.

## Verification log

Filled in by T001, T014, T034, T035, T057, T058, T082, T083, T089, T094, T096, T102, T107, T113–T118, T119, T123, T124, T125, T127, T128, T129, T130, T132, T134, T135, T141, and T143.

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
- **T104–T106, T108–T110** (after the fourth and fifth convergence): the tests of each task were seen failing for the
  expected reasons before its fix. For T105, the cases of a later opening, the history, and a failed folder opening were
  tested against stubs; its other cases had failed as probes on the older code. Notes on the code:
  - The archive opening moved from `ImageViewerApp.swift` to a new file,
    `Sources/ImageViewerMacApp/App/ArchiveOpeningController.swift`, which the task did not name.
  - A change made while the cards are listed is applied to that listing too, or the folder is listed again, up to three
    times.
  - Details of files that are gone are hidden, not copied: copying them for 10,000 files blocked the main actor for up to
    108 ms.
  - The first use of a filter with 10,000 files blocked it for about 200 ms, because all names were folded for a text
    search. The older measurement took the best of three and missed it. Names are now folded only for a text filter.
  - Longest main-actor block (debug build, 10,000 items): batch in the window itself 78 ms, removal of selected items
    73 ms, open prompt with Undo step 59 ms, subfolder option 51 ms, Undo from a listed subfolder 65 ms, tag filter 40 ms.
- **T111** (found in T107): the tests failed first for the expected reasons; two of them guard behavior that already worked.
  Repeated runs of the first version then failed now and then: a worker of the background fill ended when there was nothing
  to do, and one slow reply then kept the other one from starting the new job. The workers are now counted one by one, and
  the test makes this case happen every time; ten runs in a row passed.
- **T107 packaged app** (own bundle ID, sandboxed, disposable files). Steps 26 and 28 were checked after T111, the last
  source edit, and the others before it; T111 changes only the pictures on folder cards and the background fill of cards:

| Step | Result |
|------|--------|
| 4, 5 | Pass |
| 15 | Pass: the new folder had the typed name and was highlighted; both images were back |
| 16 | Pass: the prompt closed with the missing state, and the app asked for the password again after Undo |
| 17 | Pass with "Open…" for the Trash and the New Folder prompt: no file moved |
| 18 | Pass: the fourth image stayed, the other image returned, and the Rename prompt closed with a message |
| 19 | Pass: Undo did nothing while `A` was missing; then `A` returned at the fourth image, and at last the other image |
| 20 | Pass: asked again with one image, and Undo gave the message. Compared by file contents |
| 23 | Pass: no selection after the Trash and after the new folder appeared |
| 24 | Pass: only the highlighted current image moved; the renamed image stayed |
| 25 | Pass: both windows showed the image in the subfolder, then at its old place, once each |
| 26 | Pass with five pairs of folders: both windows were equal to the folder on disk |
| 27 | Pass: no red tag on the renamed image in either window, and no image found in `B`. A tag given outside the app was found by the filter |
| 28 | Pass: the card followed Trash, Rename, and both Undo steps, with the pictures in order. The tenth image was renamed instead of the last one |

  **Not checked by hand**: dropping a folder into the window in step 17, the cases of T105 that fall into the reading of an
  archive (too short to hit; an archive with 10,000 entries opened in about 1 s, so the notice did not appear either),
  sound, and VoiceOver. `SessionFileChangeTests` covers the first two and the notice.
  **Known limit, the same on `main`**: files of listed subfolders show no tags and dates that they got outside the app.
  **Found, fixed apart from this pull request**: with subfolders listed, images with equal names in different folders could
  show each other's thumbnail, because `ThumbnailCacheKey` kept only the file name. `main` has the defect as well, and
  pull request #29 fixes it.
- **T107 final run**: 540 tests passed (5 + 222 + 313); TSan and ASan 540 each, no data race or memory error;
  governance unit tests and audit passed; packaging passed, and no file under `packaging/` changed. The timing tests ran last.
  Longest main-actor block with 10,000 items (budget 100 ms): Trash and Move 93 ms, menu Trash 88 ms, batch in the window
  itself 82 ms, removal of selected items 77 ms, Undo from a listed subfolder 65 ms, open prompt with Undo step 63 ms.
  No source or test file changed after this run.
- **T112**: the tests failed first for the expected reasons. The test for a late reply first did not show the defect, because
  the file was read only after it had changed; it now keeps the main actor until the files are read.
- **T113 packaged app** (own bundle ID, sandboxed, disposable files), from the code with `main` merged (#27–#29):

| Step | Result |
|------|--------|
| 4, 5 | Pass |
| 11 | Pass: asked again with two images |
| 13 | Pass for a video opened alone: missing state, and the video returned after Undo |
| 14 | Pass: the player disappeared in both windows, and the video returned after Undo |
| 20 | Pass for the first part: asked again with one image, and the image that took the name stayed. Compared by file contents |
| 23 | Pass: no selection after the Trash and after the new folder appeared |
| 26 | Pass with five pairs of folders |
| 28 | Pass; the ninth image was renamed instead of the last one |
| 29 | Pass: every card had the duration of its own video in both windows, also after a folder was trashed and restored |

  Pictures of equal names in listed subfolders were right as well (#29). Steps 4, 5, 11, 20, and 26 were checked after the last
  source edit, the others before it; that edit changes only how a batch is prepared.
  **Not checked by hand**: sound (the clips have none), VoiceOver, and dropping a folder into the window.
- **T113 budget**: on an idle machine a Trash of 10,000 items held the main actor for 88 ms, and once for 131 ms (budget 100 ms).
  The Undo records are now made off the main actor, and the confirmed items are compared in one pass: Trash 55 ms, Move 30 ms,
  menu Trash 72 ms in five runs. `SessionFileChangeTests` covers a question whose list got another order meanwhile.
- **T113 final run** (with `main` merged): 551 tests passed (5 + 223 + 323); TSan and ASan 551 each, no data race or memory
  error; governance unit tests and audit, packaging, and the bundle check passed; no file under `packaging/` differs from `main`.
  The run before it failed one test under TSan: "An older listing does not bring the details of another file back" (T109) set
  the file dates after its windows had opened and gave the listing 150 ms. It now sets them before, still fails with the
  defect put back, and passed two more TSan runs of the app tests. No source or test file changed after this run.

### PR ② Tabs, restoring, Always on Top (branch `019-tabs-restore-ontop`)

- **Timing tests** (before T036, by the user's decision): one CI run of pull request ① failed because Undo of New Folder with
  10,000 items blocked the main actor for 343 ms (CI limit 300 ms). Another run of the same commit passed with 88 ms, and an
  idle Mac measures 51–58 ms, so the machine had stalled. `SelectionPerfTests` measured only once. It now repeats the whole
  scenario with new files, up to three times, and judges the shortest block, as `FolderChangePerfTests` does. The limits and the
  other checks are unchanged, and a test proves that code that blocks every time still fails.
- **T036** (packaged app, own bundle ID, disposable copy of the code with tabbing on and a temporary menu item): pass, see
  research.md R2. The branch itself has no temporary change.
- **Tests and code together** (T040–T056): the interfaces did not exist before, so most tests were written with the code instead
  of failing first. Each rule was then broken on purpose in a copy of the code, and the tests failed: hidden tabs (6 changes),
  restoring (4), Always on Top (2), and order, record, loading, title, and place of tabs (5). One change to Always on Top was not noticed at first, and a test
  for a tab that joins from the left was added. The canvas test of the memory fix below failed before the fix.
- **T057** (packaged app, own bundle ID, disposable files; steps 1–14 of "PR ②"): pass, with these remarks.
  - Step 9 failed first: ten tabs with photos of 6,000 × 4,000 pixels needed 347 MB more than one (179 MB to 526 MB). Hidden tabs
    kept the screen buffers of their canvas, about 15 MB each, and the small picture was made through a full copy of 92 MB. After
    the fix: 180 MB to 292 MB, that is 112 MB more (SC-003 allows 150 MB). Steps 9, 11, and 13 were done with the fixed app, the
    others before the fix.
  - Step 3: the clip had no sound. A hidden video stood still for more than 8 s and went on from the same position.
  - Steps 4 and 14: tabs were moved with the Window menu commands of macOS (Move Tab to New Window, Merge All Windows). Dragging a
    tab with the mouse was not possible with the test tool and is **not checked**. Merge All Windows left one hidden tab in its
    own window. Plain AppKit windows without any code of this app do the same.
  - Step 8: read from the window list of the system: level 3 (floating) for every tab, also after fullscreen, and 0 when off.
  - Step 10: 41 tabs with a location and 2 empty ones were open. 40 returned, with the notice "복원하지 못한 이전 탭: 1개".
  - Steps 10 and 11 opened folders with the `open` command, which sends the same request as Finder.
  - The Settings window is 1,122 pt high and does not fit a small screen. Pull request #32 fixes that (merged into this branch, see below).
- **T058, first run** (at `a275c85`): 238 core, 351 app, and 25 timing tests, governance, and packaging pass. TSan and ASan
  report no race and no memory error, but one test fails in both: `FolderPreviewTests` "The pictures keep the order of the files",
  whose held decoding runs into the 15 s limit of the app on a slow run. Pull request #32 corrects that test. T058 stayed open
  until `main` with #32 was merged into this branch.
- **Merge of `main` with #32** (`bdd63d7`): four conflicts. The new menu items, notices, and tab settings follow the language
  setting at once, as #32 requires, with tests in `LanguageSettingTests`.
- **T058** (at `8728bd6`; only this document changed afterwards): pass. 238 core, 367 app, and 25 timing tests, no skipped test;
  the same tests under TSan and ASan without a report; governance; packaging. One earlier run failed because another boundary hint
  test missed the 2 s limit of the real clock. A slow test clock gave the same failure. All tests that share this model helper
  now use the test clock.
- **Merged app** (packaged, own bundle ID): changing the language to English changed the Settings window, the File, View, and
  Window menus, and the new items at once. The Settings window fits the screen and scrolls. Always on Top covered every tab (level
  3) and was off after a restart. Restoring returned three of four tabs, and the notice named the one whose folder was gone. Ten
  tabs needed 113 MB more than one (179 MB to 292 MB).
- **First CI run of pull request #33**: `TabPerfTests` failed in the normal test step: 0.93 s, 5.1 s, and 6.2 s for a change of 10,000
  items with a hidden tab (CI limit 0.3 s). The code is not that slow (0.07–0.08 s alone). Swift Testing runs suites side by side in
  one process, and the measurement also contained the files that the two other timing suites prepared on the main actor. T058 had
  missed it, because it ran the timing suites in a process of their own, unlike CI and the commands of quickstart.md. One run of
  everything in one process failed on this Mac too (0.27–2.6 s). The three timing suites now take turns (`TimingTurn`) and wait for
  quiet before each measurement. No limit changed. Two such runs passed afterwards, with 0.076–0.078 s. TSan and ASan passed
  in the same way, each with all 630 tests in one process.
- **Second CI run of pull request #33** (`7a14a14`): the timing suites passed. The T108 test about overlapping card listings failed
  at one of its 32 steps, because it waited only 3 s instead of the usual 60 s. The cards are listed on a background thread, and
  other tests can keep all of them busy on a small runner. Holding every background thread for 3.5 s at a time gave the same
  failure, and the usual wait passed with the right cards. The code always starts a later listing after an Undo, so nothing in the
  app changed. All waits of 3 to 20 s use the usual limit now. With six busy loops beside the tests, every functional test
  passed, and only timing tests missed their limits.
- **Third CI run of pull request #33** (`d778689`): one of two equal runs passed completely. The other failed under ASan: a change of
  10,000 items with a hidden tab held the main actor for 1.04–1.3 s in all three attempts (limit 1 s with a sanitizer). This was the
  app: every tab on the folder was told in one go. With five hidden tabs an idle Mac needed 170 ms (limit 100 ms). The result
  of a large batch now reaches the sessions one by one, visible ones first, while the operation still holds the lock, and each session works out the removed
  items once instead of three times. The test covers five hidden tabs now and measures 50 ms. Two tests failed before the change:
  this one, and one that watches the windows while they are told. `FolderChange` is compared with the plain rule in 2,000 random cases.
- **Local TSan run after this change**: the test of the subfolder option (T097) failed with 1.1–3.1 s (limit 1 s), although that code had
  not changed. Alone it needs 0.17 s under TSan, twice. The functional suites were still running, and waiting 45 s for quiet was too
  short. An attempt over its limit does not count any more when other tests keep the main actor busy right after it, for at most 5
  minutes. In a quiet process three slow attempts still fail. A test covers this rule and fails without it.
- **Fourth CI run of pull request #33** (`1ebe24a`): all timing tests passed. Under ASan an older test got its first thumbnail not
  within 60 s, and simple tests beside it took 50 s and more. About 390 app tests start at once and mostly wait for the one main actor.
  By the user's decision CI, README, CONTRIBUTING, and quickstart.md now run one test at a time (`--no-parallel`). No test was
  removed and no limit changed. On this Mac: 167 s instead of 147 s, and the slowest test takes 10 s instead of 42 s. All 633 tests
  pass this way in the normal, TSan, and ASan steps.
- **Packaged app** after this change: 700 files were moved to the Trash with three tabs on their folder. The other tabs were empty at once, and
  after `⌘Z` all 700 files were back in the folder and in every tab.
- **Timing and memory tests**: `TabPerfTests` counted the memory of the whole test process and failed once (264 MB) while other
  suites ran in it. It now counts the pictures that the tabs hold, and SC-003 is measured in the app (step 9). One boundary hint
  test used the real clock with a 2 s limit and failed once on a busy machine. It now uses the test clock.

### PR ④ Checks of a pull request (branch `ci/019-local-full-check`)

- **T123** (2026-12-25, development Mac, commit `7a8ba4f`): `packaging/verify/local-check.py` passes in 9.0 min. 635 tests ran once in each of the three variants, none was skipped, and
  every limit was met at the first attempt. Values are in research.md R16, the whole record in the pull request.
  - The first run failed in the command itself and not in the app: the test tool writes the names of nested suites with a dot in its report and with a slash in its list. The
    comparison now knows both, with a test, and the whole run was repeated.
  - The three moved limits are in `WindowRestorePerfTests`, `TagFilterPerfTests`, and `ViewLockPerfTests`, with the same limits. What the old tests check besides the time stayed there.
  - Tried on purpose: a changed tree is refused, and a broken test is reported by name. Not checked: the MacBook Neo, and the part for text recognition, which has no tests here.

- **T124** (2026-12-25, development Mac, commit `47bd392`): the full run passes in 9.6 min, with 635 tests in each variant.
  - **Close to a limit**: restoring 20 tabs took `593 ms` at the first attempt and `498 ms` at the second, with a limit of `500 ms`. The test allows three attempts. No code of
    the app changed since the run of T123 (`459 ms`), so this is the spread of the value and not a new defect. It has no reserve (plan.md, Risks). Every other limit was met at the
    first attempt.
  - The governance check reports 15 errors for the workflows before this change and none for the new ones. 16 new tests break one rule each in a copy of the real workflows.
    It also reports two cases that the task did not name: a required job with a condition, because GitHub counts a skipped job as passed, and timing tests in a workflow.
  - Checked only by reading and by the governance check: the sanitizer jobs on `main`, which first run after the merge, and `release.yml`, which first runs for the next release.
    That fetching a tag that does not exist fails was tried with `git`, not in a run of the workflow.

### PR ③ Recognition (branch `019-text-qr-recognition`)

- **T059** (disposable packaged copy, own bundle IDs, entitlements unchanged): pass. Text recognition runs inside the real helper.
  First run 16.7 s, later runs 0.20–0.48 s, every line correct. Numbers in research.md R12.
- **T062** found two things. Vision gives a space an empty box in the corner of the picture; it now gets the place between its
  neighbors. And the app itself showed photos with EXIF orientation 6 and 8 upside down and 7 as an empty picture, since `008`:
  the old test compared only the size. All eight orientations are now compared with the picture that macOS makes.
- **T072** found that Vision returns nothing for small text in a large picture, such as 13-pixel text in a 1,920 × 1,080
  screenshot. Such pictures are now read in overlapping tiles as well (research.md R10, `RecognitionTiles.swift`, with tests in
  `ImageRecognizerTests.swift`).
- **T125** (packaged copy, own bundle ID, entitlements unchanged, 2026-12-24, development Mac): pass. With the browser named, all three addresses opened in the
  default browser, two of them of sites with an installed app. The call used today started Numbers and ChatGPT instead. Details and what was not checked are in research.md R13.
- **T074** found the same for QR codes: small codes in a large photo were missed, or only some of several were found. They are
  now read in tiles as well, and in enlarged parts when there is none (research.md R11).
- **T082** (packaged app, disposable copy with its own bundle ID, disposable pictures, background control):

| Step | Result |
|------|--------|
| 1 | Pass: "Recognizing text…", then "Preparing text recognition…" after `3 s`, `Esc` ends it, and a second try gives four lines |
| 2 | Pass: all lines of the Korean and English picture, selection by dragging across two lines. All 50 lines of a 1,920 × 1,080 screenshot with 13-pixel text. Copy was not pressed, because it would replace the clipboard of the user; a test with a private pasteboard covers it |
| 3 | Pass: zoomed and moved, fitted, and turned by 90° |
| 4 | Pass: marks go away with the next image. A late answer is covered by `RecognitionFlowTests` |
| 5 | Plain archive: pass. Encrypted archive: the password field accepts no automation, so a person has to look; `ImageRecognizerTests` and `RecognitionFlowTests` cover it. Both commands are off while the password prompt is open |
| 6 | Pass: three codes marked and chosen one by one. Only the web address offers "Open in Browser…", not `javascript:` and not an address with a password. "No QR code was found." for a picture without one |
| 7 | Pass: the question shows the site and the complete address, `Return` cancels, and no browser opens |
| 8 | Pass: no socket of the app or the helper in 787 samples over all steps. No recognized text in the container of the app or in the system log |

  Found and fixed: VoiceOver read the marks as dimmed. Open for a person: M1 VoiceOver, M2 tab dragging with a real mouse, M3 real
  photos and scans, recognition in an encrypted archive, and opening an address in the real browser.
- **T083** (2026-12-24, after the last change of the code, one test at a time as in CI): 708 tests passed in a normal run (187 s), with
  the thread sanitizer (348 s), and with the address sanitizer (276 s), none skipped. Governance tests and checks passed, and
  packaging succeeded with unchanged entitlements. Only documents changed afterwards.
- **CI of the pull request** (#35): two differences to this Mac. Its Swift 6.3 refused a test that calls a function with the name of a later
  local variable. And its virtual machine recognizes with the CPU only: the 12-megapixel page of T072 took `10.3 s` at best instead of
  `1.1 s`, over the limit of `9 s` for CI. With the approval of the maintainer the time limit of this one test is `30 s` in a virtual machine. On a
  Mac it stays `3 s` (SC-005), and the `100 ms` limit for the main actor is unchanged everywhere, so SC-005 has to be checked on a Mac.
  The thread sanitizer there also showed a fault of the app: the timer of a cancelled recognition ran until its connection was closed, and
  could show the progress of the next one too early. It now stops at once, with a test that closes a connection slowly. After this change
  708 tests passed again on this Mac in a normal run (213 s), with the thread sanitizer (389 s), and with the address sanitizer (279 s).
- **T128** (2026-12-25, development Mac, commit `480534b`): the branch has `main` with pull request ④, and the full run passes in 9.9 min. 710 tests ran once in each of the three
  variants, and every limit was met at the first attempt.
  - Text recognition is now part of the run: 19 tests in `11 s`, `29 s` (TSan), and `17 s` (ASan), one variant after another, without `e5rtError`.
  - The `30 s` for a virtual machine are gone. A 12 MP page took `885 ms` with the original limit of `3 s`, and the main actor was blocked for `6.9 ms` (limit `100 ms`).
  - Restoring 20 tabs took `383 ms` (limit `500 ms`). It needed a second attempt in the run of T124, so this value does not show a reserve (R16).
  - Only `verify-repo-governance.py` had to be merged by hand. It checks both the recognition boundary and the division of the checks.
  - Not checked: the MacBook Neo. T115–T118 were still open then, so T119 needs a new full run on the last commit.
- **T115–T118** (2026-12-25, development Mac, commit `f96e82f`): each test was written first and failed, then the code was changed.
  - T115: every case without a picture now goes through `showNoPicture()`. The same defect was found for a video: a decode of the image before that ended late brought its picture back.
    An archive without images is refused when it is opened, as a damaged one is. The tab stays where it was, so it keeps its picture and result; the contract C8 and the
    quickstart said otherwise and are corrected.
  - T116: for the bytes `FF FE 80 00 9C 41` Vision gives no string but the data of the code, so a code that was read can be told from one that was not. Such a code is counted once over all parts of a picture.
    Beside readable codes both messages are one announcement, because a second one cuts the first one off.
  - T117: tested at the system boundary with a chosen application, none, and a late failure. The call itself was measured in the packaged app in T125; the final code was not run there yet.
  - T118: the test holds the loop exactly between its two last steps. Before the change the next frame appeared under the marks of the one that was read.
  - Full run on `f96e82f`: PASS in 10.1 min, 717 tests (recognition 20, timing 30, others 667) once in each of the three variants, every limit met at the first attempt. A 12 MP page took `895 ms` (limit `3 s`), and restoring 20 tabs `358 ms` (limit `500 ms`).
  - Not checked then: the packaged app (quickstart PR ③, steps 9–12) and the MacBook Neo. T119 did both, below.
- **T119, the part on the MacBook Neo** (2026-12-25): every time and memory limit met at the first attempt in all three runs, 717 tests passed, and 719 with T129 (`732dae0`). Values, the six
  steps in the packaged app, and what was not checked are in [measurements/](./measurements/). Least reserve: restoring 20 tabs `403–463` of
  `500 ms`, ten tabs of large photos `141–147` of `150 MB`.
- **T119, the full run** (2026-12-25, development Mac, `c0ae1b7`, the last change of the code): PASS in 9.6 min, 719 tests (recognition 20, timing 30, others 669) once in each of the three
  variants, every limit met at the first attempt. A 12 MP page took `909 ms`, restoring 20 tabs `373 ms`. The checks of GitHub passed on the same commit. The record is in pull request #35.
- **T119, the packaged app** (2026-12-25, development Mac, the package of that full run as a disposable copy with its own bundle ID, entitlements unchanged, disposable pictures, light
  appearance, background control):

| Step | Result |
|------|--------|
| 2 | Pass: all four lines of the Korean and English picture marked, selection by dragging across two lines, the button changes to "Copy Selection". Copy was not pressed, because it would replace the clipboard of the user |
| 4 | Pass: with the next image during "Preparing text recognition…" the message went away at once, and no old result came within `8 s` |
| 5 | Plain archive: pass. Encrypted archive: not checked, the password field accepts no automation |
| 6 | Pass: three codes chosen one by one. Only the web address offers "Open in Browser…", not `javascript:` and not an address with a password. "No QR code was found." for a picture without one |
| 7 | Pass: `Return` cancels, and Chrome had no new tab |
| 9 | Pass: for the empty folder and the encrypted archive the old picture, marks, and text went away, and the message of the empty folder can be read. The archive without images was refused with a message, and picture and result stayed. Found: T130 |
| 10 | Pass: the notice, without Copy or Open. Beside a code with text that one is offered as usual, and the notice appears as well |
| 11 | Pass: `https://example.com/` was loaded in Chrome, the default browser. `https://numbers.apple.com/` opened there as well and was sent on to a page of the App Store by the site; Numbers, which is registered for it, was not started |
| 12 | Pass: three times on a picture with eight frames of `0.4 s`. The frame stood still for at least `1.7 s` with its own text marked, and went on after closing |

  - A menu command that goes to another window than the front one, as noted on the MacBook Neo: seen again, and caused by the control of the app. The command goes to the window that was captured last, which
    becomes the main window first. After a capture of the front window it went there.
  - Not checked: Copy with the real clipboard, recognition in an unlocked encrypted archive, VoiceOver, and real photos and scans. These need a person. Steps 1, 3, and 8 were checked in T082 and not repeated.
- **T129** (2026-12-25, MacBook Neo): the test failed first with a contrast of `1.0` to 1 in the light appearance. After the change the message of an empty folder was
  seen in the packaged app in the light appearance.

### PR for `macOS 27` (2026-12-25, development Mac, `macOS 27.3.1`)

- **T131–T133**: against the old state (`b72d5aa`) nine tests of `test_verify_repo_governance.py` and all three of `test_render_release_notes.py` failed, and the bundle check refused
  the old package (`26.0`). The release notes were changed before their test had run, so its failure was confirmed afterwards on a copy of the old state. After the change all 65 tests of the checks pass.
- **T134**, commit `a59a1ae`: the full run passes in 10.5 min. 719 tests ran once in each of the three variants, and every limit was met at the first attempt. Restoring 20 tabs
  delays the first image by `371 ms` (limit `500 ms`). In the packaged app, `LSMinimumSystemVersion` and the `minos` of the binary are `27.0` for app and helper. It opened a
  picture, and text recognition found both of its lines, one Korean and one English.
- **T132**: every GitHub job runs on `xcode-27`. There the 8 tests that need the accurate text recognition failed, because `macOS` cannot prepare it on that image. Choosing the CPU
  or the GPU gives the same error (R17). T135 decides what follows.
- **T135**: the new tests of the checks failed first. The 8 tests moved without a change of what they check. On commit `a98b75d` GitHub passes the build, 682 functional tests, packaging, and the
  launch check ([run 51718639852](https://github.com/Ezenitac-AiService/ImageViewer/actions/runs/51718639852)). With the 8 tests and the 30 timing tests that are all 720.
- **T134, repeated after T135**, commit `a98b75d`: the full run passes in 9.7 min. 720 tests ran once in each of the three variants, also the 8 that GitHub leaves out, and every limit was met at
  the first attempt. Restoring 20 tabs delays the first image by `401 ms` (limit `500 ms`). T135 changed no code of the app, so the check of the packaged app above stays valid.
- **Not checked**: the MacBook Neo, and the refusal to start on `macOS 26`, because no such Mac is available.

### PR ⑤ (2026-12-25, development Mac, `macOS 27.3.1`)

- **T114**: the two tests with real files without permission (a folder, an archive, and a single file, for `⌘⇧T` and for restoring) failed first: each location opened an empty tab, and no notice came. The tests
  with locations that never answer were written together with the code that they inject into, so they were not seen failing against the old code.
- Checked with injected locations: 40 that never answer, a front tab without an answer, an answer after the limit, the same location asked for twice, a deleted folder beside a volume that is not connected, and a
  quit during the checks. All 700 functional tests pass once in the plain variant.
- Restoring 20 tabs delays the first image by `349`, `356`, and `337 ms` before the change and by `346`, `324`, and `318 ms` after it (limit `500 ms`, all at the first attempt). With 39 of 40 locations silent the
  first image comes `17–28 ms` later than without restoring, and the main actor is then blocked for at most `8 ms` (limit `100 ms`).
- A small sandboxed program could read the name and identifier of a connected disk image, on which the app relies to tell a deleted folder from a volume that is not connected.
- Older tests that expected a tab to show its location at once now wait for the answer, because the check no longer runs on the main actor.
- The 56 tests of the affected suites also pass with Thread Sanitizer.
- **T130**: the test failed first, because the message of the refused archive was still there after the empty folder had opened. It goes away now, and a folder that cannot be read keeps the old folder and shows its own
  message. All 701 functional tests pass once in the plain variant.
- **T127, packaged app** (commit `206bcc9`, disposable copy with its own bundle ID, disposable pictures, background control):

| Step of PR ② | Result |
|------|--------|
| 2 | Pass: one tab closed, reopened at its place with its picture |
| 5 | Pass: 2 windows × 3 tabs, their order, and the second image of the front tab returned |
| 10 | Pass: 40 of 41 tabs returned with the front one, and the notice gives `1` |
| 12 | Pass: a front tab at the same folder; an empty start view from a window with nothing open |
| 15 | Pass: "“Locked” cannot be opened" (in Korean), no new tab; the second time the tab closed before it |
| 16 | Pass: the other two tabs returned, and the notice gives `1` |
| 17 | Pass, with three tabs instead of two: the start connected nothing and gave no notice. When the tab was shown, macOS connected the image and it opened, also after the image file was renamed. With the image file gone the tab said that the folder is not reachable now, and it opened after a copy of the image was attached |
| T130 | Pass: the message of a broken archive went away when the empty folder beside it opened |

  A tab that is chosen by automation while the window is covered and the app is in the background stays empty until the window becomes key. A person cannot reach this state with the mouse, because the click makes the window key.
- **T127, full run and GitHub** (commit `881c991`): the full run passes in 10.7 min. 732 tests ran once in each of the three variants, and every limit was met at the first attempt. Restoring 20 tabs delays the
  first image by `344 ms`. "Build, Test & Package" and "Governance Audit" pass on the same commit. The record is in the pull request (#39).
- **T127, MacBook Neo** (commit `881c991`, run by the maintainer, [record](./measurements/macbook-neo-881c991.md)): 732 tests pass, and every limit was met at the first attempt. Restoring 20 tabs delays the first
  image by `412 ms` (limit `500 ms`; `403`, `418`, and `463 ms` in the three runs before T114), so no task for a faster start is needed. 39 silent locations delay it by `24.1 ms` and block the main actor for at most
  `18 ms`. Four other apps were open. These are single runs, so they do not show whether T114 made the start faster or slower. The steps by hand of the earlier record were not repeated.
- Only documents changed after `881c991`.
- **Not checked**: a real network volume, because none is available.

### PR ⑥ (2026-12-25, development Mac, `macOS 27.3.1`)

- **T137, T138, T140**: the tests failed first, except the one for the arrow keys after a prompt was closed, which was written after the change.
- **T143, full run and GitHub**: the full run passes in 11.3 min on `1e1ddfa`, whose last code commit is `7958f4f`. 740 tests ran once in each of the three variants, and every limit was met at the first attempt.
  Restoring 20 tabs delays the first image by `386 ms` (limit `500 ms`; `344 ms` in the full run of PR ⑤, both single values). On GitHub "Build, Test & Package" passes on `7958f4f` with all new tests, also those that read
  the accessibility tree. The record is in the pull request (#42).
- **T143, packaged app** (code of `7958f4f`, disposable copy with its own bundle ID, disposable files, Korean). Steps 3 (`Tab`) and 4 of "PR ⑥" and step 11 of "PR ③" were done in the front app, the others with background control:

| Step | Result |
|------|--------|
| PR ③ 6 | Pass: four codes with paging, a small code, text and `javascript:` with Copy and Close only, and the notice for a code that is not text |
| PR ③ 7 | Pass: `Return` cancelled, nothing opened |
| PR ③ 11 | Pass: `https://example.com/a/long/path?q=1` opened once in the default browser. A site whose own app is installed was not tried |
| PR ⑥ 1 | Pass: the items of T137, New Tab, and Reopen Closed Tab were off, Open… and Always on Top were on. The question stayed after a click beside it, and `Space` cancelled it without a slideshow |
| PR ⑥ 2 | Pass: the same during Rename and the Trash confirmation. `Esc` cancelled both, the confirmation also after a click beside it, and all items came back |
| PR ⑥ 3 | Pass, with a remark: the accessibility tree holds only the prompt, and afterwards the toolbar again. With keyboard navigation on, the mark goes through the field, Cancel, and Rename and appears nowhere else, but between Rename and the field the focus is once on the picture behind the prompt, without a mark. There the right arrow and `Space` did nothing, and `Esc` cancelled |
| PR ⑥ 4 | Pass: a folder dragged from Finder opened, the prompt with a typed name closed, and no file was renamed |
| PR ⑥ 5 | Pass: the old content stayed and no "Opened" came, neither after Cancel nor after the helper went on. The app reads the largest `.zip` it accepts (10,000 entries) too fast for the notice, so the helper was held still with a signal |
| PR ⑥ 6 | Pass: "damaged or not supported" (in Korean), the old content stayed, and no "Opened". Before the damage the same `.zip` was announced |
| PR ⑥ 7 | Pass: refused because the list is being updated, and the file stayed. The change came from another tab, because the app does not watch what Finder changes, and the folder had 46,000 files so that the update took about `2 s` |

  With keyboard navigation off, `Tab` in the Rename field leaves no control marked. The published `2.0.0-alpha.1` does the same.
- **Not checked**: VoiceOver with a person (M1), a site whose own app is installed (PR ③ step 11), and the MacBook Neo. The prompts for a new folder, for several files, and for an archive password were not opened by hand in
  steps 1–4; tests cover them.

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

## Phase 12: Convergence

**Purpose**: Gaps found in pull request ① after Phase 11. The main case of each task was reproduced with a test in a disposable
copy, except the failed opening of T105, which was found by reading the code. Complete this phase before pull request ①
merges and before T036. Write each test first and see it fail. Order of Phases 12
and 13: T104, T106, T105, T108, T109, T110, T107. T111 of Phase 14 comes before T107.

- [X] T104 [US1] CRITICAL: Take the items that the window itself trashed or moved, or that its Undo took away, out of its selection and its highlighted card. Today `executeMoveToTrash(target:persistRememberChoice:)`, `moveCurrentToFolder(destinationFolderURL:)`, `restoreUndoRecord(_:)`, and `performMultiItemUndo(_:records:groupFolder:)` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` leave them there, for example when a card is selected, the window shows that image in single view, and the image is trashed. The label "1 selected" stays, and another file that gets the name becomes the target: with `confirmBeforeTrash` off, the next Trash command moves that file without asking. The same happens with a card highlighted by the arrow keys, also after a batch, because `finishRelocation` in `Sources/ImageViewerMacApp/App/SelectionController.swift` does not update `browserSelectedID`. Apply every `FolderChange` of the window itself to its selection and highlighted card at once with `updateSelection(for:root:)` in `Sources/ImageViewerMacApp/App/SharedFileChanges.swift`, also when it is the only window, and in a window that shows one opened file; a renamed item keeps both under its new name. Also highlight the new folder after New Folder from Selection: today `confirmNewFolder()` in `Sources/ImageViewerMacApp/App/SelectionController.swift` sets `browserSelectedID` to the full path, but cards are identified by their path relative to the listed folder, so no card is highlighted and no file command has a target. Set the ID of the card, or nothing while subfolders are listed, because there are no folder cards then. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` for Trash and Move of the current image, for Trash of a single opened file whose card is selected, for a batch with a highlighted card, and for Undo of New Folder from Selection with the new folder selected, where the new folder's card is highlighted and is the target of file commands right after it was made (`018` contract C8), each with a selected and with a highlighted card where both are possible, and each followed by another item with the same name. That item is neither selected nor highlighted, and Trash with the confirmation off never moves it: it moves the current item, which the browser highlights, or nothing when there is none. Extend `Tests/ImageViewerMacAppTests/FolderChangePerfTests.swift`: a batch and its Undo of 10,000 selected items in the window itself stay within `PerfBudget.scaled(100 ms)` on the main actor. Add both fixes to `CHANGELOG.md` and `CHANGELOG.en.md`: `main` does not highlight the new folder either, and has the other defect with one window when the other file comes from Finder (FR-025). Per Constitution VII "Clear intent", spec Edge Case "Another file takes the name", C4, and data-model.md `FileWatch` (contradicts)
- [X] T105 [US1] Check again when an archive has been read, before it is shown, and give nothing up before that. Today `loadArchive(url:acquireSecurityScope:authorizedRoot:landing:selectedItemID:)` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` checks only before it starts to read. (1) A file operation that the window started meanwhile still runs: the archive replaces the folder, the Undo step of the folder arrives in the archive window, and `⌘Z` puts files of the folder into the list of the archive. While an archive is read, let `beginFileOperation()` in `Sources/ImageViewerMacApp/App/SharedFileChanges.swift` fail for that window with a new `ko` and `en` message that asks to wait until the archive is open, because `batch.busy` speaks of a file operation. Prompts can still be opened, so the T092 test "A prompt opened while an archive is read closes when the archive appears" stays unchanged; confirming one meanwhile moves nothing. Move and Copy are refused before the folder panel opens, and checked again after a folder was chosen, because the state can change while the panel is open. The block ends when the reading succeeds, fails, or is given up. (2) The user opened something else meanwhile: the archive replaces it. The last opening wins, and the older one changes neither the content, the folder access, the password, the Undo step, nor the Back/Forward history (`openContainer` in `Sources/ImageViewerMacApp/App/GalleryNavigationModel.swift`). (3) Another window trashed or moved the archive meanwhile, on a first opening or while it returns after Undo (`reopenLocation(at:)` in `Sources/ImageViewerMacApp/App/SharedFileChanges.swift`): the archive is shown as usable although it is gone. Follow it with a `FileWatch` while it is read, and show the missing-folder state of that archive instead (data-model.md `MissingLocation.currentItemID`). (4) The opening fails: the window still shows its old folder or archive, but `loadArchive` has already given up its folder access, its archive password, and the access that its Undo step needs, and `openFolder` its folder access. Take the new access beside the old one, and replace the old state only when the opening has succeeded. (5) A large archive is read for a long time and nothing says so. After `1 s` show a small notice with a Cancel button over the content, with `ko` and `en` text and a VoiceOver announcement; it blocks no browsing. Cancel ends the opening like a failed one, without an error message, and a location that is missing stays missing. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` with an archive transport that waits until the test lets it go on, for each case, for an encrypted archive, for a second archive opened while the first one is read, and for a failing folder and archive with a recording access registry, after which `⌘Z` and the old password still work, and for Move and Copy of the current image and of selected cards, where the panel is never asked for a folder. For the notice: none before `1 s`, shown afterwards, gone after success, failure, Cancel, and another opening, and it fits in `ko` and `en`. `LocalizationParityTests` passes. Add (1), (2), (4), and (5) to `CHANGELOG.md` and `CHANGELOG.en.md`; (3) needs several windows and cannot occur on `main` (FR-025). Per Constitution "Responsiveness at scale", FR-004, FR-005, FR-023, C4, and spec Edge Cases "Opening takes time", "Deleted current folder", and "Undo after closing" (contradicts)
- [X] T106 [US1] Show the window's own operation in its own list when subfolders are listed. Today a file moved or copied into a listed subfolder appears there in the other windows, but not in the window that moved it, until something else lists the folder again. After such a new listing, `⌘Z` adds the file at its old place, but `restoreUndoRecord(_:)` and `performMultiItemUndo(_:records:groupFolder:)` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` keep the entry in the subfolder, which no longer exists. Call `relistCurrentFolder()` in `Sources/ImageViewerMacApp/App/SharedFileChanges.swift` when the window's own operation adds files to a folder that it lists, also from `Sources/ImageViewerMacApp/App/SelectionController.swift`, and remove the items that Undo moved away from the list at once. The current item, the selection, and the Undo step stay as in T097. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` for Move and Copy of one and of several items into a listed subfolder, and for New Folder from Selection while subfolders are listed, each followed by Undo where there is one: every listed file exists, each is listed once, and with subfolders off the list does not change. In `Tests/ImageViewerMacAppTests/FolderChangePerfTests.swift`, Undo of 10,000 files moved into a listed subfolder stays within `PerfBudget.scaled(100 ms)` on the main actor. Add the fix to `CHANGELOG.md` and `CHANGELOG.en.md` (FR-025). Per FR-004, FR-005, and C4 (partial; depends on T104)
- [X] T107 [US1] After the last edit of T104–T106 and T108–T111, run the full automated block of `specs/019-tabs-and-vision-tools/quickstart.md`: tests, TSan, ASan, governance, packaging. No test skipped or weakened. Check steps 4, 5, 15–20, and 23–28 of "PR ①" in the packaged app on disposable files. The cases of T105 that fall into the reading of an archive are too short to hit by hand and are covered by tests; say so. If a source file changes afterwards, repeat the affected steps and the automated block. Record the results and what was not checked in the Verification log of `specs/019-tabs-and-vision-tools/tasks.md`, per Constitution VI "Packaged-App Check Before Merge" and "Traceability & Convergence Gate" (missing; depends on T104, T105, T106, T108, T109, T110, T111)

## Phase 13: Convergence

**Purpose**: Gaps found in pull request ① after Phase 12 was written, in the cards and in the details of files. The cases were
reproduced with tests in a disposable copy, except that a renamed file loses its own details, which was found by reading the
code. Complete this phase before pull request ① merges and before T036. Write each test first and see it fail. The order is given in Phase 12; T107 comes last and checks this phase as well.

- [X] T108 [US1] Never let an older listing of the cards win over a newer one. Today `rescan(folder:sortMode:previewStyle:)` in `Sources/ImageViewerMacApp/App/ContainerScanCoordinator.swift` drops its result when any other listing was applied since it started, so of two overlapping listings the one that ends first stays. When another window trashes two folders one after the other, the card of the second one stays (8 of 12 tries with 400 folders), and nothing removes it until the folder is listed again. Number the listings in the order in which they start: a result is dropped only when a listing that started later was applied, or when the window shows another folder. This holds for `receive(_:)` and `runRelisting()` in `Sources/ImageViewerMacApp/App/SharedFileChanges.swift` and for `refreshBrowserAfterFileChange()` in `Sources/ImageViewerMacApp/App/SelectionController.swift`. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` with 400 folders and a second change at different moments of the first listing: two folders trashed, a folder trashed and another one made, a folder trashed and brought back by Undo, and a color tag given to a folder while the cards are listed, which an older listing must not take away again; afterwards the cards equal the folder on disk in both windows. The budgets of `Tests/ImageViewerMacAppTests/FolderChangePerfTests.swift` still hold. The cases need two windows, so there is no changelog entry. Per FR-004, C4, and SC-010 (contradicts; depends on T106)
- [X] T109 [US1] Keep tags, size, and dates with their file. Today `entryTags` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` and `mediaInfo` in `Sources/ImageViewerMacApp/App/ContainerScanCoordinator.swift` are looked up by the name in the list only. A file that is renamed to the name of a trashed one shows the date, size, and tags of the trashed file, a renamed file loses its own, and an image of another folder with an equal name shows the tag given in the folder before, also in the tag filter, so that Select All and a file command can take the wrong files. Remove the details of removed files and move those of renamed ones for changes of the window itself and of others (`Sources/ImageViewerMacApp/App/SharedFileChanges.swift`, `Sources/ImageViewerMacApp/App/SelectionController.swift`), bring them back with Undo, and discard them when another location has been opened; an opening that fails keeps them (T105). Let the cards, the sort order, the filter, the sidebar, and the Info HUD read tags from one place (`Sources/ImageViewerMacApp/App/GalleryBrowserModel.swift`): today the filter knows only tags given in the app since it started, so a tag that the card shows is not found by it (`015` FR-002, `017` FR-008). Not part of this task: for files of listed subfolders the app reads no tags and dates, because the listing of the cards covers only the folder itself. `main` does the same; record it as a known limit in the Verification log. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` in both windows for Trash followed by Rename, for Rename and its Undo, for Trash and its Undo, for another folder with equal names, and for a tag that a file had before it was opened. In `Tests/ImageViewerMacAppTests/FolderChangePerfTests.swift`, with 10,000 files and the tag filter on, turning the filter on and applying a change of 5,000 removed files each stay within `PerfBudget.scaled(100 ms)` on the main actor; `Tests/ImageViewerPerfTests/FilterPerfTests.swift` covers only the filter itself and still passes. Add the fix to `CHANGELOG.md` and `CHANGELOG.en.md`, because `main` has the same defects with one window (FR-025). Per FR-004, C4, and spec Edge Case "Details of a file" (contradicts; depends on T104, T108)
- [X] T110 [US1] Finish the order by capture date when files change meanwhile. Today every new listing calls `reset()` in `Sources/ImageViewerMacApp/App/ContainerScanCoordinator.swift`, which cancels the reading of capture dates and throws away the dates read so far. Only `runRelisting()` and a change of the filename sort order in the toolbar start it again, from the beginning, so when a folder is trashed in this or another window while the dates are read, the images are never sorted by capture date. Go on reading for the files that are still listed, read the dates of files that were added or came back meanwhile as well, keep the dates already read, and apply the order once, when all dates are there. A file that is added later is put in its place when its date is read. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` with a slow reply for the dates: a folder trashed in this window, in another window, several times in a row, and an image trashed and brought back by Undo meanwhile; the order is applied exactly once, and no date is read twice. Opening another folder still ends the reading. Add the fix to `CHANGELOG.md` and `CHANGELOG.en.md`, because `main` has the same defect with one window (FR-025). Per FR-001, FR-004, C4, and `017` Q22 (partial; depends on T108)

## Phase 14: Convergence

**Purpose**: A gap in pull request ① found in the packaged-app check of T107. T107 comes last and checks this phase as well.

- [X] T111 [US1] Keep the pictures on a folder card in order and up to date. Today `apply(preview:for:generation:)` in `Sources/ImageViewerMacApp/App/ContainerScanCoordinator.swift` adds each picture when its decode ends, and two run at once, so the same folder shows its images as 1-2-3-4 one time and 2-1-3-4 another time. A change inside the folder, made in another window or by a move of the window itself, does not reach the card of that folder. Put every picture in the place of its file, and after a `FolderChange` read only the folders in data-model.md `FolderChange.touchedFolders` again that have a card, with at most two decodes at once, from `Sources/ImageViewerMacApp/App/SharedFileChanges.swift`. The old pictures stay until the new ones are there, and pictures for an older state are dropped, also when the cards are listed again meanwhile. Test first in `Tests/ImageViewerMacAppTests/FolderPreviewTests.swift` with real images for replies in another order, an image that cannot be decoded, Trash, Rename, Move, and Undo in another window, a move of the window itself, an emptied folder, a slow reply for an older state, a change during a listing, and the other preview styles. The budgets of `Tests/ImageViewerMacAppTests/FolderChangePerfTests.swift` still hold. Add the order and the own move to `CHANGELOG.md` and `CHANGELOG.en.md`, because `main` has them with one window (FR-025). Per FR-004, C4, and spec Edge Case "Folder card previews" (partial; depends on T108)

## Phase 15: Convergence

**Purpose**: Gaps found in pull request ① after Phase 14. The two main cases of T112 were reproduced with tests in a disposable copy; the late reply and the removed folder were found by reading the code. Complete this phase before pull request ① merges and before T036. T113 comes last and checks this phase as well.

- [X] T112 [US1] Keep the duration on a video card with its file, and show it again after a new listing. Today `videoDurations` in `Sources/ImageViewerMacApp/App/ContainerScanCoordinator.swift` is looked up by the name in the list only. (1) `requestDuration(for:)` reads nothing when the name has a value, so a video that is renamed to the name of a trashed one shows the duration of the trashed video, in this and in every other window. (2) A reply for the trashed video that arrives late does the same. (3) With subfolders listed, the files of a folder below the first level that was trashed or moved elsewhere leave their durations behind for other files with the same path; once durations outlive a new listing, this holds for every folder. (4) Every new listing of the cards empties `videoDurations`, but `Sources/ImageViewerMacApp/App/ThumbnailBrowserView.swift` asks only when a card appears, so after a folder was trashed the video cards on screen show `--:--` until they are scrolled away and back. Let the duration leave with a removed file, also with a folder above it, follow a renamed one, and be there again after Undo, for changes of the window itself and of others (`updateDetails(for:)` in `Sources/ImageViewerMacApp/App/SharedFileChanges.swift` and `updateDetails(removed:renamed:added:operation:undone:)` in `ContainerScanCoordinator.swift`). Drop a reply that was asked for a file that is gone or has another name by now. After a new listing of the same folder, keep the durations of files that are still listed; a file whose duration is not known yet is asked for again while its card is on screen. Another folder starts with none. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` in both windows, with two playable videos of different length made at run time as in `Tests/ImageViewerMacAppTests/Support/GalleryFixtureBuilder.swift`: Trash followed by Rename, Rename and its Undo, Trash and its Undo, a folder with listed files, on the first level and below it, trashed elsewhere and replaced by another one with equal file names, and another folder with equal names. For the late reply, ask for the duration and trash and rename the files before the test suspends, so that the reply can only arrive afterwards. For (4), host the browser view in a window as in `Tests/ImageViewerMacAppTests/ThumbnailCancellationTests.swift`, trash a folder, once after the duration is shown and once while it is still being read, and see the duration without scrolling. The budgets of `Tests/ImageViewerMacAppTests/FolderChangePerfTests.swift` still hold. Add the fix to `CHANGELOG.md` and `CHANGELOG.en.md`, because `main` has (1), (2), and (4) with one window (FR-025). Per FR-004, C4, data-model.md `FolderChange`, and spec Edge Case "Details of a file" (partial; depends on T109, T111)
- [X] T113 [US1] After T112 and the last edit, run the full automated block of `specs/019-tabs-and-vision-tools/quickstart.md`: tests, TSan, ASan, governance, packaging. No test skipped or weakened. Check steps 13, 14, 23, 26, 28, and 29 of "PR ①" in the packaged app on disposable files, and every other step that the change turns out to affect. Record the results and what was not checked in the Verification log of `specs/019-tabs-and-vision-tools/tasks.md`, per Constitution VI "Packaged-App Check Before Merge" and "Traceability & Convergence Gate" (missing; depends on T112)

## Phase 16: Convergence

**Purpose**: Gaps found after pull request ③ was implemented. T120–T122 name corrections that were made during the verification of pull request ③ and until now stood only in the Verification log (Constitution "Traceability & Convergence Gate"). T114–T116 were reproduced with tests in a disposable copy; T117 and T118 were found by reading the code and the documentation of Apple. T129 was found on the MacBook Neo during T119, and T130 on the development Mac. T126 (a helper that ends itself) was withdrawn before it was started (R12); its number is not used again. T125 came first, because its result could have changed the plan; it passed. T123 and T124 change how pull requests are checked (Constitution `v6.0.0`) and follow. For T114–T118, write each test first and see it fail. T123 and T124 are pull request ④ if it is opened before 2026-12-25, and otherwise the first tasks of pull request ③. T114, T130, and T127 are pull request ⑤, after the one for `macOS 27`. All other tasks are done before pull request ③ merges, T119 last.

- [X] T120 [US3] Show photos with every EXIF orientation as macOS does. Orientation 6 and 8 were upside down and 7 was an empty picture, since `008` (found in T062). Fixed in `Sources/ImageViewerCore/Media/ImageIODecoder.swift` with a test of all eight orientations in `Tests/ImageViewerCoreTests/Media/ExifOrientationTests.swift`, commit `4c7c6e1`. Per FR-014, because marks have to lie on the picture that is seen, and the correction stated in FR-024 (contradicts)
- [X] T121 [US3] Let VoiceOver read the marks of texts and codes as available and not as dimmed (found in T082). Fixed in `Sources/ImageViewerMacApp/App/RecognitionOverlay.swift` with tests in `Tests/ImageViewerMacAppTests/RecognitionOverlayTests.swift` and `Tests/ImageViewerMacAppTests/QRCodeFlowTests.swift`, commit `6863bc8`. Per FR-023 (partial)
- [X] T122 [US3] Stop the progress timer of a cancelled recognition at once, so that it cannot show the progress of the next one too early (found by the thread sanitizer in CI). Fixed in `Sources/ImageViewerMacApp/App/RecognitionController.swift` with a test in `Tests/ImageViewerMacAppTests/RecognitionFlowTests.swift` that closes a connection slowly, commit `aea562a`. Per FR-015 and C8 (partial)
- [X] T125 [US4] Check in the packaged app whether an address opens in the default browser when that browser is named, before any other task of this phase. Use a disposable copy with its own bundle ID and the call of `specs/019-tabs-and-vision-tools/research.md` R13, inside the sandbox, with a normal address and with one whose site has an installed app that opens its links, because Apple names this call for universal links as well. Ask the user first, because it opens pages. Record the result in R13. Without such an app on the Mac, record that point as not checked. If the sandbox refuses the call or the app of the site opens anyway, stop and return to planning with the fallback of R13. Per FR-017 and R13 (missing)
- [X] T123 Add the local full run as one command, `packaging/verify/local-check.py`, in the order of `specs/019-tabs-and-vision-tools/quickstart.md` "Automated checks". First move the three tests with a time limit out of `Tests/ImageViewerMacAppTests/WindowRestoreTests.swift`, `Tests/ImageViewerMacAppTests/FileOrganizationFlowTests.swift`, and `Tests/ImageViewerMacAppTests/ViewLockFlowTests.swift` into suites named `*PerfTests`, with the same limits and steps, so that one name selects all timing tests. Then let every test with a time or memory limit print each measured value in one form: name, value, limit, and attempt. Before it, some printed none and the others printed theirs without the limit (R16). The command stops at a tree with uncommitted changes, never repeats a failed test by itself, compares the tests that ran in each variant with the list of all tests, and fails when one is missing or ran twice, or when a timing test left no value. A part without tests in the tree, such as `ImageRecognizerTests` before pull request ③, is named as empty and is no failure. It ends with a record for the pull request: commit, device, memory, `macOS`, Xcode, Swift, and result, time, and number of tests of each part, and every `PERF` value with its limit and the attempt that met it, so that a value near its limit or a limit met only at the second or third attempt is seen. Write `packaging/verify/test_local_check.py` first: a missing test, a test that ran twice, a failed part, a timing test without a value, an empty part, a dirty tree, and the record. Per Constitution `v6.0.0` "Apple Silicon Build, Lint & Test Gate" (local full run), SC-011, and R16 (missing)
- [X] T124 Divide the GitHub checks in `.github/workflows/ci.yml`, `.github/workflows/dependency-audit.yml`, and `.github/workflows/release.yml`. A pull request: build, functional tests without the timing suites, packaging, and launch check, once per commit, so the push trigger for numbered branches goes away. A push to `main`: the same, and TSan and ASan as separate jobs, also without the timing suites. A release: publication needs TSan and ASan on the released commit. Keep the job names "Build, Test & Sanitizers (macos-26)" and "Governance Audit (macos-26)", because the ruleset of `main` requires them. Cancel a running check only for a pull request: in `ci.yml` each commit on `main` gets its own concurrency group and is never cancelled, because the next push stops the sanitizers of the one before it today (R16). In `release.yml` every job checks out the commit of the tag, also when started by hand, where the chosen branch is built today, and a tag that does not exist ends the run. Extend `packaging/verify/verify-repo-governance.py` with tests first in `packaging/verify/test_verify_repo_governance.py`: a required job name that is gone, a missing sanitizer job on `main` or before a release, a trigger that checks a commit twice, a check on `main` that a later push can cancel, and a release job without the commit of the tag are errors. Describe the division in `CONTRIBUTING.md` and `CONTRIBUTING.en.md`, and name the command of T123 there and in `README.md` and `README.en.md`. Run the governance tests with `discover` as in quickstart.md, so that the new tests of T123 run too and the command also works with the Python of Xcode (R16). Remove the wider limit that exists only for CI, because no timing test runs there any more: `isCI` and its factor `3` in `Tests/ImageViewerCoreTests/Support/PerfBudget.swift`, `Tests/ImageViewerMacAppTests/Support/PerfBudget.swift`, and `Tests/ImageViewerPerfTests/Support/PerfBudget.swift`. The one in `RecognitionPerfTests.swift` exists only in pull request ③ (T128). The original limits and the factor `10` for sanitizers stay (R16). Keep the runner `macos-26` here; the change to `xcode-27` belongs to the pull request for `macOS 27` (Constitution "Transition to `macOS 27`"). Do not use a self-hosted runner, because the repository is public. Before the merge, put the record of the command of T123 into the pull request and see the new checks pass on the same commit. Per Constitution `v6.0.0` "Apple Silicon Build, Lint & Test Gate" (GitHub CI) and R16 (contradicts; depends on T123)
- [X] T128 [US3] Take over the new checks after pull request ④ has merged: update the branch with `main`, remove `isVirtualMachine` with its `30 s` from `Tests/ImageViewerMacAppTests/RecognitionPerfTests.swift`, because no timing test runs in CI any more, and let its tests print every value in the form of T123. The original limit of `3 s` stays. If T123 and T124 are done in this pull request instead, do this right after them. Per SC-005, Constitution `v6.0.0` "Apple Silicon Build, Lint & Test Gate" (timing tests), and R16 (contradicts; depends on T123, T124)
- [X] T115 [US3] Put a recognition and its result away whenever another location is opened, also when no image is decoded for it. Today only `scheduleDecode` and a change of the shown frame do this. `openFolder` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` keeps `currentSurface` when the new folder has no image, and `leaveForArchive` in `Sources/ImageViewerMacApp/App/ArchiveOpeningController.swift` keeps it for an archive that asks for its password or holds no image. The old picture, its marks, and its text stay visible and can be copied in the new location. End the recognition and let go of the old picture there; an opening that fails or is cancelled still keeps what the tab showed. Test first in `Tests/ImageViewerMacAppTests/RecognitionFlowTests.swift` and `Tests/ImageViewerMacAppTests/QRCodeFlowTests.swift`, with a running recognition and with a visible result, for an empty folder, an encrypted archive before and after its password prompt is cancelled, an archive without images, and a failed opening. Per FR-015, US3/AC6, and data-model.md §4 `RecognitionState` (partial)
- [X] T116 [US4] Do not say that there is no QR code when one was found whose content is not text. Today `codes(in:of:enlarged:)` in `Sources/ImageViewerDecoderService/ImageRecognizer.swift` drops an observation without `payloadString`, for example a code with the bytes `FF FE 80 00 9C 41`, and the app shows "No QR code was found." Tell the app how many there are with data-model.md `RecognizedCodesReply.unreadableCount` in `Sources/ImageViewerCore/IPC/RecognitionIPCModels.swift`, checked as untrusted like the rest of the reply, and show a localized notice in `ko` and `en`, announced by VoiceOver, that a code was found but its content is not text, also beside readable codes. Never guess a content, and offer neither Copy nor Open for it. Such a code also counts as found, so that no enlarged second try follows for it. Test first in `Tests/ImageViewerMacAppTests/ImageRecognizerTests.swift`, `Tests/ImageViewerCoreTests/Domain/CodeActionTests.swift`, and `Tests/ImageViewerMacAppTests/QRCodeFlowTests.swift`: only such a code, one beside a text code, and a broken reply. Per US4/AC7, FR-016, FR-018, FR-023, C7, and C9 (partial; depends on T115)
- [X] T117 [US4] Hand a confirmed address to the default browser itself. Today `SystemWebAddressOpener` in `Sources/ImageViewerMacApp/Platform/MacPlatformAdapters.swift` calls `NSWorkspace.shared.open(url)` without naming an application. For a site with an installed app this starts that app and not the browser (measured in T125), although the question says "in your browser". Find the default browser with a neutral `https` address, open the address with that application, and show the existing `qr.openFailed` notice when there is none or when opening fails, also when the failure is reported later. T125 has shown that this works inside the sandbox; its result and the changed decision are in `specs/019-tabs-and-vision-tools/research.md` R13. Test first in `Tests/ImageViewerMacAppTests/QRCodeFlowTests.swift` at the system boundary: the chosen application, none found, and a late failure. Per FR-017, C9, and R13 (partial; depends on T116, T125)
- [X] T118 [US3] Never show the marks of one frame of an animated image on the next one. Today the animation loop in `scheduleDecode` (`Sources/ImageViewerMacApp/App/ImageViewerApp.swift`) waits for a recognition to end and then suspends once more in `coordinator.isCurrent(token)` before it sets the next frame. A recognition that starts in between reads the old frame, and because all frames share one generation number the change of the frame does not end it. Check for a recognition again without suspending right before the frame is set. Test first in `Tests/ImageViewerMacAppTests/RecognitionFlowTests.swift` with a recognition that starts exactly there: the frame that was read stays until the result is closed. Per FR-015, C8, and spec Edge Case "Animated images and videos" (partial; depends on T115)
- [X] T129 [US3] Let the message on the empty canvas be read in the light appearance (found in T119, after T115 had removed the old picture there). The canvas is always black, but the message used the color for secondary text, which is black in the light appearance: contrast `1.0` to 1, for an empty folder and for a window without a file. Fixed in `Sources/ImageViewerMacApp/App/EmptyCanvasMessage.swift` with a test of its contrast in both appearances and languages in `Tests/ImageViewerMacAppTests/EmptyCanvasMessageTests.swift`. Per FR-024 (stated correction) and FR-023 (contradicts)
- [X] T119 After T115–T118, T125, T128, T129, and the last edit, run the full automated block of `specs/019-tabs-and-vision-tools/quickstart.md` on the development Mac with the command of T123: tests, TSan, ASan, timing tests, governance, packaging. Put its record into the pull request, and see the shorter checks of GitHub pass on the same commit. Run the section "Daily-use Mac" of quickstart.md on the MacBook Neo, together with the user, because it is another machine: the timing suites, SC-003, SC-004a, SC-005, the first text recognition, and the memory of the helper with a 12 MP page (R12). Record the values, above all the delay of restoring 20 tabs. If a limit is missed there, add a task that makes the app faster before the merge; do not raise the limit. List in the pull request as unverified what could not be checked there, and as known limits the stuck recognition of R12 and the locations of T114. No test skipped or weakened. Check steps 2, 4, 5, 6, 7, and 9–12 of "PR ③" in the packaged app on disposable files, and every other step that the changes turn out to affect. Record the results and what was not checked in the Verification log of `specs/019-tabs-and-vision-tools/tasks.md`, per Constitution VI "Packaged-App Check Before Merge" and "Traceability & Convergence Gate" (missing; depends on T115, T116, T117, T118, T125, T128, T129)
- [X] T114 [US2] Open no tab for a closed or saved location that exists but cannot be read. Today `ClosedTabStack.exists` in `Sources/ImageViewerCore/Session/ClosedTabStack.swift` and `SavedWindowList.resolve` in `Sources/ImageViewerCore/Persistence/SavedWindowList.swift` only check that the item is there. For a folder without read permission `⌘⇧T` therefore leaves an empty tab without a location, and the closed-tab notice does not appear; restoring neither skips nor counts such a tab. Use the rule for an available location in data-model.md §3 `ClosedTabStack`: open the location once for reading, with the access of the record held, and neither list nor read its content, so that 40 saved tabs keep the start within SC-004a. Do this side by side on threads of its own, not on the main actor and not in tasks of Swift's shared thread pool, with the rules and time limits of data-model.md §3 (R9), because today `restoreSavedWindows` in `Sources/ImageViewerMacApp/App/WindowRestoring.swift` resolves bookmarks and looks for every location on the main actor. No front tab waits for the check of another location. A location without an answer at the start, or on a volume that is not connected, keeps its tab and its stored bookmark. Resolve bookmarks at the start with `withoutMounting` and `withoutUI` in `Sources/ImageViewerMacApp/Platform/MacPlatformAdapters.swift`; only a tab that is shown and `⌘⇧T` may connect a volume. An answer that comes late still opens the tab. Measure the restore test of `Tests/ImageViewerMacAppTests/WindowRestoreTests.swift` (or its `*PerfTests` suite after T123) three times before and three times after the change, and record the values: before it, the development Mac needs `410–489 ms` of `500 ms` (R16). Do not raise the limit. Do not say that such a location was not found, moved, or trashed, as `tab.unavailable` and `missing.message` do today: add data-model.md `MissingLocation.reason` in `Sources/ImageViewerMacApp/App/SharedFileChanges.swift` and a localized text in `ko` and `en` for each reason, and use the texts for `notFound`, `unreadable`, and `noAnswer` for the notice of `⌘⇧T` in `Sources/ImageViewerMacApp/App/WindowCoordinator.swift` as well. This covers a restored tab whose location goes away or becomes unreadable before it is first shown. That tab stays. Restoring counts such a location in its existing notice. Let the next `⌘⇧T` try the one before it, and keep a record without an answer as the oldest one. Test first with real files without permission in `Tests/ImageViewerCoreTests/Session/ClosedTabStackTests.swift`, `Tests/ImageViewerCoreTests/Persistence/SavedWindowListTests.swift`, `Tests/ImageViewerMacAppTests/TabFlowTests.swift`, and `Tests/ImageViewerMacAppTests/WindowRestoreTests.swift`, for a folder, an archive, and a single file, and with 40 locations that never answer, injected at the system boundary: the start stays within SC-004a, controls respond, and other tasks of the app still run. Also test a front tab without an answer, an answer after the limit, a location that is asked for twice, a deleted folder beside a volume that is not connected, and a quit while a location is still unknown. Add the fix to `CHANGELOG.md` and `CHANGELOG.en.md` (FR-025). Per US2/AC5, FR-008, FR-008a, FR-023, SC-004, SC-004a, C5, C6, R9, spec Edge Case "Restoring at start", and Constitution VII "Honest Outcomes" (partial; depends on T123, T124, and the pull request for `macOS 27`)
- [X] T130 [US1] Take the message of an earlier failure away when a folder without images is opened. Today `openFolder` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` clears `diagnostic` only through `scheduleDecode`, so when the folder has no image, for example "The archive is corrupted or unsupported." of an archive refused before stays over the empty folder. This is so since before `019`. Keep the message when the opening itself fails. Test first in `Tests/ImageViewerMacAppTests/RecognitionFlowTests.swift`: a refused archive and then an empty folder, and a folder that cannot be read. Per Constitution VII "Honest outcomes" (contradicts; found in T119)
- [X] T127 [US2] After T114, T130, and the last edit, run the command of T123 on the last commit, put its record into the pull request, and see the checks of GitHub pass on the same commit. Record the delay of restoring 20 tabs on the MacBook Neo, together with the user (SC-004a); if it is over `500 ms`, add a task that makes the start faster, and do not raise the limit. Check steps 2, 5, 10, 12, and 15–17 of "PR ②" in `specs/019-tabs-and-vision-tools/quickstart.md` in the packaged app on disposable files, and every other step that the change turns out to affect. Name a real network volume as unverified if none is available. Record the results in the Verification log of `specs/019-tabs-and-vision-tools/tasks.md`, per Constitution VI "Packaged-App Check Before Merge" and "Traceability & Convergence Gate" (missing; depends on T114, T130)

## Phase 17: `macOS 27` as the minimum

**Purpose**: Move the app, packaging, checks, and public documents from `macOS 26` to `macOS 27` in one pull request (FR-026, research R17, Constitution "Current-Major OS Support Policy"). It comes after pull request ③ and before pull request ⑤. No feature changes. Write each test first and see it fail.

- [X] T131 Require `macOS 27.0` in `Package.swift` (tools version `6.4`), `packaging/macos/Info.plist.in`, and `packaging/macos/DecoderService.Info.plist.in`. `packaging/verify/assert-macos-bundle.sh` expects `27.0`. `packaging/verify/verify-repo-governance.py` refuses another minimum, support claims for `macOS 15` or `26` in current documents and in the release notes, and availability checks at or below `27`. Tests in `packaging/verify/test_verify_repo_governance.py`. Per FR-026
- [X] T132 Run every GitHub job on `xcode-27` in `.github/workflows/ci.yml`, `.github/workflows/dependency-audit.yml`, and `.github/workflows/release.yml`. First try `ImageRecognizerTests` there and record the result in R17; what fails there is decided in T135. Name the required checks "Build, Test & Package" and "Governance Audit". The governance check refuses every other runner. Tests in `packaging/verify/test_verify_repo_governance.py`. Per FR-026, R16, and R17 (depends on T131)
- [X] T133 Name `macOS 27` in the Korean and English public documents, the issue template, and the release notes, and say there that `macOS 26` and earlier are no longer supported and what their users can keep. `packaging/verify/render-release-notes.py` reads the launch record under the name that `release.yml` writes. Test in `packaging/verify/test_render_release_notes.py`. Remove the item "Transition to `macOS 27`" from `.specify/memory/constitution.md`. Per FR-025 and FR-026 (depends on T132)
- [X] T135 Leave out on GitHub the 8 tests that need an answer of the accurate text recognition, and no other, because `macOS` cannot prepare it on the image `xcode-27` (found in T132, R17). Move them unchanged into the suite `AccurateImageRecognizerTests` in `Tests/ImageViewerMacAppTests/AccurateImageRecognizerTests.swift`. The test steps of `.github/workflows/ci.yml` and `.github/workflows/release.yml` leave out this suite and the timing tests. `packaging/verify/verify-repo-governance.py` names each of the 8 tests and refuses any other that is left out. `packaging/verify/local-check.py` runs them in all three variants. Tests first, in `packaging/verify/test_verify_repo_governance.py` and `packaging/verify/test_local_check.py`. Per FR-013, FR-026, and Constitution "Tests of the real text recognition" (depends on T132)
- [X] T134 After T131–T133, T135, and the last edit, run the command of T123 on the last code commit and put its record into the pull request. See the checks of GitHub pass. Check in the packaged app that app and helper name `27.0`, that it starts and shows an image, and that text recognition works. Name what was not checked on the MacBook Neo. Record the results in the Verification log. Per Constitution VI (depends on T133, T135)

## Phase 18: Convergence

**Purpose**: Gaps found after the release `2.0.0-alpha.1` (PR ⑥ and PR ⑦). T137, T138, T140, and T142 were reproduced with tests in a disposable copy of `7c04597` (2026-12-25, MacBook Pro 14-inch, M5, `macOS 27.3.1`, Swift 6.4.4); T136 and T139 were found by reading the code. Evidence is in research R15 and R18. Nothing was checked in the packaged app yet. Write each test first and see it fail. The two gaps of T144 were measured there and with a small program. Order: T137, T138, T140, T143 (PR ⑥), then T144, T136, T139, T142, T141 (PR ⑦). T138 and T140 come before T139, so that no untrue message is announced.

### PR ⑥ Behavior

- [X] T137 [US4] Block the commands of a tab while a prompt is open in it. Today several menu items in `Sources/ImageViewerMacApp/App/ViewerCommands.swift` look only at the Trash confirmation or also at the archive password, and some at no prompt, so while the question before an address opens is shown, `⌘G` closes the question and choosing Slideshow from the menu starts one, whose next image closes it too. `Space` does the same when the question has lost the keyboard focus (research R15). While `hasOpenPrompt` (`Sources/ImageViewerMacApp/App/TabOpening.swift`) is true, also disable these items: Filter, Slideshow, Sidebar, Info; Untagged Filter and Clear Tag Filter; Zoom In, Zoom Out, Fit, Actual Size, both rotations, Thumbnail Strip, HDR, and Thumbnail Browser. Only add this condition: every condition that an item has today stays, above all the wider `hasBlockingFocus` of the two locks, of recognition, and of `ShortcutGate`. New Tab and Reopen Closed Tab wait as today (`TabInputTests`). Open…, Settings, fullscreen, Always on Top, Reveal in Finder, Copy File, and Copy Image stay as they are. Decide it in one function that the menu and the tests both use, and guard `toggleSpaceAction()` and `toggleBrowserMode()` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` with the same condition. The controls behind the prompt still work through VoiceOver as well: the toolbar opened the sidebar and changed the view during Rename (measured, research R15). In `MainViewerView`, disable everything behind the prompt with the same condition, and mark the open prompt as modal (`isModal`) in the one place that shows all six prompts; this was measured to work for each of them. The marks of recognized text and codes on the picture are among the things that must not be reachable. The question before an address opens and the Trash confirmation of one item ignore `Esc` when they have lost the focus: give their Cancel buttons `.keyboardShortcut(.cancelAction)`, as the other four have. Give the fields of Rename and of the archive password a label for VoiceOver, as New Folder from Selection has. The progress of a file operation is no prompt and stays as it is. Dropping something still works. The focused question still gets `Space` and activates the marked button. Showing another image still closes the question, as `QRCodeFlowTests` expects. Test first in `Tests/ImageViewerMacAppTests/QRCodeFlowTests.swift` for each named item and both functions, with the question, Rename, New Folder from Selection, both Trash confirmations, and the archive password, and that the items are enabled again afterwards. Test there too, through the accessibility tree as research R18 describes, that during each of these prompts only its own controls are found and its field has a label in both languages, that the toolbar buttons are found again after it has closed, and that the arrow keys then work as before; that a dropped folder still opens; and that `Esc` cancels each prompt once, with the focus and after the window has taken it away. That each item in `ViewerCommands.swift` asks the function can only be read from its source, as `MenuShortcutUniquenessTests` does; the packaged app shows it (T143). Per spec Edge Case "Unanswered prompt", FR-017, FR-024, contract C2, and research R15 and R18 (contradicts)
- [X] T138 [US1] Say that a folder or an archive was opened only when it was. Today `jumpContainer(_:)` and the `advance` case of `navigateItem(_:)` in `Sources/ImageViewerMacApp/App/GalleryNavigationModel.swift` post `container.opened` after every `openContainer`, so "Opened book.cbz" is shown and announced also when the user cancelled the reading of the archive, when the archive was damaged after the app had looked at it, when a later opening won, and when the jump was refused because a file operation is ending. Post the notice only when the session shows the target; an archive that asks for its password counts as shown, as today. Test first in `Tests/ImageViewerMacAppTests/ArchiveContainerFlowTests.swift` with a cancelled, a damaged, and an overtaken archive, with a folder that cannot be read any more, and while `isFinishingOperation` is set, for the jump and for the boundary, per FR-024, FR-027 (a), contract C4 (an opening that fails or is cancelled), and US1 (contradicts)
- [X] T140 [US2] Give the real reason when a file command is refused while the list of a returned tab is being updated. Today `refuseWhileOthersWork()` in `Sources/ImageViewerMacApp/App/SharedFileChanges.swift` always shows `batch.busyElsewhere`, so a Trash confirmation that was open before the tab was hidden says that another window is changing files, although none is. Show `tab.updating` in that case, as `fileCommandBlockedReason` does. Test first in `Tests/ImageViewerMacAppTests/HiddenTabTests.swift` for Trash of one and of several items, Rename, and New Folder from Selection, per FR-004, FR-005, and contract C4 (contradicts)
- [X] T143 After T137, T138, T140 and the last edit, and after the update of the GitHub Actions has merged if it is ready (`specs/019-tabs-and-vision-tools/plan.md`, PR ⑥), add the corrections to `CHANGELOG.md` and `CHANGELOG.en.md` and see whether the roadmap and the capabilities, in both languages, need them too (FR-025), then run the command of T123 on the last code commit and put its record into the pull request. No test skipped or weakened, and none left out on GitHub. Before the full run, look there at the tests that need the accessibility tree; if GitHub does not build it, follow research R18. See the checks of GitHub pass. In the packaged app on disposable files, check "PR ⑥" and steps 6, 7, and 11 of "PR ③" in `specs/019-tabs-and-vision-tools/quickstart.md`; ask the user before a page is opened. List as unverified: VoiceOver with a person (M1), every case that could not be produced by hand, and that the pull request was not checked on the MacBook Neo, unless the user does it there. Record the results in the Verification log of `specs/019-tabs-and-vision-tools/tasks.md`, per Constitution VI "Packaged-App Check Before Merge" and "Traceability & Convergence Gate" (missing; depends on T137, T138, T140)

### PR ⑦ Messages

- [ ] T144 [US1] Remove from shown and announced text what must not be in it. Today `LogRedactor.sanitize` in `Sources/ImageViewerCore/Security/LogRedactor.swift` recognizes only paths of the letters `A`–`Z`, digits, `.`, `_`, and `-`, so `/Users/홍길동/a.png` stays whole, and it keeps some characters that break a line or turn the order of the text around (measured, research R18). Replace everything from a `/` that begins a path to the last `/` after it, as R18 describes, and also remove U+0080–U+009F, U+2028, U+2029, U+202A–U+202E, and U+2066–U+2069. Keep U+200E, U+200F, and the joiners. What is removed today is still removed. Test first in `Tests/ImageViewerCoreTests/Security/LogRedactorTests.swift`: paths with Korean letters, with spaces, on another volume, in quotation marks, as a `file:` address, and two in one message; each removed range of characters; that `3 / 10`, `1/2`, a relative path with Korean letters, an emoji with joiners, Korean, and Arabic with a mark stay the same; and that `100 KB` of `/` and letters end quickly. Per FR-027 (f), contract C4, Constitution VII, and research R18 (partial)
- [ ] T136 [US2] CRITICAL: Say in words which location a tab waits for. Today `MainViewerView` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` shows a bare `ProgressView()` while `isWaitingForPlace` is set, without a localized text on screen or for VoiceOver. Show a text that names the location, like `archive.opening.notice`, next to the indicator as soon as the indicator appears, and use it as its VoiceOver label. The name comes from a saved file or the disk, so it goes through `LogRedactor.sanitize` like the names in the other messages (Constitution VII). No black canvas is behind it, so use the window background and the semantic text color of `MissingLocationView`, not `EmptyCanvasMessage`. Announce it once for each wait, only when the wait has lasted `1 s` and the tab is visible, through the replaceable `announce` of `GalleryNavigationModel`. Give `AccessibilityAnnouncer` in `Sources/ImageViewerMacApp/Platform/AccessibilityAnnouncer.swift` and that `announce` a priority: low for this text and for the two that also tell of running work (`archiveOpeningNotice`, `recognitionNotice`), high as today for everything else, because the text takes longer than the time until the result comes (research R18). While the missing-folder state is shown and the location is checked again, nothing changes. Add the key `tab.waiting` to `Sources/ImageViewerMacApp/Resources/ko.lproj/Localizable.strings` and `Sources/ImageViewerMacApp/Resources/en.lproj/Localizable.strings`. Test first in `Tests/ImageViewerMacAppTests/TabFlowTests.swift` with `SilentVolume`: the text and its label (through the accessibility tree, research R18), no announcement for a wait that ends before `1 s`, one for a longer wait, none in a hidden tab, low priority for the text and high for the result after `2 s`, a name with a line break and other control characters, and the layout bounds in both languages with a long name in a narrow window and the contrast in both appearances, as `EmptyCanvasMessageTests` does. Test the low priority of the other two in `Tests/ImageViewerMacAppTests/ArchiveContainerFlowTests.swift` and `Tests/ImageViewerMacAppTests/RecognitionFlowTests.swift`. `LocalizationParityTests` passes. Per Constitution II "Localization & Documentation Boundary", FR-023, spec Edge Case "Restoring at start", contract C6, and research R18 (partial; depends on T144)
- [ ] T139 [US1] Announce the messages of the message bar with VoiceOver. Today `diagnostic` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` is only drawn, so its messages, those that `019` added (`batch.busyElsewhere`, `archive.opening.wait`, `tab.updating`, `error.notListed`) and the older ones, appear without an announcement, for example after a confirmed Trash was refused. Announce a message each time an action causes it, also when the same text is already shown, through the same replaceable `announce` that `GalleryNavigationModel` in `Sources/ImageViewerMacApp/App/GalleryNavigationModel.swift` uses, with paths removed as on screen. Drawing it again, changing the language, and a picture that the slideshow shows by itself announce nothing. A message of a hidden tab is announced when the tab is shown, if it is still there. A cause that already announces its text elsewhere is not announced twice. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` (one refusal, the same refusal twice, a language change, a slideshow over files that cannot be decoded, no second announcement). The tests have no decoder helper, so every picture there causes a message of its own: count the announcements of the expected text, not all of them. Also test in `Tests/ImageViewerMacAppTests/HiddenTabTests.swift` a message of a hidden tab that is then shown, per FR-023, FR-024, FR-027 (b), contract C4, and research R18 (partial; depends on T138, T140, T144)
- [ ] T142 [US1] Make the message bar readable, closable, and visible in fullscreen. Today `MainViewerView` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` draws it only together with the toolbar (`showTopChrome`), so in fullscreen not one pixel of the window changes after a refused file command until the pointer is at the top edge. Its red text has a contrast of `3.2:1` in the light appearance and `4.48:1` in the dark one, and the message stays until another picture or a later command takes it away (research R18). Give the text at least `4.5:1` in both appearances, and give the bar a button that closes it, with a `ko` and `en` label for VoiceOver. While the toolbar is hidden, draw the bar over the picture on a background of its own, below the `12 pt` at the top edge that show the toolbar, without showing the toolbar, without changing the size of the canvas, and without covering a prompt, the lock indicator, or the Info HUD; beside it the pointer reaches the picture. With the toolbar visible it stays where it is. Also hide the arrows between the folders of the path in `Sources/ImageViewerMacApp/App/UnifiedToolbarView.swift` from VoiceOver; it reads each of them as the name of its symbol, since `017`. Test first in `Tests/ImageViewerMacAppTests/SessionFileChangeTests.swift` that the picture of the window changes after a refusal in fullscreen and in a normal window, that the toolbar stays hidden and `canvasViewportSize` stays the same, that the button takes the message away and has its label in both languages, that no arrow of the path is in the accessibility tree (research R18), the contrast in both appearances in the window and over a white and a black picture, and the layout bounds in both languages in a narrow window with the Info HUD visible. Per FR-004, FR-023, FR-024, FR-027 (c)–(e), contract C4, Constitution VII "Honest Outcomes", and research R18 (contradicts)
- [ ] T141 After T144, T136, T139, T142 and the last edit, add the corrections to `CHANGELOG.md` and `CHANGELOG.en.md` and see whether the roadmap and the capabilities, in both languages, need them too (FR-025), then run the command of T123 on the last code commit and put its record into the pull request. No test skipped or weakened. See the checks of GitHub pass. In the packaged app on disposable files, check "PR ⑦" in `specs/019-tabs-and-vision-tools/quickstart.md`. List as unverified: VoiceOver with a person (M1), every case that could not be produced by hand, and that the pull request was not checked on the MacBook Neo, unless the user does it there. Set the two OPEN rows of the Constitution Check in `specs/019-tabs-and-vision-tools/plan.md` to PASS when their tasks are done. Record the results in the Verification log of `specs/019-tabs-and-vision-tools/tasks.md`, per Constitution VI "Packaged-App Check Before Merge" and "Traceability & Convergence Gate" (missing; depends on T136, T139, T142, T143, T144)
