# Implementation Plan: Read-Only Archive Viewer (`012-archive-viewer`)

**Branch**: `012-archive-viewer` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## Summary

Implement safe, zero-dependency, read-only `.zip` / `.cbz` archive viewing running **entirely inside `DecoderService.xpc`** (`Q3: A`) via random-access `FileHandle` seek (`Q7: A`), chunked `64 KB` raw DEFLATE streaming with `CWE-409` dynamic bounds (`C2`, `C3`), `ZipCrypto` + WinZip `AES-128/192/256` `AE-2` decryption (`C1`, `A2`), `DOSKorean`/`DOSJapanese` legacy filename decoding (`A1`), and a shared `NaturalFilenameComparator` (`windowsCompatible` 5-rule default + optional `finderStandard`, `A3`, `S1`, `S2`) applied identically to both folders and archives.

## Technical Context

**Language/Version**: Swift 6 (`swift-tools-version: 6.0`, strict concurrency; Apple Silicon `arm64`, `macOS 15.0+` only)

**Primary Dependencies**: Zero external Swift packages (`Compression`, `CommonCrypto`, `CoreFoundation`, Apple system frameworks only)

**Storage**: Backward-compatible `AppSettings` (`schemaVersion = 1`) adding optional `naturalSortMode: NaturalSortMode` (defaults to `.windowsCompatible`)

**Testing**: `Swift Testing`, isolated `--scratch-path .build-tsan` / `.build-asan`, `NSHostingView` layout-bounds tests (`1280 pt` / `640 pt`), `assert-macos-bundle.sh`, `launch-check.sh`, `verify-repo-governance.py`

**Constraints**: Constitution `v4.3.0` (zero external packages, standalone zero-write `DecoderService.xpc`, `64`-byte aligned `IOSurface`, `effectiveCS` `sRGB`, `ko`/`en` 100% parity)

**Scale/Scope**: 3 user stories (`US1`–`US3`), 10 functional requirements (`FR-001`–`FR-010`), 4 success criteria (`SC-001`–`SC-004`)

## Constitution Check (`v4.3.0`)

| Principle | Status | Notes |
|-----------|--------|-------|
| I. Korean Comm & Bilingual Docs | PASS | Korean replies/commits; `ko`/`en` strings & docs synced |
| II. English Specs & Code | PASS | All `specs/012-*`, Swift code, tests, doc comments in English |
| III. TDD & UI Layout Bounds | PASS | Red-first tests + `NSHostingView` `1280 pt`/`640 pt` checks |
| IV. Zero Hardcoding / Bypass | PASS | Pure `Sendable` ZIP reader/comparator; zero `#if DEBUG` bypasses |
| V. Evidence-Based | PASS | Grounded in WinZip `AE-2`, Apple `Compression`, Geoff Chappell, Microsoft Learn |
| VI. Skeptical Verification | PASS | `CWE-409`, `Zip Slip`, `AE-2` `CRC-32==0`, `LFH` extra length `Z1` |
| VII. Zero Trust Security | PASS | All ZIP/DEFLATE/crypto runs inside zero-write `DecoderService.xpc` |
| VIII. GPLv3 & Independent Fork | PASS | Zero external packages |

*Post-Design Re-Check*: **PASS**

## Project Structure

```text
Sources/
├── ImageViewerCore/
│   ├── Domain/NaturalFilenameComparator.swift   # Shared 5-rule windowsCompatible (default) + finderStandard
│   ├── Domain/ArchiveModels.swift               # ArchiveEntryDescriptor, ArchiveIndexResult, ArchiveError
│   ├── Session/ViewerSession.swift              # AccessMode.archive + ImageEntry.archiveDescriptor
│   ├── Persistence/SettingsStore.swift          # Optional naturalSortMode (default .windowsCompatible, schemaVersion = 1)
│   └── IPC/DecoderXPCProtocol.swift             # indexArchive, decodeArchiveEntry, decodeArchiveThumbnail
├── ImageViewerDecoderService/
│   ├── ZipArchiveReader.swift                   # Random-access ZIP/ZIP64 reader, LFH Z1 check, CWE-409 64 KB deflate, ZipCrypto & WinZip AES AE-2
│   └── IsolatedImageDecoder.swift               # Implement indexArchive, decodeArchiveEntry, decodeArchiveThumbnail
└── ImageViewerMacApp/
    ├── IPC/IsolatedDecoderClient.swift          # Forward archive XPC calls
    ├── Rendering/ThumbnailCoordinator.swift     # Route archive entries through decodeArchiveThumbnail
    ├── App/ArchivePasswordOverlay.swift         # In-window ZStack SecureField modal (Enter / Esc, zero persistence)
    ├── App/ImageViewerApp.swift                 # .zip/.cbz open & drop, Trash guard Z3, Settings naturalSortMode picker
    └── Resources/{ko,en}.lproj/Localizable.strings

packaging/macos/Info.plist.in                    # Register .zip & .cbz as Alternate handlers

Tests/
├── ImageViewerCoreTests/Domain/NaturalFilenameComparatorTests.swift
├── ImageViewerDecoderServiceTests (via ImageViewerCoreTests or target) # Note: test ZipArchiveReader via pure Core helper or MacAppTests
└── ImageViewerMacAppTests/ArchiveViewerFlowTests.swift
```

## Complexity Tracking

> Zero constitutional violations require exceptions.
> Note: Placing `ZipArchiveReader` inside `ImageViewerCore/Archive/ZipArchiveReader.swift` (using only Apple system `Compression`/`CommonCrypto`) lets `ImageViewerCoreTests` unit-test hostile ZIPs, Zip Slip, zip bombs, `ZipCrypto`, and WinZip `AES` `AE-2` directly while production callers execute **exclusively inside `DecoderService.xpc`** (`Q3: A`).
