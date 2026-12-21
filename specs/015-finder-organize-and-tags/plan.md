# Implementation Plan: Finder Integration, File Organization & Color Tags (`015-finder-organize-and-tags`)

**Branch**: `015-finder-organize-and-tags` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## Summary

Implement Step 4 of the 5-stage macOS-native roadmap clean-room (zero third-party code copied, zero external Swift packages) under **Constitution `v4.4.0`**:
- Read-only **Reveal in Finder**, **Copy File**, and **Copy Image** (`FR-001`, allowed in archive mode for parent archive / rendered image per `Q3: A`).
- Explicit user-initiated **Rename** (preserving extension, `Q6: A`), **Move to Folder**, and **Copy to Folder** with symlink/traversal/collision rejection and unified single-slot **`⌘Z` Undo** (`Q4: A`).
- **7-color Finder tagging** via `.tagNamesKey` (preserving unrelated custom tags and mapping ko/en standard aliases, `Q7: A`) with **OR-semantics tag filtering** (`Q5: A`) across sidebar, thumbnail strip, and browser views.

## Technical Context

**Language/Version**: Swift 6 (`swift-tools-version: 6.0`, strict concurrency; Apple Silicon `arm64`, `macOS 15.0+` only)

**Primary Dependencies**: Zero external Swift packages (Apple `Foundation`, `AppKit`, `CoreGraphics`, `SwiftUI` only)

**Storage**: Finder tags persisted natively via `.tagNamesKey` resource values; no changes to `settings.json` schema (`schemaVersion = 1`)

**Testing**: `Swift Testing`, isolated `--scratch-path .build-tsan` / `.build-asan`, `NSHostingView` layout tests, `assert-macos-bundle.sh`, `launch-check.sh`, `verify-repo-governance.py`

## Constitution Check (`v4.4.0`)

| Principle | Status | Notes |
|-----------|--------|-------|
| I–VI | PASS | Korean replies/commits, English specs/code/tests, TDD, zero mocks/bypass, honest manual disclosures |
| VII | PASS | Constitution `v4.4.0` explicitly permits in-scope user-initiated Rename/Move/Copy & Finder tags on main app; `DecoderService.xpc` remains zero-write |
| VIII | PASS | Clean-room implementation (zero FlowVision code copied), zero external deps |

*Post-Design Re-Check*: **PASS**

## Project Structure

```text
Sources/
├── ImageViewerCore/
│   └── Domain/FileOrganizationModels.swift         # FinderColorTag, TagFilterState, RenameFilenameValidator, FileOrganizationError, UndoableActionRecord
└── ImageViewerMacApp/
    ├── Platform/FileOrganizationService.swift      # SystemFileOrganizer, SystemFinderTagOperator, SystemClipboardAndFinderPresenter
    ├── App/RenameOverlay.swift                     # In-window ZStack rename modal (no @State — CLT compatible)
    ├── App/ImageViewerApp.swift                    # Wire actions, unified ⌘Z Undo, tag filter bar, menu commands
    └── Resources/{ko,en}.lproj/Localizable.strings # Bilingual labels, tag names, errors

Tests/
├── ImageViewerCoreTests/Domain/FileOrganizationModelsTests.swift
└── ImageViewerMacAppTests/FileOrganizationFlowTests.swift
```

## Complexity Tracking

> Zero constitutional violations require exceptions.
