# Implementation Plan: Reversible Trash Deletion (`011-trash-deletion`)

**Branch**: `011-trash-deletion` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## Summary

Implement reversible system Trash deletion (`Delete` / `⌘⌫`) and a custom in-window modal confirmation overlay (`ZStack`) with deterministic keyboard/accessibility navigation (`←`/`→` toggling **Cancel** ↔ **Move to Trash**, `Tab` reaching **"Remember my choice"**, `Enter`/`Space` on `.down` phase only, `Esc` cancel), single-item `⌘Z` Undo recovery, active slideshow pause + immutable target capture (`E1`), menu-command suppression (`C1`), and `v4.3.0` least-privilege entitlement updates (`user-selected.read-write` on main app only; `DecoderService.xpc` strictly zero-write).

## Technical Context

**Language/Version**: Swift 6 (`swift-tools-version: 6.0`, strict concurrency; Apple Silicon `arm64`, `macOS 15.0+` only)

**Primary Dependencies**: Zero external Swift packages (Apple system frameworks only)

**Storage**: Backward-compatible `AppSettings` (`schemaVersion = 1`) adding optional `confirmBeforeTrash: Bool` (defaults to `true`)

**Testing**: `Swift Testing`, isolated `--scratch-path .build-tsan` / `.build-asan`, `NSHostingView` layout-bounds tests (`1280 pt` / `640 pt`), `assert-macos-bundle.sh`, `launch-check.sh`, `verify-repo-governance.py`

**Constraints**: Constitution `v4.3.0` (`user-selected.read-write` in main app solely for Trash; standalone zero-write `DecoderService.xpc`; zero `removeItem` fallback; zero manual `NSFileCoordinator` wrap; `ko`/`en` 100% parity)

**Scale/Scope**: 3 user stories (`US1`–`US3`), 10 functional requirements (`FR-001`–`FR-010`), 5 success criteria (`SC-001`–`SC-005`)

## Constitution Check (`v4.3.0`)

| Principle | Status | Notes |
|-----------|--------|-------|
| I. Korean Comm & Bilingual Docs | PASS | Korean replies/commits; `ko`/`en` strings & docs synced |
| II. English Specs & Code | PASS | All `specs/011-*`, Swift code, tests, doc comments in English |
| III. TDD & UI Layout Bounds | PASS | Red-first tests + `NSHostingView` `1280 pt`/`640 pt` checks |
| IV. Zero Hardcoding / Bypass | PASS | Narrow `TrashFileOperator` OS boundary only; zero `#if DEBUG` bypasses |
| V. Evidence-Based | PASS | Grounded in Apple `trashItem`, `onKeyPress`, `NSFileCoordinator` docs |
| VI. Skeptical Verification | PASS | Slideshow race fix (`E1`), menu hijack fix (`C1`), fail-closed SMB/Undo |
| VII. Zero Trust Security | PASS | Main app `read-write` (Trash only); `DecoderService.xpc` zero write |
| VIII. GPLv3 & Independent Fork | PASS | Zero external packages |

*Post-Design Re-Check*: **PASS**

## Project Structure

```text
Sources/
├── ImageViewerCore/
│   ├── Domain/TrashDeletion.swift                  # TrashConfirmationButton, TrashConfirmationState, LastTrashedRecord, TrashDeletionError
│   ├── Session/ViewerSession.swift                 # removeEntry(id:), insertRestoredEntry(_:at:)
│   └── Persistence/SettingsStore.swift             # Optional confirmBeforeTrash: Bool (default true, schemaVersion = 1)
└── ImageViewerMacApp/
    ├── Platform/TrashService.swift                 # TrashFileOperator protocol + SystemTrashFileOperator (no NSFileCoordinator, no removeItem)
    ├── App/TrashConfirmationOverlay.swift          # Custom ZStack modal (@FocusState + @AccessibilityFocusState, .onKeyPress phases: .down)
    ├── App/ImageViewerApp.swift                    # Delete/⌘⌫ & ⌘Z commands, C1 menu disable + guards, E1 slideshow stop, Settings toggle, remove stale iOS footer
    └── Resources/{ko,en}.lproj/Localizable.strings # Synchronized ko/en Trash/Undo/Dialog keys

packaging/
├── macos/ImageViewer.entitlements                  # user-selected.read-write (v4.3.0)
└── verify/assert-macos-bundle.sh                   # Assert main app read-write + DecoderService.xpc zero write

Tests/
├── ImageViewerCoreTests/Domain/TrashDeletionTests.swift
└── ImageViewerMacAppTests/TrashDeletionFlowTests.swift
```

## Complexity Tracking

> No constitutional violations require exceptions.
