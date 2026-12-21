---

description: "Actionable TDD-ordered task list for 013-waterfall-and-folder-nav"
---

# Tasks: Waterfall/Grid Browser, Folder Navigation & Recursive Subfolders (`013-waterfall-and-folder-nav`)

**Input**: Design documents from `specs/013-waterfall-and-folder-nav/`

**Prerequisites**: `plan.md`, `spec.md`, `research.md`, `data-model.md`, `contracts/browser-contracts.md`, `quickstart.md`, Constitution `v4.3.0`

**Tests**: **MANDATORY** per Constitution Principle III (Red-Green-Refactor TDD). All test tasks precede implementation tasks.

## Format: `[ID] [P?] [Story] Description`

---

## Phase 1: Foundational Core Models, Recursive Enumeration & Settings (TDD)

### Tests (Red — Write First)

- [X] T001 [P] Write unit tests for `BrowserViewMode`, `BrowserLayoutStyle` (`.grid` default), `MasonryColumnDistributor` (greedy shortest-column packing, `1...8` column brackets), `SiblingFolderNavigator` (skips empty/symlinked folders, refuses escaping `authorizedParentRootURL`), recursive `DirectoryEnumerator` (`depth <= 8`, `<= 10,000`, skips symlinked dirs, relative path IDs sorted with `NaturalFilenameComparator`), and `AppSettings` legacy fallback (`grid`, `recursiveSubfoldersEnabled == false`) in `Tests/ImageViewerCoreTests/Domain/BrowserAndFolderNavTests.swift`

### Implementation (Green)

- [X] T002 [P] Implement `BrowserViewMode`, `BrowserLayoutStyle`, and `MasonryColumnDistributor` in `Sources/ImageViewerCore/Domain/BrowserModels.swift`
- [X] T003 [P] Implement `SiblingFolderNavigator` enforcing `authorizedParentRootURL` boundary (`R1`), skipping empty/symlinked dirs, and sorting with `NaturalFilenameComparator` in `Sources/ImageViewerCore/Session/SiblingFolderNavigator.swift`
- [X] T004 Extend `DirectoryEnumerator` with optional `recursive: Bool = false`, `maxDepth: Int = 8`, `maxEntries: Int = 10_000` explicit non-symlink traversal (`P2`) and relative path IDs in `Sources/ImageViewerCore/Session/DirectoryEnumerator.swift`
- [X] T005 Extend `AppSettings` with backward-compatible optional `browserLayoutStyle: BrowserLayoutStyle` (default `.grid`) and `recursiveSubfoldersEnabled: Bool` (default `false`, `schemaVersion = 1`) in `Sources/ImageViewerCore/Persistence/SettingsStore.swift` (depends on T002)

---

## Phase 2: Responsive Grid / Multi-Column `LazyVStack` Waterfall Browser UI (Priority: P1) 🎯 MVP

### Tests (Red — Write First)

- [X] T006 [US1] Write `NSHostingView` layout-bounds tests for `ThumbnailBrowserView` in both `grid` and `waterfall` modes on `1280 pt` and `640 pt` widths, plus flow tests verifying `⌘G` toggle, bottom strip hidden in `.browser` mode (`P3`), single-click opens image (`Q2: A`), `⌥←`/`⌥→` guard without parent root (`R1`), `C1` modal guards, and `ko`/`en` localization parity in `Tests/ImageViewerMacAppTests/ThumbnailBrowserFlowTests.swift`

### Implementation (Green)

- [X] T007 [US1] Implement `ThumbnailBrowserView` (responsive `Grid` + multi-column `LazyVStack` `Waterfall` via `MasonryColumnDistributor`, **zero** eager custom `Layout`, `P1`, reusing `ThumbnailCoordinator`, single-click open `Q2: A`) in `Sources/ImageViewerMacApp/App/ThumbnailBrowserView.swift` (depends on T002)
- [X] T008 [US1] Wire `viewMode`, `authorizedParentRootURL`, `⌘G` toggle, `⌥←`/`⌥→` sibling folder jump, mouse Back/Forward (`otherMouseDown` button 3/4), recursive subfolder toggle + re-index, bottom strip auto-hide in `.browser` mode (`P3`), `C1` modal guards, and Settings controls in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` (depends on T003, T004, T005, T007)
- [X] T009 [P] [US1] Add synchronized `ko`/`en` keys for browser mode, grid/waterfall styles, sibling folder nav, recursive mode, and guidance errors in `Sources/ImageViewerMacApp/Resources/ko.lproj/Localizable.strings` and `Sources/ImageViewerMacApp/Resources/en.lproj/Localizable.strings`

---

## Phase 3: Full Verification & Release Readiness

- [X] T010 Run `swift test`, isolated `--scratch-path .build-tsan --sanitize=thread`, and `--scratch-path .build-asan --sanitize=address` (`SC-001`–`SC-004`)
- [X] T011 Run `packaging/macos/package-macos.sh`, `packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app`, `launch-check.sh`, `e2e-acceptance-check.py`, and `verify-repo-governance.py` (`100%` `ko`/`en` parity)
- [X] T012 Update `docs/CAPABILITIES.md` and `docs/CAPABILITIES.en.md` to record Grid/Waterfall browser, sibling folder nav, and recursive subfolder mode (`Core`)

---

## Dependencies & Execution Order

- **Phase 1 (`T001`–`T005`)** blocks Phase 2 (`T007`–`T008`).
- **Phase 3 (`T010`–`T012`)** verifies everything end-to-end.
