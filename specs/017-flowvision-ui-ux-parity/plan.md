# Implementation Plan: Clean-Room Gallery UI/UX Parity & Virtual Archive Containers (`017`)

**Branch**: `017-flowvision-ui-ux-parity` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## Summary

`017` delivers Phases 1 + 2 (Q1: B). It is a clean-room, FlowVision-inspired gallery shell built from
these parts:

- unified top toolbar with authorized-root breadcrumbs, Back/Forward (`⌘[`/`⌘]`), localized media
  summary, a 5-key Sort menu, and the Q23 collapse order;
- `.justified` row waterfall using a greedy `±30%` band (Q24) and rich cards;
- dual-mode `[Folders | Files]` sidebar with a lazy tree and favorites (Q9/Q26);
- `⌘F` filter that defines the navigation set (Q7/Q20);
- `.zip`/`.cbz` treated as **virtual containers**: browsable, mixed with folders in sibling jumps
  (`⌥←`/`⌥→`, side buttons, `A`/`D`), entered and left without losing the parent security scope;
- two-press boundary advance (Q17).

The design reuses the existing pure-Core pattern: geometry, sorting, filtering, navigation, and
gating are testable value types in `ImageViewerCore`. All untrusted archive and EXIF parsing stays
in `DecoderService.xpc`. P2 (US5/FR-009) is out of scope (`018`). Existing Windows-style natural
sort stays the default everywhere (FR-011).

Key research outcomes are in [research.md](./research.md):

- R1: fix `openArchive` releasing the parent scope.
- R4: thumbnail pixel buckets up to `768 px` and a `96 MB` browser cache.
- R7: add `captureDate` to the XPC metadata.
- R12: favorites measured at about `1.2 KB` each.

## Technical Context

**Language/Version**: Swift 6 (`swift-tools-version: 6.0`, `.swiftLanguageMode(.v6)` strict concurrency); local toolchain Swift `6.4.4`; Apple Silicon `arm64`, `macOS 15.0+`

**Primary Dependencies**: Zero external packages. Apple `Foundation`, `AppKit`, `SwiftUI`, `ImageIO` (XPC helper only for untrusted parsing), and the existing `ImageViewerCore` / `DecoderService.xpc` IPC (`indexArchive`, `decodeArchiveThumbnail`, `decodeThumbnail`, `inspectMetadata`)

**Storage**: `settings.json` via `SettingsStore` (atomic, symlink-rejecting, `<= 64 KB`, `schemaVersion = 1`) with new backward-compatible fields listed in [data-model.md](./data-model.md) §6. Navigation history, EXIF date cache, and tree expansion state are memory only.

**Testing**: Swift Testing (`import Testing`) with `ContinuousClock` benchmarks in `ImageViewerPerfTests`, `NSHostingView` layout-bound tests at `640/1280 pt`, real `.zip`/`.cbz` fixtures (including encrypted and corrupt), and isolated `--scratch-path` TSan/ASan. Packaging and launch checks use the existing CI scripts.

**Target Platform**: macOS 15+ Apple Silicon (CI `macos-15`, `macos-26`)

**Project Type**: Native desktop app (SwiftUI + AppKit) with a shared Core library and a sandboxed XPC decoder helper

**Performance Goals**: `⌘F` filtering `<= 100 ms` on `1,000+` entries (SC-003, benchmarked at 10k); first screen `<= 1 s` for a `10,000`-entry folder (SC-006); on-screen control response `<= 100 ms` (constitution floor); `JustifiedRowLayout` for 10k items well under one frame budget

**Constraints**: Strict read-only archives; zero writes and zero new entitlements in `DecoderService.xpc`; CWE-22 root-boundary checks; CWE-409 caps unchanged; thumbnail cache `<= 96 MB`; XPC concurrency `2`; ko/en parity; `LogRedactor` for every path shown in UI or logs

**Scale/Scope**: Folders up to `10,000` direct entries; archives up to `ZipArchiveReader.maxAllowedEntries = 10,000`; favorites `<= 20`; history `<= 50` per window; about 12 new Core types and about 8 new or modified SwiftUI views

## Constitution Check (`v4.4.0`)

*GATE: passed before Phase 0, re-checked after Phase 1.*

| Principle | Status | Evidence / Notes |
|-----------|--------|------------------|
| I. Korean communication | PASS | User-facing replies and commits in Korean; new UI strings ship in both `ko`/`en` `Localizable.strings` |
| II. English specs/code | PASS | All spec-kit artifacts, identifiers, and doc comments in English |
| III. TDD | PASS | Every new Core type (`JustifiedRowLayout`, `BrowserFilter`, `BrowserSorter`, `SiblingContainerNavigator`, `BoundaryAdvanceArbiter`, `ShortcutGate`, `NavigationHistory`, `FavoritesStore`, `ToolbarCollapsePlanner`) gets failing tests first; `NSHostingView` bound tests for toolbar, cards, and sidebar at 640/1280 pt |
| IV. No mocks/bypass | PASS | Boundaries behind narrow domain protocols with contract-faithful implementations only: `ArchiveQualifying` (tests use the real `ZipArchiveReader` on real fixtures), `MonotonicClock` (clock), existing `FinderTagOperating`. No `#if DEBUG` security branches |
| V. Evidence-based | PASS | [research.md](./research.md) cites code lines, SDK headers, and a recorded bookmark-size measurement; doc-only claims are labelled **[DOC]** |
| VI. Skeptical verification | PASS | Residual risks listed (sandboxed bookmark size, SMB latency, VoiceOver/cursor manual checks, relayout smoothness); cancellation via generation stamps; corrupt-archive no-retry cache |
| VII. Zero Trust | PASS | Archive qualification, covers, and EXIF dates parsed only in XPC; symlinks skipped in tree, scans, and jumps; never enumerate above the authorized root; single-file mode enumerates nothing (Q25); bookmark size and count caps; settings fail closed |
| VIII. License / clean-room | PASS | FlowVision studied for UX patterns only; zero code copied; zero new dependencies |

**Gate result**: PASS. No violations, so Complexity Tracking is empty.

*Post-Design Re-Check (after Phase 1)*: **PASS**. data-model and contracts add no new entitlement, XPC selector, `NSSecureCoding` class, or dependency. All untrusted parsing stays in `DecoderService.xpc`. Every new boundary protocol (`ArchiveQualifying`, `MonotonicClock`) has a contract-faithful real implementation in tests. Residual risks are listed in research.md and the manual checks in quickstart.md.

## Project Structure

### Documentation (this feature)

```text
specs/017-flowvision-ui-ux-parity/
├── spec.md
├── plan.md              # this file
├── research.md          # Phase 0
├── data-model.md        # Phase 1
├── quickstart.md        # Phase 1
├── contracts/
│   └── gallery-navigation-contracts.md
├── checklists/requirements.md
└── tasks.md             # Phase 2 (/speckit-tasks, not created here)
```

### Source Code (repository root)

```text
Sources/
├── ImageViewerCore/
│   ├── Domain/BrowserModels.swift            # + BrowserLayoutStyle.justified, BrowserItem, ItemKind
│   ├── Domain/JustifiedRowLayout.swift       # NEW pure greedy ±30% row partition (R3)
│   ├── Domain/BrowserFilter.swift            # NEW folded-name + tag + kind filter (R6, Q20)
│   ├── Domain/BrowserSorter.swift            # NEW 5 sort keys, containers-first, FR-011 natural order (Q11/Q22/Q27)
│   ├── Domain/ToolbarCollapsePlanner.swift   # NEW Q23 collapse levels as pure function of width
│   ├── Domain/ThumbnailStrip.swift           # ThumbnailCacheKey buckets {160,320,512,768} (R4)
│   ├── Navigation/ContainerLocation.swift    # NEW .folder / .archive(parentFolder:) (R1)
│   ├── Navigation/SiblingContainerNavigator.swift # NEW folders+archives mixed jumps (R2, Q8)
│   ├── Navigation/NavigationHistory.swift    # NEW per-window ≤50, memory only (Q10)
│   ├── Navigation/BoundaryAdvanceArbiter.swift # NEW two-press state machine + MonotonicClock (R10, Q17)
│   ├── Navigation/ShortcutGate.swift         # NEW single modal/focus/access-mode gate (R9)
│   ├── Navigation/ContainerScanner.swift     # NEW one-pass direct-children listing (R5)
│   ├── Persistence/FavoritesStore.swift      # NEW ≤20 folder bookmarks, ≤4 KB each, budget check (R12, Q26)
│   ├── Persistence/SettingsStore.swift       # + new AppSettings fields (data-model §6)
│   ├── IPC/DecoderIPCModels.swift            # + optional captureDate in metadata (R7)
│   └── Session/SiblingFolderNavigator.swift  # kept; delegates to SiblingContainerNavigator
├── ImageViewerDecoderService/
│   └── IsolatedImageDecoder.swift            # read kCGImagePropertyExifDateTimeOriginal → captureDate (R7)
└── ImageViewerMacApp/
    ├── App/ImageViewerApp.swift              # wire commands (⌘↑ ⌘[ ⌘] A/D ↑/↓), side-button setting, fix openArchive scope (R1)
    ├── App/GalleryNavigationModel.swift      # NEW @MainActor container/history/boundary orchestration (keeps ImageViewerApp.swift from growing)
    ├── App/ContainerScanCoordinator.swift    # NEW generation-stamped async counts/collages/covers/EXIF (R5)
    ├── App/UnifiedToolbarView.swift          # NEW breadcrumbs, summary, sort/layout/tag/strip, collapse (R8)
    ├── App/SidebarView.swift                 # NEW [Folders | Files], lazy tree, favorites, tag dots (R13)
    ├── App/FilterBarView.swift               # NEW ⌘F slim bar
    ├── App/ThumbnailBrowserView.swift        # + justified rows, container cards, captions, tag dots, badges, ↑/↓
    ├── App/BrowserCardView.swift             # NEW rich card (caption, dots +N, MM:SS, ZIP/CBZ, lock)
    ├── Platform/CursorAutoHider.swift        # NEW NSCursor.setHiddenUntilMouseMoves idle timer (R11)
    ├── Platform/AccessibilityAnnouncer.swift # NEW NSAccessibility announcementRequested (R10)
    ├── Rendering/ThumbnailCoordinator.swift  # bucketed sizes, 96 MB browser cache, archive covers
    └── Resources/{ko,en}.lproj/Localizable.strings

Tests/
├── ImageViewerCoreTests/Domain/{JustifiedRowLayoutTests,BrowserFilterTests,BrowserSorterTests,ToolbarCollapsePlannerTests}.swift
├── ImageViewerCoreTests/Navigation/{SiblingContainerNavigatorTests,NavigationHistoryTests,BoundaryAdvanceArbiterTests,ShortcutGateTests,ContainerScannerTests}.swift
├── ImageViewerCoreTests/Persistence/{FavoritesStoreTests,SettingsStoreTests(+017 fields)}.swift
├── ImageViewerMacAppTests/{GalleryNavigationFlowTests,ArchiveContainerFlowTests,ToolbarLayoutBoundsTests,SidebarLayoutBoundsTests}.swift
└── ImageViewerPerfTests/{FilterPerfTests,JustifiedLayoutPerfTests,FirstScreenPerfTests}.swift
```

**Structure Decision**: Keep the existing three-target layout: `ImageViewerCore` for pure logic,
`ImageViewerMacApp` for UI and OS adapters, `ImageViewerDecoderService` for untrusted parsing. Add
a `Core/Navigation` folder for the container, navigation, and history types.
`ImageViewerApp.swift` (1,825 lines today) only gains wiring. The new behavior lives in
`GalleryNavigationModel` and dedicated views, which limits merge risk and review size.

## Phasing (for `/speckit-tasks`)

1. **Foundation (Core, TDD first)**: `ContainerLocation`, `ContainerScanner`, `BrowserSorter`
   (incl. FR-011 regression), `BrowserFilter`, `JustifiedRowLayout`, `NavigationHistory`,
   `ShortcutGate`, `BoundaryAdvanceArbiter`, new `AppSettings` fields, and `FavoritesStore`.
2. **US4 virtual containers**: R1 scope fix, `SiblingContainerNavigator` + `ArchiveQualifying`
   (XPC), container cards, archive covers, Go Up `⌘↑`, password-cancel restore, boundary advance.
3. **US2 browser**: justified layout, rich cards, thumbnail buckets/cache, ↑/↓ selection.
4. **US1 toolbar**: breadcrumbs, summary/counting state, sort/layout/tag/strip, collapse, Back/Forward,
   fullscreen hide + cursor.
5. **US3 sidebar + `⌘F`**: dual mode, lazy tree, favorites, filter bar, carry-over toggles.
6. **Hardening**: perf benchmarks (SC-003/SC-006), NSHostingView bounds, TSan/ASan, ko/en parity,
   `LogRedactor`, governance and packaging checks, manual VoiceOver and cursor disclosure.

## Complexity Tracking

> No constitutional violations require exceptions.
