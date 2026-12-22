---

description: "Actionable TDD-ordered task list for 017-flowvision-ui-ux-parity"
---

# Tasks: Clean-Room Gallery UI/UX Parity & Virtual Archive Containers (`017-flowvision-ui-ux-parity`)

**Input**: Design documents from `specs/017-flowvision-ui-ux-parity/`

**Prerequisites**: `plan.md`, `spec.md`, `research.md`, `data-model.md`, `contracts/gallery-navigation-contracts.md`, `quickstart.md`, Constitution `v4.4.0`

**Tests**: **MANDATORY** under Constitution Principle III (Red-Green-Refactor TDD). Each test task MUST
fail before its paired implementation task starts. No mocks (Principle IV): use real fixtures, a
real `ZipArchiveReader`, and real temp directories.

**Scope**: US1–US4 (all P1). US5 / FR-009 is **DEFERRED to `018`** (Q6) and has no tasks here.

**Story order**: All four stories are P1. They are ordered by dependency, matching plan.md
→ Phasing:

1. US4 provides the container model that breadcrumbs, the tree, and container cards all need.
2. US2 provides the cards and layout.
3. US1 provides the toolbar.
4. US3 provides the sidebar and filter bar.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependency on an incomplete task)
- **[Story]**: User story label (US1–US4)

---

## Phase 1: Setup (Fixtures & Folders)

**Purpose**: Shared test fixtures and folder layout. No production behavior.

- [X] T001 Create the `Sources/ImageViewerCore/Navigation/` and `Tests/ImageViewerCoreTests/Navigation/` folders (plan.md → Project Structure). Confirm `swift build` still succeeds, since SwiftPM picks up the new folders automatically
- [X] T002 [P] Add the fixture builder `Tests/ImageViewerCoreTests/Support/GalleryFixtureBuilder.swift`. At test runtime it creates the following in a temp directory:
  - a nested folder tree with images, videos, and empty folders;
  - a symlinked folder and a symlinked file;
  - names that exercise Windows-vs-Finder natural sort;
  - real `.zip`/`.cbz` archives: normal, empty, encrypted (ZipCrypto), and corrupt (truncated central directory).

  It is built with the existing in-repo ZIP writing helpers or `/usr/bin/ditto`. No binary blobs are committed
- [X] T003 [P] Add `Tests/ImageViewerPerfTests/Support/LargeFolderFixture.swift`. It generates a 10,000-entry mixed folder in a temp directory with tiny valid PNGs, folders, and archives, and tears it down after the test (SC-006)

---

## Phase 2: Foundational (Blocking Prerequisites)

**Purpose**: Pure Core types and settings fields that every story depends on.

**⚠️ CRITICAL**: No user-story task may start until this phase is green.

### Tests (Red — Write First)

- [X] T004 [P] Write `ContainerLocationTests` in `Tests/ImageViewerCoreTests/Navigation/ContainerLocationTests.swift`. Cover:
  - root-boundary checks with delimiters, rejecting `/root-evil` against `/root` (CWE-22);
  - `ContainerLocation.archive` requires a `parentFolder` inside the root and a `zip`/`cbz` extension (`data-model.md` `ContainerLocation.archive`);
  - `breadcrumb(authorizedRoot:)` marks segments above the root as `isLocked` (`data-model.md` `ContainerLocation.breadcrumb`);
  - display names pass through `LogRedactor`.
- [X] T005 [P] Write `ContainerScannerTests` in `Tests/ImageViewerCoreTests/Navigation/ContainerScannerTests.swift`. Cover:
  - the direct-children listing uses a single `contentsOfDirectory` call with prefetched keys;
  - symlinks are skipped;
  - `BrowserItem.kind` is classified as folder, archive, image, or video;
  - `BrowserItem.searchKey` is pre-folded (`data-model.md` `BrowserItem.searchKey`);
  - `BrowserItem.tags` comes from `.tagNamesKey`;
  - recursive mode yields media only (`data-model.md` `BrowserItem`, Q21);
  - `MediaSummary` counts, including the archive count being omitted when recursive (`data-model.md` `MediaSummary`).
- [X] T006 [P] Write `BrowserSorterTests` in `Tests/ImageViewerCoreTests/Domain/BrowserSorterTests.swift`. Cover:
  - containers always come first in `naturalSortMode` order for all 5 `BrowserSortKey` values (`data-model.md` `BrowserSortKey`);
  - the `.exifDate` → `modifiedAt` fallback;
  - `.finderTag` ordering by earliest color, then more tags, with untagged last (Q27);
  - ties break by natural name;
  - archives support name sort only (Q11);
  - **FR-011/SC-007 regression**: the default is `.windowsCompatible`, and the existing `NaturalFilenameComparatorTests` stay unchanged.
- [X] T007 [P] Write `BrowserFilterTests` in `Tests/ImageViewerCoreTests/Domain/BrowserFilterTests.swift`. Cover:
  - case-, diacritic-, and width-insensitive substring matching on `BrowserFilter.text`;
  - containers match by name only (`data-model.md` `BrowserFilter.text`);
  - `BrowserFilter.tags` (reusing `TagFilterState` with untagged) and `BrowserFilter.kind` apply to media only (Q20);
  - `apply` is pure and keeps the input order.
- [X] T008 [P] Write `ShortcutGateTests` in `Tests/ImageViewerCoreTests/Navigation/ShortcutGateTests.swift`. Make it table-driven over every command in contract C1 against these contexts: each overlay flag, text-input focus, `accessMode` single-file/folder/archive, and the at-root case. Expect `.needsFolderAccess` in single-file mode (Q25) (`data-model.md` `ShortcutGate`)
- [X] T009 [P] Extend `Tests/ImageViewerCoreTests/Persistence/SettingsStoreTests.swift` for the `017` settings fields:
  - **Legacy JSON**: a `016`-era file decodes every `017` field to its default (`data-model.md` §6: `AppSettings.thumbnailCardSize`, `showCardMetadataLine`, `folderPreviewStyle`, `containerBoundaryBehavior`, `keepFiltersAcrossFolders`, `keepRecursiveAcrossFolders`, `favoriteFolders`, `browserSortKey`, `browserSortAscending`, `autoHideCursorInFullscreen`, `mouseSideButtonAction`).
  - **Fallbacks**: unknown enum raw values fall back to the default; `thumbnailCardSize` is clamped (`data-model.md` `AppSettings.thumbnailCardSize`); an unknown `browserLayoutStyle` falls back to `.grid`.
  - **Unchanged existing fields**: `naturalSortMode` still defaults to `.windowsCompatible` (FR-011).
  - **Round-trip**: values survive save and load within 64 KB.

### Implementation (Green)

- [X] T010 [P] Implement `ContainerLocation` and `BreadcrumbSegment` in `Sources/ImageViewerCore/Navigation/ContainerLocation.swift` (`data-model.md` `ContainerLocation.folder`, `ContainerLocation.archive`, `ContainerLocation.breadcrumb`) (depends on T004)
- [X] T011 Implement `BrowserItem`, `ItemKind`, and `MediaSummary` in `Sources/ImageViewerCore/Domain/BrowserModels.swift` (`data-model.md` `BrowserItem.id`, `kind`, `name`, `searchKey`, `fileSize`, `modifiedAt`, `tags`, `aspectRatio`, `captureDate`, `isEncryptedArchive`, `entry`; `MediaSummary`). Add `BrowserLayoutStyle.justified` (`data-model.md` §6 `AppSettings.browserLayoutStyle`) (depends on T005)
- [X] T012 Implement `ContainerScanner` in `Sources/ImageViewerCore/Navigation/ContainerScanner.swift`, reusing `DirectoryEnumerator.archiveExtensions`/`videoExtensions` and the depth-8 recursive mode (research R5) (depends on T010, T011)
- [X] T013 [P] Implement `BrowserSorter` in `Sources/ImageViewerCore/Domain/BrowserSorter.swift` (`data-model.md` `BrowserSortKey`, `BrowserSorter.sort`) (depends on T006, T011)
- [X] T014 [P] Implement `BrowserFilter` in `Sources/ImageViewerCore/Domain/BrowserFilter.swift` (`data-model.md` `BrowserFilter.text`, `BrowserFilter.tags`, `BrowserFilter.kind`) (depends on T007, T011)
- [X] T015 [P] Implement `ShortcutGate` and the `GalleryCommand` enum in `Sources/ImageViewerCore/Navigation/ShortcutGate.swift` (contract C1; `data-model.md` `ShortcutGate`) (depends on T008, T010)
- [X] T016 Add the `017` `AppSettings` fields with `decodeIfPresent ?? default` and clamping in `Sources/ImageViewerCore/Persistence/SettingsStore.swift`. Define the field enums `FolderPreviewStyle`, `ContainerBoundaryBehavior`, and `MouseSideButtonAction` next to `AppSettings`. Fields (`data-model.md` §6): `AppSettings.thumbnailCardSize`, `AppSettings.showCardMetadataLine`, `AppSettings.folderPreviewStyle`, `AppSettings.containerBoundaryBehavior`, `AppSettings.keepFiltersAcrossFolders`, `AppSettings.keepRecursiveAcrossFolders`, `AppSettings.favoriteFolders`, `AppSettings.browserSortKey`, `AppSettings.browserSortAscending`, `AppSettings.autoHideCursorInFullscreen`, `AppSettings.mouseSideButtonAction`, and the `.justified` case of `AppSettings.browserLayoutStyle` (depends on T009)

**Checkpoint**: `swift test` is green on the Core targets, and existing tests pass unchanged.

---

## Phase 3: User Story 4 — Virtual Archive Containers & Continuous Mixed Traversal (Priority: P1) 🎯 MVP

**Goal**: Folders and `.zip`/`.cbz` archives form one natural-order sequence. The user can enter,
leave, jump between, and go up from containers without losing the authorized-root scope. At the
last image, the two-press boundary advance applies.

**Independent Test**: In a parent folder holding `A/`, `B.zip`, `C.cbz` (encrypted), `D/` (empty),
and `E.zip` (corrupt), do each of the following:

- Use `⌥→`, `A`/`D`, or a side button: it visits A → B.zip → C.cbz (password prompt) and skips D and E.
- Press `→` twice at the last image: it advances within 2 s.
- Press `⌘↑` from B.zip: it returns to the parent with no permission prompt, keeping scroll and selection (SC-001).
- Cancel the password: it restores the previous location.

### Tests (Red — Write First)

- [X] T017 [P] [US4] Write `SiblingContainerNavigatorTests` in `Tests/ImageViewerCoreTests/Navigation/SiblingContainerNavigatorTests.swift`, using the T002 fixtures and a test `ArchiveQualifying` that runs the real in-process `ZipArchiveReader` (contract C3). Cover:
  - folders and archives mixed in natural order;
  - empty folders, `.empty` archives, and `.corrupt` archives are skipped, and the corrupt verdict is cached with no retry;
  - `.encrypted` archives are included;
  - symlinks are never returned;
  - the result is `nil` at the root or beyond it (`data-model.md` `SiblingContainerNavigator`, `ArchiveQualification`).
- [X] T018 [P] [US4] Write `NavigationHistoryTests` in `Tests/ImageViewerCoreTests/Navigation/NavigationHistoryTests.swift`. Cover:
  - the 50-entry cap with oldest-first eviction (`data-model.md` `NavigationHistory.entries`);
  - `push` after Back truncates the Forward tail;
  - entries outside the root are skipped;
  - `HistoryEntry.scrollAnchorID` and `HistoryEntry.selectedItemID` round-trip (`data-model.md` `HistoryEntry`).
- [X] T019 [P] [US4] Write `BoundaryAdvanceArbiterTests` in `Tests/ImageViewerCoreTests/Navigation/BoundaryAdvanceArbiterTests.swift` with an injected `MonotonicClock`. Cover:
  - every transition in the `data-model.md` `BoundaryAdvanceArbiter` state diagram;
  - all four `AppSettings.containerBoundaryBehavior` values (`data-model.md` §6);
  - backward advance opens the last image;
  - a nil target gives `.noMoreItems`;
  - modal or text focus disarms the arbiter;
  - with an active `⌘F` filter, the **boundary** is the end of the filtered media set in the current container, while the **target** is chosen by the unfiltered jump-target rule (Q17 edge case, Q20).
- [X] T020 [P] [US4] Write `ArchiveContainerFlowTests` in `Tests/ImageViewerMacAppTests/ArchiveContainerFlowTests.swift`. Cover:
  - folder → archive → `⌘↑` keeps one security-scope lease, so `stopAccessingSecurityScopedResource` is not called while inside the root (research R1, contract C2);
  - scroll anchor and selection are restored;
  - cancelling the password restores the previous location and pushes no history;
  - archive entries reject Rename, Move, Trash, and Tag;
  - jump targets open the first image and show a brief localized notice naming the target (FR-006);
  - when a boundary advance lands on an encrypted archive, cancelling the password returns to the **last image** of the original container (Q17 edge case);
  - side buttons honor `AppSettings.mouseSideButtonAction` (`data-model.md` §6);
  - single-file mode shows the "Grant Folder Access…" hint and enumerates nothing (Q25).

### Implementation (Green)

- [X] T021 [P] [US4] Implement `ArchiveQualifying` and `ArchiveQualification` in `Sources/ImageViewerCore/Navigation/SiblingContainerNavigator.swift`, with the session verdict cache keyed by archive URL (`data-model.md` `ArchiveQualification`; contract C3) (depends on T017)
- [X] T022 [US4] Implement `SiblingContainerNavigator.adjacent(from:root:direction:naturalSortMode:qualifier:)` in `Sources/ImageViewerCore/Navigation/SiblingContainerNavigator.swift`. Make `SiblingFolderNavigator.adjacentImageFolder` in `Sources/ImageViewerCore/Session/SiblingFolderNavigator.swift` delegate to it so the existing `013` tests stay green (depends on T021, T012)
- [X] T023 [P] [US4] Implement `NavigationHistory` and `HistoryEntry` in `Sources/ImageViewerCore/Navigation/NavigationHistory.swift` (`data-model.md` `NavigationHistory.entries`, `NavigationHistory.cursor`, `HistoryEntry`) (depends on T018, T010)
- [X] T024 [P] [US4] Implement `MonotonicClock` (production: `ContinuousClock`) and `BoundaryAdvanceArbiter` in `Sources/ImageViewerCore/Navigation/BoundaryAdvanceArbiter.swift` (`data-model.md` `BoundaryAdvanceArbiter`; `AppSettings.containerBoundaryBehavior`; contract C4) (depends on T019, T016)
- [X] T025 [US4] Implement `XPCArchiveQualifier`, mapping `IsolatedDecoderClient.indexArchive` results to `ArchiveQualification` (contract C3), in `Sources/ImageViewerMacApp/IPC/XPCArchiveQualifier.swift` (depends on T021)
- [X] T026 [US4] Create `@MainActor GalleryNavigationModel` in `Sources/ImageViewerMacApp/App/GalleryNavigationModel.swift`. It provides:
  - `open(_:origin:)` with a single authorized-root scope lease and generation bump (contract C2);
  - `goUp()`, `back()`, `forward()`, and `jump(_:)`;
  - boundary handling via `BoundaryAdvanceArbiter`;
  - a brief localized notice naming the target after every jump or advance (FR-006);
  - a password-cancel restore, including the return to the original container's last image after a boundary advance.

  Depends on T022–T025
- [X] T027 [US4] Fix the scope release in `MacViewerModel.openArchive` for in-root archives (research R1). Then wire the following in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`:
  - `⌥←`/`⌥→`, `A`/`D` (`NSEvent` local key monitor guarded by `ShortcutGate` and text-field focus; `GalleryKeyMap`), `⌘[`/`⌘]`, and `⌘↑` through `ShortcutGate`;
  - mouse buttons 3/4 per `AppSettings.mouseSideButtonAction`;
  - `←`/`→` boundary delegation to `GalleryNavigationModel`;
  - wrapping kept for slideshow.

  Depends on T026, T015
- [X] T028 [P] [US4] Implement `AccessibilityAnnouncer`, which posts `NSAccessibility` `.announcementRequested` (research R10), in `Sources/ImageViewerMacApp/Platform/AccessibilityAnnouncer.swift`. Use it for the boundary hint and for "No more images"
- [X] T029 [US4] Add the `boundary.*`, `container.*`, and `history.*` keys plus the "Grant Folder Access…" hint in `Sources/ImageViewerMacApp/Resources/ko.lproj/Localizable.strings` and `Sources/ImageViewerMacApp/Resources/en.lproj/Localizable.strings` (contract C7)

**Checkpoint**: US4 is independently usable with the existing grid browser and single view, and T017–T020 pass.

---

## Phase 4: User Story 2 — Justified Waterfall & Rich Browser Cards (Priority: P1)

**Goal**: Add a `.justified` layout and rich cards for folders, archives, and media, all sized
by a persistent `thumbnailCardSize` slider. `↑`/`↓` move the selection by row.

**Independent Test**: Switch between Grid, Waterfall, and Justified at 1280 and 640 pt. Check that
nothing is clipped and full rows are flush. Check captions with middle truncation, up to 3 tag dots
plus `+N`, `MM:SS` and ZIP/CBZ/lock badges, and folder collages. Check that the slider persists
across restarts and that `↓` in Justified selects the nearest item in the next row.

### Tests (Red — Write First)

- [X] T030 [P] [US2] Write `JustifiedRowLayoutTests` in `Tests/ImageViewerCoreTests/Domain/JustifiedRowLayoutTests.swift`. They are property-style over random ratios and widths 640–1280 and check every invariant in `data-model.md` `JustifiedRowLayout`:
  - each full row's width matches the container within 0.5 pt;
  - row heights stay within ±30%;
  - the last row is flush and unstretched;
  - an oversize panorama gets its own row;
  - nothing is clipped;
  - ratios are sanitized.

  `targetHeight` = `AppSettings.thumbnailCardSize` (`data-model.md` §6)
- [X] T031 [P] [US2] Write `BrowserRowNavigationTests` in `Tests/ImageViewerCoreTests/Domain/BrowserRowNavigationTests.swift`. In Grid, Justified, and Waterfall layouts, `↑`/`↓` select the item with the nearest horizontal center in the adjacent row or column position. The first and last rows clamp (FR-012, Q19)
- [X] T032 [P] [US2] Write thumbnail bucket and cache tests in `Tests/ImageViewerCoreTests/Domain/ThumbnailStripTests.swift`:
  - `ThumbnailCacheKey` buckets are {160, 320, 512, 768}, picking the smallest bucket ≥ card size × scale, with a max of 768;
  - the browser cache is capped at 512 entries / 96 MB and the strip cache is unchanged (research R4).
- [X] T033 [P] [US2] Write `ThumbnailBrowserFlowTests` additions in `Tests/ImageViewerMacAppTests/ThumbnailBrowserFlowTests.swift`. Use `NSHostingView` at 640 and 1280 pt for all three layouts and check:
  - no card frame exceeds the bounds (SC-002);
  - `BrowserCardView` shows the caption, ≤3 dots + `+N`, the duration badge, and the archive or lock badge;
  - `AppSettings.showCardMetadataLine` toggles the second line (`data-model.md` §6);
  - `AppSettings.folderPreviewStyle` renders collage, cover, or icon (`data-model.md` §6);
  - an encrypted archive card shows the lock badge and icon only, and never triggers a password prompt or cover decode (edge case "Corrupt / encrypted archive thumbnails").

- [X] T034 [P] [US2] Write single-view arrow tests in `Tests/ImageViewerMacAppTests/MacViewerModelTests.swift` (FR-012):
  - when zoomed beyond fit, `↑`/`↓` pan vertically through the existing `MacViewerModel.panBy(delta:)` and clamp at the image edges;
  - at fit, `↑`/`↓` do nothing;
  - `↑`/`↓` never change the image or container;
  - modals and text focus suppress them;
  - `⌘↑` is still Go Up.

### Implementation (Green)

- [X] T035 [P] [US2] Implement `JustifiedRowLayout` and `JustifiedRow` in `Sources/ImageViewerCore/Domain/JustifiedRowLayout.swift` (`data-model.md` `JustifiedRowLayout`; research R3 greedy partition) (depends on T030)
- [X] T036 [P] [US2] Implement `BrowserRowNavigator` in `Sources/ImageViewerCore/Domain/BrowserRowNavigator.swift`, working over the frames produced by each layout (depends on T031, T035)
- [X] T037 [US2] Implement bucketed `ThumbnailCacheKey` sizes in `Sources/ImageViewerCore/Domain/ThumbnailStrip.swift`. In `Sources/ImageViewerMacApp/Rendering/ThumbnailCoordinator.swift`, add a separate browser cache and archive-cover requests through `decodeArchiveThumbnail`, with XPC concurrency kept at 2 (research R4) (depends on T032)
- [X] T038 [US2] Create `@MainActor ContainerScanCoordinator` in `Sources/ImageViewerMacApp/App/ContainerScanCoordinator.swift`. It is generation-stamped and fills in:
  - media counts;
  - folder collages from the first 4 direct images in natural order (Q12, `AppSettings.folderPreviewStyle`);
  - archive covers and qualification. Encrypted archives get no cover request and no password prompt (lock badge only), and corrupt archives fail once to a placeholder with no retry;
  - aspect ratios.

  Results with a stale generation are dropped (research R5, SC-006). Depends on T012, T025, T037
- [X] T039 [P] [US2] Create `BrowserCardView` in `Sources/ImageViewerMacApp/App/BrowserCardView.swift`. It shows:
  - a middle-truncated caption and the optional second line (`AppSettings.showCardMetadataLine`);
  - tag dots ≤3 + `+N` from `BrowserItem.tags` (`data-model.md`);
  - `MM:SS`, animated, ZIP/CBZ, and lock badges (`BrowserItem.isEncryptedArchive`);
  - folder previews by `AppSettings.folderPreviewStyle`;
  - an accessibility label.

  Depends on T011
- [X] T040 [US2] Update `Sources/ImageViewerMacApp/App/ThumbnailBrowserView.swift`:
  - render `BrowserItem`s, with containers first, from `GalleryNavigationModel`;
  - add `.justified` rows in a `LazyVStack`, with relayout coalesced to ≤1 per 100 ms and a `ScrollPosition` anchor (research R3);
  - add a size slider bound to `AppSettings.thumbnailCardSize` (`data-model.md` §6), interpreted per layout (Q24);
  - add `↑`/`↓` via `BrowserRowNavigator`;
  - make container cards open via `GalleryNavigationModel.open`.

  Depends on T035–T039, T026
- [X] T041 [US2] Wire single-view `↑`/`↓` through the `NSEvent` key monitor (`GalleryArrowKey`; the CLT SDK lacks SwiftUI macro plugins) in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`. Apply a vertical `panBy(delta:)` step only when zoomed beyond fit, keep it a no-op at fit, and gate it through `ShortcutGate` (FR-012; contract C1) (depends on T034, T015)
- [X] T042 [US2] Add the `browser.justified` (existing `browser.<style>` key scheme), card badge, and accessibility keys to both `ko`/`en` `Localizable.strings` (contract C7)

**Checkpoint**: US2 works on top of US4, and T030–T034 pass.

---

## Phase 5: User Story 1 — Unified Top Toolbar, Breadcrumbs & Media Summary (Priority: P1)

**Goal**: One toolbar with these parts:

- Back/Forward;
- breadcrumbs capped at the authorized root;
- a localized media summary with a "counting…" state;
- Sort (5 keys plus a Name sub-choice that shares `naturalSortMode`);
- Layout, Tag, and Strip controls;
- the Q23 collapse order;
- fullscreen auto-hide of the toolbar and an optional cursor auto-hide.

**Independent Test**:

- **Toolbar at 640/1280 pt**: the collapse order follows Q23, and nothing overlaps.
- **Breadcrumbs**: a breadcrumb click navigates; segments above the root are locked.
- **Media summary**: shows "counting…" and then the final counts.
- **Sort**: EXIF sort shows the reading state and then re-sorts once. Changing the Name sub-choice in the toolbar is reflected in Settings (SC-007).
- **Fullscreen**: the toolbar hides, and the cursor hides after 2 s when enabled.

### Tests (Red — Write First)

- [X] T043 [P] [US1] Write `ToolbarCollapsePlannerTests` in `Tests/ImageViewerCoreTests/Domain/ToolbarCollapsePlannerTests.swift`. Cover:
  - levels follow the Q23 priority as width shrinks;
  - Back/Forward, Browser/Single, and More are always visible (`data-model.md` `ToolbarCollapsePlanner`).
- [X] T044 [P] [US1] Write `ToolbarLayoutBoundsTests` in `Tests/ImageViewerMacAppTests/ToolbarLayoutBoundsTests.swift`. Use `NSHostingView` at 640 and 1280 pt and check:
  - no overlap or clipping;
  - the Browser/Single (`⌘G`), Sidebar (`⌘L`), Favorites menu, and Back/Forward left controls are present at both widths;
  - breadcrumbs middle-truncate;
  - the summary reads `nil` → "counting…" and shows `filtered / total` when filtered (`data-model.md` `MediaSummary.filtered`).
- [X] T045 [P] [US1] Write `GalleryNavigationFlowTests` in `Tests/ImageViewerMacAppTests/GalleryNavigationFlowTests.swift`. Cover:
  - a breadcrumb click opens that container and pushes history;
  - locked segments are inert;
  - choosing a Sort key updates `AppSettings.browserSortKey` and `AppSettings.browserSortAscending` (`data-model.md` §6);
  - the Name sub-choice writes `naturalSortMode` (SC-007);
  - EXIF sort shows the reading state, then re-sorts exactly once (Q22);
  - the fullscreen cursor auto-hide follows `AppSettings.autoHideCursorInFullscreen` (`data-model.md` §6) and is suspended under modals.
- [X] T046 [P] [US1] Write XPC `captureDate` tests in `Tests/ImageViewerCoreTests/IPC/CaptureDateParsingTests.swift`. Cover:
  - the fixed POSIX `yyyy:MM:dd HH:mm:ss` format;
  - invalid or out-of-range values become `nil`;
  - an old payload without the key decodes (`data-model.md` §7 `DecoderImageMetadata.captureDate`; contract C6).

### Implementation (Green)

- [X] T047 [P] [US1] Implement `ToolbarCollapsePlanner` and `ToolbarCollapseLevel` in `Sources/ImageViewerCore/Domain/ToolbarCollapsePlanner.swift` (`data-model.md` `ToolbarCollapsePlanner`) (depends on T043)
- [X] T048 [P] [US1] Add `captureDate: Date?` to the metadata payload in `Sources/ImageViewerCore/IPC/DecoderIPCModels.swift`. Read `kCGImagePropertyExifDateTimeOriginal` in `Sources/ImageViewerDecoderService/IsolatedImageDecoder.swift` (research R7; `data-model.md` §7 `DecoderImageMetadata.captureDate`) (depends on T046)
- [X] T049 [US1] Add EXIF date loading to `ContainerScanCoordinator` with XPC concurrency 2, a session cache, and a single re-sort when complete (Q22), in `Sources/ImageViewerMacApp/App/ContainerScanCoordinator.swift` (depends on T048, T038)
- [X] T050 [US1] Create `UnifiedToolbarView` in `Sources/ImageViewerMacApp/App/UnifiedToolbarView.swift`. It contains:
  - the Browser/Single toggle (`⌘G`), the Sidebar toggle (`⌘L`), and the Favorites menu with "Add Current Folder" and the favorites list (FR-002, FR-007; uses `FavoritesStore` from T057 once US3 lands, menu hidden until then);
  - Back/Forward;
  - breadcrumbs from `ContainerLocation.breadcrumb`;
  - the media summary;
  - the Sort menu with 5 keys, ascending/descending, and the Name sub-choice, persisted to `AppSettings.browserSortKey` and `AppSettings.browserSortAscending` (`data-model.md` §6);
  - the Layout, Tag, and Strip (`⌥⌘T`) controls;
  - the More overflow, built with `ViewThatFits` and `ToolbarCollapsePlanner` (research R8).

  Depends on T047, T026, T013
- [X] T051 [P] [US1] Implement `CursorAutoHider` in `Sources/ImageViewerMacApp/Platform/CursorAutoHider.swift`. It uses `NSCursor.setHiddenUntilMouseMoves` after 2 s idle, only in fullscreen, and is suspended under modals or text focus (research R11)
- [X] T052 [US1] Embed `UnifiedToolbarView` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`. Add:
  - fullscreen auto-hide with the 12 pt hover zone;
  - `CursorAutoHider` wiring;
  - Settings controls for `AppSettings.autoHideCursorInFullscreen`, `AppSettings.containerBoundaryBehavior`, `AppSettings.mouseSideButtonAction`, `AppSettings.showCardMetadataLine`, `AppSettings.folderPreviewStyle`, `AppSettings.keepFiltersAcrossFolders`, and `AppSettings.keepRecursiveAcrossFolders` (`data-model.md` §6).

  Depends on T050, T051
- [X] T053 [US1] Add the `toolbar.*`, `breadcrumb.*`, `summary.*` (plural-aware), `sort.*`, and `settings.017.*` keys to both `ko`/`en` `Localizable.strings` (contract C7)

**Checkpoint**: US1 works on top of US4 and US2, and T043–T046 pass.

---

## Phase 6: User Story 3 — Dual-Mode Sidebar & `⌘F` Filter Bar (Priority: P1)

**Goal**: Add these parts:

- a `[Folders | Files]` sidebar with a lazy, symlink-free tree;
- `.zip`/`.cbz` leaf nodes;
- favorites (≤20, drag to reorder, unresolvable ones kept as disabled entries);
- 7-color tag filters;
- a `⌘F` filter bar that defines the single navigation set.

**Independent Test**:

- **Sidebar and tree**: toggle `[Folders | Files]`. Expanding a folder never lists symlinks, and clicking an archive leaf enters the archive.
- **Favorites**: add, remove, and reorder work. A 21st favorite or a duplicate is refused. An unresolvable favorite shows Re-authorize/Remove.
- **Filter**: `⌘F` on 1,000+ entries responds in ≤100 ms, and `←`/`→` step only through matches.
- **Modals**: while a modal is open, shortcuts are ignored.

### Tests (Red — Write First)

- [X] T054 [P] [US3] Write `FavoritesStoreTests` in `Tests/ImageViewerCoreTests/Persistence/FavoritesStoreTests.swift`. Cover:
  - `add` errors: `.duplicate`, `.limitReached` (`data-model.md` `AppSettings.favoriteFolders` ≤20), `.bookmarkTooLarge` (`FavoriteFolder.bookmark` ≤4 KB), `.notAFolder`, and `.settingsBudgetExceeded`;
  - remove and move keep the order;
  - a stale bookmark is refreshed;
  - an `.unresolvable` favorite is never auto-deleted (`data-model.md` `FavoriteFolder.state`, Q9).
- [X] T055 [P] [US3] Write `SidebarLayoutBoundsTests` in `Tests/ImageViewerMacAppTests/SidebarLayoutBoundsTests.swift`. Cover:
  - `NSHostingView` bounds at 640 and 1280 pt;
  - lazy expansion lists only non-symlink folders and archive leaves, in natural order;
  - the tree root is the authorized root;
  - there is no tree in single-file mode (Q25);
  - the filter bar opens and closes on `⌘F` and `Esc`, which clears the text first.
- [X] T056 [P] [US3] Write filter navigation-set flow tests in `Tests/ImageViewerMacAppTests/GalleryNavigationFlowTests.swift`. Cover:
  - the filtered set drives the browser, strip, `[Files]`, and `←`/`→` (Q7);
  - container jumps ignore the filter (Q20);
  - `AppSettings.keepFiltersAcrossFolders` and `AppSettings.keepRecursiveAcrossFolders` carry over or reset on navigation (`data-model.md` §6, Q15);
  - the untagged filter works;
  - recursive mode is always off inside an archive, regardless of `AppSettings.keepRecursiveAcrossFolders`, and returns to the carried-over value on leaving (FR-008).

### Implementation (Green)

- [X] T057 [P] [US3] Implement `FavoriteFolder` and `FavoritesStore` in `Sources/ImageViewerCore/Persistence/FavoritesStore.swift`, including the encoded-size pre-check (`data-model.md` `FavoriteFolder.id`, `FavoriteFolder.bookmark`, `FavoriteFolder.displayName`, `FavoriteFolder.state`; `AppSettings.favoriteFolders`; research R12; contract C5) (depends on T054, T016)
- [X] T058 [US3] Create `GallerySidebarView` in `Sources/ImageViewerMacApp/App/GallerySidebarView.swift` (an existing `SidebarView` type holds the Files list). It contains:
  - the `[Folders | Files]` segmented control;
  - a lazy `DisclosureGroup` tree using `ContainerScanner` (research R13);
  - a Favorites section with Add Current Folder, the context-menu Remove, drag to reorder, and disabled Re-authorize/Remove rows;
  - the 7-color tag filter dots plus Untagged;
  - the existing flat Files list kept as-is.

  Depends on T057, T012, T026
- [X] T059 [P] [US3] Create `FilterBarView` in `Sources/ImageViewerMacApp/App/FilterBarView.swift`. It has a text field with a 50 ms debounce, tag chips, and an `All`/`Images`/`Videos` kind picker (`data-model.md` `BrowserFilter.text`, `BrowserFilter.tags`, `BrowserFilter.kind`) (depends on T014)
- [X] T060 [US3] Wire `BrowserFilter` as the single navigation set in `GalleryNavigationModel` and `ImageViewerApp.swift`:
  - `⌘F` is a `CommandMenu` item gated by `ShortcutGate`;
  - `MediaSummary.filtered` feeds the toolbar;
  - the carry-over toggles follow `AppSettings.keepFiltersAcrossFolders` and `AppSettings.keepRecursiveAcrossFolders`;
  - recursive mode is forced off inside archives (FR-008).

  This touches `Sources/ImageViewerMacApp/App/GalleryNavigationModel.swift` and `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`. Depends on T058, T059
- [X] T061 [US3] Add the `sidebar.*`, `favorites.*`, and `filter.*` keys to both `ko`/`en` `Localizable.strings` (contract C7)

**Checkpoint**: All four stories are integrated, and T054–T056 pass.

---

## Phase 7: Polish, Performance & Verification

- [X] T062 [P] Write the `ImageViewerPerfTests` benchmarks with `ContinuousClock`:
  - `FilterPerfTests`: filtering 10,000 items takes ≤100 ms (SC-003);
  - `FirstScreenPerfTests`: with the T003 fixture, the first screen appears in ≤1 s with zero late writes after a navigate (SC-006);
  - `JustifiedLayoutPerfTests`: the layout of 10,000 items is reported.

  Files: `Tests/ImageViewerPerfTests/FilterPerfTests.swift`, `FirstScreenPerfTests.swift`, `JustifiedLayoutPerfTests.swift`
- [X] T063 [P] Add a ko/en key parity test covering every `017` key prefix (contract C7, SC-005) in `Tests/ImageViewerMacAppTests/LocalizationParityTests.swift`. Also add an `NSHostingView` accessibility audit that every new interactive control in the toolbar, sidebar, filter bar, and cards exposes a non-empty `accessibilityLabel` and `help` (FR-010), and audit `LogRedactor` coverage for the breadcrumb, tree, and favorite display names
- [X] T064 Run `swift test` plus the isolated `--scratch-path .build-tsan --sanitize=thread` and `--scratch-path .build-asan --sanitize=address` builds, and fix every finding (SC-005)
- [X] T065 Run `packaging/macos/package-macos.sh`, `packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app`, `launch-check.sh`, `e2e-acceptance-check.py`, and `verify-repo-governance.py`. Confirm the entitlements are unchanged
- [ ] T066 Manual checks from quickstart.md → Manual verification:
  - re-measure the bookmark size in the sandboxed `.app` (R12);
  - VoiceOver announces the boundary hint;
  - the cursor hides in fullscreen;
  - record SMB latency.

  Write the results in the PR description as a Principle VI disclosure
- [X] T067 [P] Update `docs/CAPABILITIES.md`, `docs/CAPABILITIES.en.md`, `docs/ROADMAP.md`, and `docs/ROADMAP.en.md`. Mark the Justified layout, unified toolbar, sidebar, filter, and virtual archive containers as Core. Mark US5 / FR-009 as deferred to `018`

---

## Dependencies & Execution Order

### Phase Dependencies

- **Setup (Phase 1)** → **Foundational (Phase 2)**: Phase 2 blocks every story.
- **US4 (Phase 3)** needs Phase 2. It provides `GalleryNavigationModel`, `XPCArchiveQualifier`, and the scope fix.
- **US2 (Phase 4)** needs US4. It uses `GalleryNavigationModel` (T026) and `XPCArchiveQualifier` (T025).
- **US1 (Phase 5)** needs US4. It uses `GalleryNavigationModel` and breadcrumbs. It also needs US2, because `ContainerScanCoordinator` (T038) feeds the summary and EXIF dates.
- **US3 (Phase 6)** needs US4 (`GalleryNavigationModel`). Its filter wiring (T060) feeds the US1 toolbar summary, so run it after US1.
- **Polish (Phase 7)**: after all stories.

### Story Independence

- US4 alone is shippable: containers, jumps, history, and boundary behavior on the existing grid.
- US2 can be demoed without US1 and US3 (cards and layout inside the existing window chrome).
- US1 and US3 are additive UI on top of the shared model. Each is testable through its own bounds
  and flow tests.

### Within Each Story

Tests (Red) come first. Then Core models and pure logic, then the MacApp model and coordinators,
then views, then wiring in `ImageViewerApp.swift`, then localization.

---

## Parallel Examples

```text
# Phase 2: all Red tests together
T004, T005, T006, T007, T008, T009
# Then independent Green tasks
T010, T013, T014, T015   (T011 → T012 sequential; T016 after T009)

# US4
T017, T018, T019, T020  →  T021, T023, T024, T028 in parallel  →  T022 → T025 → T026 → T027

# US2
T030, T031, T032, T033, T034  →  T035, T039 in parallel  →  T036, T037 → T038 → T040 → T041

# US1
T043, T044, T045, T046  →  T047, T048, T051 in parallel  →  T049 → T050 → T052

# US3
T054, T055, T056  →  T057, T059 in parallel  →  T058 → T060
```

---

## Implementation Strategy

### MVP First (US4)

1. Phases 1–2: fixtures and the pure Core foundation.
2. Phase 3 (US4): virtual containers, mixed jumps, history, Go Up, and boundary advance on the
   existing browser.
3. **Stop and validate** against the US4 Independent Test and SC-001/SC-004. This fixes the R1
   scope-loss bug on its own.

### Incremental Delivery

1. US4, then US2 (layout and cards), then US1 (toolbar), then US3 (sidebar and filter). Each
   increment keeps `swift test` and the sanitizers green.
2. Phase 7 closes SC-002/003/005/006/007 with benchmarks, parity tests, packaging, and the manual
   disclosures.

### Notes

- Never add `#if DEBUG` security branches, and never let production fall back to in-process archive
  parsing (Principle VII).
- `ImageViewerApp.swift` only receives wiring. New behavior belongs in `GalleryNavigationModel` and
  dedicated views.
- Commit after each green checkpoint. Commit messages are in Korean (Principle I).

---

## Phase 8: Convergence

- [X] T068 Hide folder and archive container cards from `browserItems` while recursive mode is effective (and skip the container scan for the browser), so recursive ON shows only the flattened images/videos list; add a flow test in `Tests/ImageViewerMacAppTests/ThumbnailBrowserFlowTests.swift` per FR-006 (contradicts)
- [X] T069 Add an "Add to Favorites" context-menu action on `[Folders]` tree folder nodes (never archive leaves) in `Sources/ImageViewerMacApp/App/GallerySidebarView.swift`, backed by a model method that reuses `FavoritesStore.add` and its duplicate/limit errors; add a flow test per FR-007 (missing)
- [X] T070 Show a localized notice when the 20-favorite limit is reached (toolbar Favorites menu and sidebar Add controls), not only a disabled control, per FR-007 (partial)
- [X] T071 Document the `PerfBudget` scaling (10× under sanitizers, 3× on CI; spec budgets apply to local uninstrumented runs) in `specs/017-flowvision-ui-ux-parity/quickstart.md`, or replace it with a sanitizer-only skip, per SC-003 / SC-006 (unrequested)

---

## Phase 9: Convergence

- [X] T072 Disarm the pending boundary confirmation on any other input — a modal overlay or text field gaining focus, `↑`/`↓` or browser selection changes, and other keys or clicks — not only on navigation and container changes, in `Sources/ImageViewerMacApp/App/GalleryNavigationModel.swift` and the key/mouse monitors; add a flow test in `Tests/ImageViewerMacAppTests/ArchiveContainerFlowTests.swift` per FR-005 and Edge Cases "Container boundary (Q17)" (partial)
- [X] T073 Scroll the browser to keep the selected item visible after the one-time EXIF capture-date re-sort (observe `captureDateResortCount` in `Sources/ImageViewerMacApp/App/ThumbnailBrowserView.swift`) per FR-002 (Q22) (partial)
