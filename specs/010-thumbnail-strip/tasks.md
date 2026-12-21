---

description: "Actionable TDD-ordered task list for 010-thumbnail-strip"
---

# Tasks: Persistent Bottom Thumbnail Strip (`010-thumbnail-strip`)

**Input**: Design documents from `specs/010-thumbnail-strip/`

**Prerequisites**: `plan.md`, `spec.md`, `research.md`, `data-model.md`, `contracts/thumbnail-strip-contracts.md`, `quickstart.md`, Constitution `v4.2.0`

**Tests**: **MANDATORY** per Constitution Principle III (Red-Green-Refactor TDD). All test tasks precede implementation tasks.

## Format: `[ID] [P?] [Story] Description`

---

## Phase 1: Foundational Core Models & Backward-Compatible Settings (TDD)

### Tests (Red — Write First)

- [X] T001 [P] Write unit tests for `ThumbnailStripMode` (`alwaysShow` default, `nextMode()` cycle), `ThumbnailCacheKey` sanitization, `ThumbnailItemState`, `ThumbnailLRUCache` (`<= 64` entries / `<= 16 MB` eviction), and `AppSettings` legacy `007`–`009` JSON fallback to `.alwaysShow` in `Tests/ImageViewerCoreTests/Domain/ThumbnailStripTests.swift`

### Implementation (Green)

- [X] T002 [P] Implement `ThumbnailStripMode`, `ThumbnailCacheKey`, `ThumbnailItemState`, and `ThumbnailLRUCache` (citing `data-model.md` §1–§4) in `Sources/ImageViewerCore/Domain/ThumbnailStrip.swift`
- [X] T003 Extend `AppSettings` with backward-compatible optional `thumbnailStripMode` (unknown raw string safely falls back to `.alwaysShow`, `schemaVersion = 1`; citing `data-model.md` §5) in `Sources/ImageViewerCore/Persistence/SettingsStore.swift` (depends on T002)

---

## Phase 2: User Story 3 - Isolated XPC Thumbnail Decoding (`maxPixelSize: 160 px`) (Priority: P2)

### Tests (Red — Write First)

- [X] T004 [P] [US3] Write tests verifying `DecoderXPCInterface.make()` registers `IOSurface.self` on `decodeThumbnail` reply argument `0` and verifying `ThumbnailCoordinator` enforces `<= 2` concurrent visible requests and disables idle prefetch when `volumeIsLocalKey != true` (`nil`/`false`) in `Tests/ImageViewerCoreTests/IPC/IOSurfaceValidatorTests.swift` and `Tests/ImageViewerMacAppTests/MacViewerModelTests.swift`

### Implementation (Green)

- [X] T005 [US3] Extend `ImageViewerDecoderXPCProtocol` and `DecoderXPCInterface.make()` with `decodeThumbnail(generationID:fileHandle:maxPixelSize:maxCompressedBytes:maxOutputBytes:reply:)` (citing `contracts/thumbnail-strip-contracts.md` §1) in `Sources/ImageViewerCore/IPC/DecoderXPCProtocol.swift`
- [X] T006 [US3] Implement `decodeThumbnail` inside `IsolatedImageDecoder` using `kCGImageSourceCreateThumbnailFromImageAlways: true`, `kCGImageSourceCreateThumbnailWithTransform: true` (EXIF `1`–`8`), `kCGImageSourceShouldCache: false`, `effectiveCS` (`model == .rgb` / `sRGB`), and `64`-byte aligned `IOSurface` stride in `Sources/ImageViewerDecoderService/IsolatedImageDecoder.swift` (depends on T005)
- [X] T007 [US3] Add `decodeThumbnail(...)` transport/client methods on `DecoderXPCTransport`, `LiveNSXPCTransport`, and `IsolatedDecoderClient` in `Sources/ImageViewerMacApp/IPC/IsolatedDecoderClient.swift` (depends on T005)
- [X] T008 [US3] Implement `ThumbnailCoordinator` with its **own separate `IsolatedDecoderClient`**, bounded `ThumbnailLRUCache` (`<= 64` / `<= 16 MB`), `<= 2` concurrent visible requests, `±6` bounded idle prefetch at `.utility` (`volumeIsLocalKey == true` only), and safe `IOSurfaceLock(.readOnly)` → `CGImage` conversion in `Sources/ImageViewerMacApp/Rendering/ThumbnailCoordinator.swift` (depends on T002, T007)

---

## Phase 3: User Story 1 & 2 - Persistent Strip UI, Visibility Modes & `⌥⌘T` (Priority: P1) 🎯 MVP

### Tests (Red — Write First)

- [X] T009 [US1] Write `NSHostingView` layout-bounds / non-clipping tests for `ThumbnailStripView` on both landscape (`1280 pt`) and narrow portrait (`640 pt`) widths, plus tests verifying `alwaysShow` default, `⌥⌘T` cycling, persistence, `singleFile` single-item scope, and localized `ko`/`en` mode strings in `Tests/ImageViewerMacAppTests/MacViewerModelTests.swift`

### Implementation (Green)

- [X] T010 [US1] Implement `ThumbnailStripView` (`84 pt` height, `64×64 pt` thumbnails, `LazyHStack`, `ScrollViewReader` auto-scroll active item, click-to-jump, neutral `failedPlaceholder`, sanitized basename tooltip, `12 pt` bottom-edge hover reveal for `autoHide`) in `Sources/ImageViewerMacApp/App/ThumbnailStripView.swift` (depends on T008)
- [X] T011 [US2] Wire `ThumbnailStripView`, `ThumbnailCoordinator`, **`⌥⌘T`** View menu mode-cycle command, Settings `Picker` (`alwaysShow`, `autoHide`, `hidden`), and immediate persistence into `MacViewerModel` / `MainViewerView` / `SettingsView` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` (depends on T003, T010)
- [X] T012 [P] [US2] Add synchronized `ko`/`en` keys for thumbnail strip modes, menu toggle, settings label, and placeholder accessibility text in `Sources/ImageViewerMacApp/Resources/ko.lproj/Localizable.strings` and `Sources/ImageViewerMacApp/Resources/en.lproj/Localizable.strings`

---

## Phase 4: Full Verification & Release Readiness

- [X] T013 Run `swift test`, isolated `--scratch-path .build-tsan --sanitize=thread`, and `--scratch-path .build-asan --sanitize=address` (`SC-001`–`SC-005`)
- [X] T014 Run `packaging/macos/package-macos.sh` and `packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app` (`arm64`, `macOS 15.0+`, standalone `DecoderService.xpc`, `otool -L`)
- [X] T015 Run `python3 -m unittest packaging/verify/test_verify_repo_governance.py` and `python3 packaging/verify/verify-repo-governance.py` (`100%` `ko`/`en` parity)
- [X] T016 Run `packaging/verify/launch-check.sh dist/ImageViewer.app packaging/verify/reference.png /tmp/launch-010.json` and `python3 packaging/verify/e2e-acceptance-check.py /tmp/launch-010.json` (`SC-005`)
- [X] T017 Update `docs/CAPABILITIES.md` and `docs/CAPABILITIES.en.md` to record persistent bottom thumbnail strip (`Core`)

---

## Dependencies & Execution Order

- **Phase 1 (`T001`–`T003`)** blocks Phases 2–3.
- **Phase 2 (`T004`–`T008`)** blocks `T010`–`T011`.
- **Phase 3 (`T009`–`T012`)** delivers full `010-thumbnail-strip` UI and settings.
- **Phase 4 (`T013`–`T017`)** verifies everything after Phases 1–3 complete.

---

## Phase 5: Convergence

- [X] T018 [US1] Queue pending visible thumbnail requests in `ThumbnailCoordinator` when `activeVisibleCount >= 2` and drain the queue on completion/cancellation (cancelling queued entries in `cancelThumbnail(for:)`) so all visible items load without dropping per FR-005 (`partial`)
- [X] T019 [US3] Validate source image dimensions with `OverflowMath.validatePixelCount(width:height:limit:)` in `IsolatedImageDecoder.decodeThumbnail` before calling `CGImageSourceCreateThumbnailAtIndex` per FR-006 and Constitution VII (`missing`)
- [X] T020 [US3] Resolve `CGColorSpace` from `frame.metadata.colorSpace.canonicalName` (falling back safely to `CGColorSpace.sRGB`) inside `ThumbnailCoordinator.copyNSImage(from:)` instead of hardcoding `sRGB` per FR-006 (`partial`)
