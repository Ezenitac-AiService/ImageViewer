# Implementation Plan: Waterfall/Grid Browser, Folder Nav & Recursive Mode (`013-waterfall-and-folder-nav`)

**Branch**: `013-waterfall-and-folder-nav` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## Summary

Clean-room Swift 6 implementation of `FlowVision`-inspired features (zero verbatim FlowVision code): responsive **Grid / Waterfall** Thumbnail Browser (`⌘G`, multi-column `LazyVStack` via pure `MasonryColumnDistributor`, auto-hiding bottom strip), sandbox-safe **previous/next sibling folder jump** (`⌥←`/`⌥→` + mouse side buttons 3/4 strictly inside `authorizedParentRootURL`), and optional **Recursive Subfolder Mode** (default `false`, explicit non-symlink traversal, `depth <= 8`, `<= 10,000` entries, relative path IDs sorted with `NaturalFilenameComparator`).

## Technical Context

**Language/Version**: Swift 6 (`swift-tools-version: 6.0`, strict concurrency; Apple Silicon `arm64`, `macOS 15.0+` only)

**Primary Dependencies**: Zero external Swift packages (Apple system frameworks only)

**Storage**: Backward-compatible `AppSettings` (`schemaVersion = 1`) adding optional `browserLayoutStyle` (`.grid` default) and `recursiveSubfoldersEnabled` (`false` default)

**Testing**: `Swift Testing`, isolated `--scratch-path .build-tsan` / `.build-asan`, `NSHostingView` layout-bounds tests (`1280 pt` / `640 pt`), `assert-macos-bundle.sh`, `launch-check.sh`, `verify-repo-governance.py`

**Constraints**: Constitution `v4.3.0`, clean-room Swift 6 (zero copied FlowVision source), `ko`/`en` 100% parity

## Constitution Check (`v4.3.0`)

| Principle | Status | Notes |
|-----------|--------|-------|
| I–VIII | PASS | Clean-room, zero external deps, TDD, `NSHostingView` `1280`/`640 pt`, sandbox-safe `authorizedParentRootURL` |

*Post-Design Re-Check*: **PASS**

## Project Structure

```text
Sources/
├── ImageViewerCore/
│   ├── Domain/BrowserModels.swift               # BrowserViewMode, BrowserLayoutStyle, MasonryColumnDistributor
│   ├── Session/SiblingFolderNavigator.swift     # Sandbox-safe adjacent folder jump (skip empty/symlink)
│   ├── Session/DirectoryEnumerator.swift        # Optional recursive non-symlink traversal (depth <= 8, <= 10,000)
│   └── Persistence/SettingsStore.swift          # browserLayoutStyle (.grid), recursiveSubfoldersEnabled (false)
└── ImageViewerMacApp/
    ├── App/ThumbnailBrowserView.swift           # Responsive Grid / multi-column LazyVStack Waterfall browser
    ├── App/ImageViewerApp.swift                 # ⌘G toggle, ⌥←/⌥→, mouse side buttons, recursive toggle, C1 modal guards
    └── Resources/{ko,en}.lproj/Localizable.strings

Tests/
├── ImageViewerCoreTests/Domain/BrowserAndFolderNavTests.swift
└── ImageViewerMacAppTests/ThumbnailBrowserFlowTests.swift
```

## Complexity Tracking

> Zero constitutional violations require exceptions.
