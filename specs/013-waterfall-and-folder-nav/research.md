# Phase 0 Research: Waterfall/Grid Browser, Folder Nav & Recursive Mode (`013-waterfall-and-folder-nav`)

**Date**: 2026-12-21

## Clean-Room Policy

- Reference `netdcy/FlowVision` strictly for **feature concepts and layout methodology**; **zero verbatim FlowVision source code copied**.

## Key Evidence-Based Decisions

1. **Multi-Column `LazyVStack` Masonry (`P1`)**
   - Source: SwiftUI macOS performance guidance (custom `Layout` protocol is eager and measures all 1,000+ subviews on every resize).
   - Decision: Pre-compute column assignment via pure `MasonryColumnDistributor` (shortest-column greedy packing; aspect ratio `1.0` until thumbnail loads) and render `HStack(alignment: .top)` of `N` virtualized `LazyVStack` columns. Bracket column count cleanly (`max(2, Int(availableWidth / 180))`).

2. **Explicit Non-Symlink Recursive Enumeration (`P2`)**
   - Source: Apple `FileManager.contentsOfDirectory(at:includingPropertiesForKeys:options:)`.
   - Decision: Manual bounded BFS/DFS checking `[.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey]`, never descending into symlinked directories (`CWE-22` cycle/escape prevention), hard caps `maxDepth = 8`, `maxEntries = 10_000`, relative path IDs (`vol1/001.jpg`), sorted via shared `NaturalFilenameComparator` (`012`).

3. **Sandbox-Safe Sibling Folder Navigation (`R1`)**
   - Decision: `SiblingFolderNavigator` operates **strictly inside `authorizedParentRootURL`** (never calling `deletingLastPathComponent()` above the user-granted security scope). Skips empty and symlinked folders. Mouse side buttons (`otherMouseDown` button 3/4) call the exact same `previousSiblingFolder()` / `nextSiblingFolder()` actions.

4. **Bottom Strip Auto-Hide in Browser Mode (`P3`)**
   - Decision: Hide the `84 pt` bottom `ThumbnailStripView` while `viewMode == .browser` to avoid duplicate thumbnails; restore automatically when returning to `.singleImage`.

5. **Settings Schema Compatibility**
   - Decision: Add optional `browserLayoutStyle: BrowserLayoutStyle` (default `.grid`) and `recursiveSubfoldersEnabled: Bool` (default `false`) to `AppSettings` (`schemaVersion = 1`).
