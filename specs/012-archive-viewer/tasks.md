---

description: "Actionable TDD-ordered task list for 012-archive-viewer"
---

# Tasks: Read-Only Archive Viewer (`012-archive-viewer`)

**Input**: Design documents from `specs/012-archive-viewer/`

**Prerequisites**: `plan.md`, `spec.md`, `research.md`, `data-model.md`, `contracts/archive-contracts.md`, `quickstart.md`, Constitution `v4.3.0`

**Tests**: **MANDATORY** per Constitution Principle III (Red-Green-Refactor TDD). All test tasks precede implementation tasks.

## Format: `[ID] [P?] [Story] Description`

---

## Phase 1: Foundational Natural Sort, Archive Models & Settings (TDD)

### Tests (Red — Write First)

- [X] T001 [P] Write comprehensive unit tests for `NaturalFilenameComparator` (`windowsCompatible` 5-rule default: `.` < whitespace/symbols < digits < Latin < Hangul, `1.2.jpg` < `1.10.jpg`, `-2.jpg` < `-10.jpg`, `１권.jpg` < `2권.jpg`, mixed NFC/NFD, `1권/001.jpg` < `1권_외전/001.jpg`, base name before extension, 25-digit ID overflow safety `S1`, deferred leading-zero tie-break `"1권 02화"` < `"01권 03화"` and `"001.jpg"` < `"01.jpg"` < `"1.jpg"`, Strict Weak Ordering `S2`, and `finderStandard` mode) plus `AppSettings.naturalSortMode` legacy fallback (`windowsCompatible`) in `Tests/ImageViewerCoreTests/Domain/NaturalFilenameComparatorTests.swift`

### Implementation (Green)

- [X] T002 [P] Implement `NaturalSortMode` and `NaturalFilenameComparator` in `Sources/ImageViewerCore/Domain/NaturalFilenameComparator.swift` (apply identically to `DirectoryEnumerator` per `A3`)
- [X] T003 [P] Implement `ArchiveEntryDescriptor`, `ArchiveIndexResult`, and `ArchiveError` (citing `data-model.md` §2–§4) in `Sources/ImageViewerCore/Domain/ArchiveModels.swift`
- [X] T004 Extend `ViewerSession` (`AccessMode.archive`, `ImageEntry.archiveDescriptor`, `canNavigateSiblings` for `.archive`) in `Sources/ImageViewerCore/Session/ViewerSession.swift` (depends on T003)
- [X] T005 Extend `AppSettings` with backward-compatible optional `naturalSortMode: NaturalSortMode` (defaults to `.windowsCompatible`, `schemaVersion = 1`) in `Sources/ImageViewerCore/Persistence/SettingsStore.swift` (depends on T002)

---

## Phase 2: Zero-Dependency Random-Access ZIP/ZIP64 Reader & Crypto (TDD)

### Tests (Red — Write First)

- [X] T006 [P] [US3] Write unit and negative security tests for `ZipArchiveReader` (`STORE`/`DEFLATE`, ZIP64 header, `Z1` differing LFH vs CD extra field length, `A1` `DOSKorean`/`CP949` & `DOSJapanese`/`CP932` filename fallback, `Zip Slip` `../`/absolute/symlink rejection, `__MACOSX/`/`._*` filtering, `> 10,000` entry cap, `C2`/`C3` `CWE-409` streaming zip bomb cap `min(100 MB, max(compressed * 100, 1 MB))`, `ZipCrypto` decrypt + wrong password, WinZip `AES-128/192/256` `AE-2` Encrypt-then-Authenticate with `CRC-32 == 0` `C1`, and `<= 1024` UTF-8 byte password cap `A2`) in `Tests/ImageViewerCoreTests/Archive/ZipArchiveReaderTests.swift`

### Implementation (Green)

- [X] T007 [US3] Implement `ZipArchiveReader` using random-access `FileHandle` seek, `Z1` LFH signature + extra length handling, `64 KB` chunked `Compression` (`COMPRESSION_ZLIB` raw DEFLATE) streaming with live `CWE-409` bounds check, `A1` CoreFoundation legacy filename decoding, `ZipCrypto` (pure Swift), and WinZip `AES-128/192/256` `AE-2` (Apple `CommonCrypto`, buffer zeroing) in `Sources/ImageViewerCore/Archive/ZipArchiveReader.swift` (depends on T002, T003)

---

## Phase 3: Isolated XPC Archive Protocol & Service Integration (Priority: P1)

### Tests (Red — Write First)

- [X] T008 [P] [US1] Extend XPC allowlist test to confirm `decodeArchiveEntry` and `decodeArchiveThumbnail` register `IOSurface.self` on reply argument `0` in `Tests/ImageViewerCoreTests/IPC/IOSurfaceValidatorTests.swift`

### Implementation (Green)

- [X] T009 [US1] Extend `ImageViewerDecoderXPCProtocol` and `DecoderXPCInterface.make()` with `indexArchive`, `decodeArchiveEntry`, and `decodeArchiveThumbnail` (citing `contracts/archive-contracts.md` §1) in `Sources/ImageViewerCore/IPC/DecoderXPCProtocol.swift`
- [X] T010 [US1] Implement `indexArchive`, `decodeArchiveEntry`, and `decodeArchiveThumbnail` inside `IsolatedImageDecoder` delegating exclusively to `ZipArchiveReader` + existing `MagicByteSniffer` / `ImageIO` / `64`-byte aligned `IOSurface` pipeline in `Sources/ImageViewerDecoderService/IsolatedImageDecoder.swift` (depends on T007, T009)
- [X] T011 [US1] Add `indexArchive`, `decodeArchiveEntry`, and `decodeArchiveThumbnail` forwarding on `DecoderXPCTransport`, `LiveNSXPCTransport`, and `IsolatedDecoderClient` in `Sources/ImageViewerMacApp/IPC/IsolatedDecoderClient.swift` (depends on T009)
- [X] T012 [US2] Route archive `ImageEntry` items in `ThumbnailCoordinator` through `decodeArchiveThumbnail` (preserving `<= 2` visible concurrency, `<= 64` LRU, and disabling idle prefetch for archives cleanly) in `Sources/ImageViewerMacApp/Rendering/ThumbnailCoordinator.swift` (depends on T011)

---

## Phase 4: Archive Viewer UI, Password Prompt, `Info.plist.in` & Localization (Priority: P1) 🎯 MVP

### Tests (Red — Write First)

- [X] T013 [US1] Write `NSHostingView` layout-bounds tests for `ArchivePasswordOverlay` (`1280 pt` / `640 pt`), plus flow tests verifying `.zip`/`.cbz` opening, `activeArchivePassword` cleared on close/switch, `Z3` Trash deletion disabled in `.archive` mode, `SettingsView` `naturalSortMode` picker persistence, and `ko`/`en` localization parity in `Tests/ImageViewerMacAppTests/ArchiveViewerFlowTests.swift`

### Implementation (Green)

- [X] T014 [US1] Implement `ArchivePasswordOverlay` (`ZStack` modal, `SecureField`, `Enter` unlock, `Esc` cancel, `@FocusState` + `@AccessibilityFocusState`, zero persistence) in `Sources/ImageViewerMacApp/App/ArchivePasswordOverlay.swift` (depends on T003)
- [X] T015 [US1] Wire `.zip`/`.cbz` open/drop, `openArchive(url:password:)`, `activeArchivePassword` memory-only lifecycle, `Z3` Trash guard, `SettingsView` `naturalSortMode` picker, and `DirectoryEnumerator` natural sort mode propagation in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` (depends on T005, T011, T012, T014)
- [X] T016 [P] [US1] Register `.zip` (`public.zip-archive`) and `.cbz` (`cbz`) as `Alternate` handlers in `packaging/macos/Info.plist.in` (`Q6: A`)
- [X] T017 [P] [US1] Add synchronized `ko`/`en` keys for archive errors, password modal, and `naturalSortMode` settings in `Sources/ImageViewerMacApp/Resources/ko.lproj/Localizable.strings` and `Sources/ImageViewerMacApp/Resources/en.lproj/Localizable.strings`

---

## Phase 5: Full Verification & Release Readiness

- [X] T018 Run `swift test`, isolated `--scratch-path .build-tsan --sanitize=thread`, and `--scratch-path .build-asan --sanitize=address` (`SC-001`–`SC-004`)
- [X] T019 Run `packaging/macos/package-macos.sh`, `packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app`, `launch-check.sh`, `e2e-acceptance-check.py`, and `verify-repo-governance.py` (`100%` `ko`/`en` parity)
- [X] T020 Update `README.md`, `README.en.md`, `docs/CAPABILITIES.md`, and `docs/CAPABILITIES.en.md` to record `.zip`/`.cbz` read-only archive viewing (`Core`) and `windowsCompatible` default natural sorting

---

## Dependencies & Execution Order

- **Phase 1 (`T001`–`T005`)** blocks Phases 2–4.
- **Phase 2 (`T006`–`T007`)** blocks Phase 3 (`T010`).
- **Phase 3 (`T008`–`T012`)** blocks Phase 4 (`T015`).
- **Phase 5 (`T018`–`T020`)** verifies everything end-to-end.

---

## Phase 6: Convergence

- [X] T021 [US1] Re-open `ArchivePasswordOverlay` with localized `error.archiveWrongPassword` when `decodeArchiveEntry` fails on an encrypted archive entry instead of falling through to a generic error banner per FR-010 (`partial`)
- [X] T022 [US1] Pass `settings.naturalSortMode` into `DirectoryEnumerator.enumerateImages(in:sortMode:)` in `MacViewerModel.openFolder` (and keep `DirectoryEnumerating` protocol compatible via default overload) so folders and archives share identical user-selected sorting per A3 / FR-002 (`partial`)
