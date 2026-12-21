---

description: "Actionable TDD-ordered task list for 008-core-viewer-ux"
---

# Tasks: Core macOS Viewer UX & Interaction Completion

**Input**: Design documents from `specs/008-core-viewer-ux/`

**Prerequisites**: `plan.md`, `spec.md`, `research.md`, `data-model.md`, `contracts/viewer-ux-contracts.md`, `quickstart.md`, Constitution `v4.1.0`

**Tests**: **MANDATORY** per Constitution Principle III (Red-Green-Refactor TDD). All test tasks precede implementation tasks.

## Format: `[ID] [P?] [Story] Description`

---

## Phase 1: Foundational Core Models & Contracts (TDD)

**Purpose**: Pure `Sendable` value types in `ImageViewerCore` supporting `US1`–`US5` and stabilizing `ImageDecoding` ahead of future `009-*` XPC isolation.

### Tests (Red — Write First)

- [X] T001 [P] Write unit & property tests for `ExifOrientation` (`1`–`8` + malformed fallback `.up`), `ViewTransform` clamps/reset, `ImageInfoSnapshot` basename sanitization, and `SlideshowTransitionSelector` (non-repeating `random`, duration `0.2...2.0`) in `Tests/ImageViewerCoreTests/Domain/ViewerUXCoreTests.swift`
- [X] T002 [P] Write backward-compatibility tests for `AppSettings` (`schemaVersion = 1` loading legacy `007` JSON without transition fields + clamping) in `Tests/ImageViewerCoreTests/Persistence/SettingsStoreTests.swift`

### Implementation (Green)

- [X] T003 [P] Implement `ExifOrientation`, `FitMode`, and add `ImageMetadata.exifOrientation` (citing `data-model.md` `ExifOrientation`, `ImageMetadata.exifOrientation`) in `Sources/ImageViewerCore/Domain/CoreTypes.swift`
- [X] T004 [P] Implement `ViewTransform` (citing `data-model.md` `ViewTransform.zoomScale`, `ViewTransform.panOffset`, `ViewTransform.fitMode`, `ViewTransform.quarterTurns`) in `Sources/ImageViewerCore/Domain/ViewTransform.swift`
- [X] T005 [P] Implement `ImageInfoSnapshot` (citing `data-model.md` `ImageInfoSnapshot.basename`, `ImageInfoSnapshot.format`, `ImageInfoSnapshot.pixelWidth`, `ImageInfoSnapshot.pixelHeight`, `ImageInfoSnapshot.fileSizeBytes`, `ImageInfoSnapshot.frameCount`, `ImageInfoSnapshot.exifOrientation`, `ImageInfoSnapshot.zoomPercent`) in `Sources/ImageViewerCore/Domain/ImageInfoSnapshot.swift`
- [X] T006 [P] Implement `SlideshowTransitionEffect`, `SlideshowTransitionSettings`, and `SlideshowTransitionSelector` (citing `data-model.md` `SlideshowTransitionSettings.effect`, `SlideshowTransitionSettings.durationSeconds`) in `Sources/ImageViewerCore/Domain/SlideshowTransition.swift`
- [X] T007 Extend `AppSettings` with backward-compatible optional `slideshowTransitionEffect` (unknown raw string safely falls back to `.crossfade` per `UX-B1`) and `slideshowTransitionDurationSeconds` (`schemaVersion = 1`, citing `data-model.md` `AppSettings`) in `Sources/ImageViewerCore/Persistence/SettingsStore.swift` (depends on T006)
- [X] T008 Update `ViewerSession` to use `ViewTransform`, reset rotation (`0°`) and zoom/pan (`fitToWindow`) on image switch, and add non-persisted `isInfoHUDVisible` / `isSidebarVisible` defaults (`false`) in `Sources/ImageViewerCore/Session/ViewerSession.swift` (depends on T004)

---

## Phase 2: User Story 1 - Zoom, Pan, Fit, Actual Size & Fullscreen (Priority: P1) 🎯 MVP

### Tests (Red — Write First)

- [X] T009 [US1] Write tests for zoom/pan/fit/actual-size/NaN-Inf gesture clamping and reset-on-switch in `Tests/ImageViewerMacAppTests/MacViewerModelTests.swift`

### Implementation (Green)

- [X] T010 [US1] Add pinch (`magnify(with:)`), drag/scroll pan gesture handling, and transform rendering in `Sources/ImageViewerMacApp/Rendering/ImageCanvasView.swift`
- [X] T011 [US1] Add zoom in/out (`⌘+`/`⌘-`), fit (`⌘0`), actual size (`⌘1`), and fullscreen toggle (`⌃⌘F`) commands in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`

---

## Phase 3: User Story 2 - Safe Drag-and-Drop & `-psn_*` Handling (Priority: P1)

### Tests (Red — Write First)

- [X] T012 [US2] Write negative security & unit tests for drag-and-drop filtering (reject non-file URLs & disguised `SVG`/`PDF`/`HTML`, open first valid file only on multi-file drop) and `-psn_*` argument filtering in `Tests/ImageViewerMacAppTests/MacViewerModelTests.swift`

### Implementation (Green)

- [X] T013 [US2] Implement local-file-only drag-and-drop handler (`singleFile` first-valid-only vs `folder`, balanced `startAccessingSecurityScopedResource()` / `stopAccessingSecurityScopedResource()` lifecycle per `UX-A2`) and `-psn_*` startup filter + running `application(_:open:)` re-delivery in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`

---

## Phase 4: User Story 3 - EXIF Auto-Orientation & View-Only Rotation (Priority: P1)

### Tests (Red — Write First)

- [X] T014 [P] [US3] Write integration/pixel-quadrant tests for all 8 EXIF orientation values (`1`–`8`) plus malformed tag fallback (`.up`) in `Tests/ImageViewerCoreTests/Media/ImageIODecoderTests.swift`

### Implementation (Green)

- [X] T015 [US3] Extract `kCGImagePropertyOrientation` into `ImageMetadata.exifOrientation` and provide a single shared orientation-transform helper handling all 8 EXIF orientations including mirrored `2`/`4`/`5`/`7` and dimension swaps `5`–`8` (inside `autoreleasepool`) in `Sources/ImageViewerCore/Media/ImageIODecoder.swift` (depends on T003, `UX-A1`)
- [X] T016 [US3] Wire `MacViewerModel.scheduleDecode` to use the shared EXIF-orientation helper (no unoriented direct `CGImageSourceCreateImageAtIndex` bypass per `UX-A1`) and add view-only 90° clockwise (`⌘R`) / counter-clockwise (`⇧⌘R`) rotation commands (strictly in-memory under `read-only` sandbox, reset to `0°` on image switch) in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` and `Sources/ImageViewerMacApp/Rendering/ImageCanvasView.swift`

---

## Phase 5: User Story 4 - Info HUD (`⌘I`) & Folder Sidebar (`⌘L`) (Priority: P2)

### Tests (Red — Write First)

- [X] T017 [US4] Write tests verifying Info HUD & sidebar start hidden on launch, `ImageInfoSnapshot` omits raw host paths, and `singleFile` sidebar exposes only current file + grant action in `Tests/ImageViewerMacAppTests/MacViewerModelTests.swift`

### Implementation (Green)

- [X] T018 [US4] Add toggleable Info HUD (`⌘I`, sanitizing `basename` with `LogRedactor.sanitize` per `UX-A4`) and lazy virtualized folder file list sidebar (`⌘L`, `LazyVStack`, `GenerationCoordinator` jump navigation) in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`

---

## Phase 6: User Story 5 - Slideshow Transitions, Settings/About Polish & Dylib Gate (Priority: P2)

### Tests (Red — Write First)

- [X] T019 [US5] Write tests verifying live slideshow transition/duration updates (`0.2...2.0 s`), non-repeating `random`, and instant manual navigation (no transition) in `Tests/ImageViewerMacAppTests/MacViewerModelTests.swift`

### Implementation (Green)

- [X] T020 [US5] Implement native CoreAnimation slideshow transitions (`none`, `crossfade`, `push`, `wipe`, `zoomFade`, `centerOpen`, `iris`, opaque background preventing aspect-ratio bleed, disabled on manual nav) in `Sources/ImageViewerMacApp/Rendering/ImageCanvasView.swift`
- [X] T021 [US5] Update `SettingsView` with fixed readable width (`460 pt`), wrapped `ko`/`en` text, slideshow transition effect & duration controls in seconds (`0.2...2.0 s`, immediate apply), and fork source-code link (`https://github.com/Ezenitac-AiService/ImageViewer`) in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`
- [X] T022 [P] [US5] Add synchronized `ko`/`en` keys for all new shortcuts, HUD fields, sidebar labels, transitions, and About link in `Sources/ImageViewerMacApp/Resources/ko.lproj/Localizable.strings` and `Sources/ImageViewerMacApp/Resources/en.lproj/Localizable.strings`
- [X] T023 [P] [US5] Add `otool -L` non-system dynamic library gate (rejecting `/opt/homebrew`, `/usr/local`, etc.) in `packaging/verify/assert-macos-bundle.sh`

---

## Phase 7: Verification & Polish

- [X] T024 Run `swift test`, isolated `--scratch-path .build-tsan --sanitize=thread`, and `--scratch-path .build-asan --sanitize=address` (`SC-001`–`SC-004`)
- [X] T025 Run `packaging/macos/package-macos.sh` and `packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app` confirming `arm64`, `macOS 15.0+`, least-privilege sandbox, and zero non-system dylibs (`SC-005`, `SC-006`)
- [X] T026 Run `python3 -m unittest packaging/verify/test_verify_repo_governance.py` and `python3 packaging/verify/verify-repo-governance.py` confirming `100%` `ko`/`en` string parity (`SC-004`)
- [X] T027 Run local `packaging/verify/launch-check.sh dist/ImageViewer.app packaging/verify/reference.png /tmp/launch-008.json` and `python3 packaging/verify/e2e-acceptance-check.py /tmp/launch-008.json`
- [X] T028 Update `docs/CAPABILITIES.md` and `docs/CAPABILITIES.en.md` if capability notes changed

---

## Phase 8: Real End-User Feedback Hardening (`U2`–`U6`)

### Tests (Red — Write First)

- [X] T029 [P] Write tests for untagged `sRGB` color-space assignment, embedded ICC preservation (`FR-013` / `U3`), and high-quality screentone downsampling (`FR-014` / `U2`) in `Tests/ImageViewerCoreTests/Media/ImageIODecoderTests.swift`
- [X] T030 [P] Write tests for two-phase extension-prefiltered `DirectoryEnumerator` (zero file-header reads during listing, skipping symlinks; `MagicByteSniffer` enforced on decode) (`FR-015` / `U4`) in `Tests/ImageViewerCoreTests/Session/DirectoryAndBookmarkTests.swift`
- [X] T031 [P] Write tests for `WheelNavigationDebouncer` ignoring `momentumPhase` and coalescing Mos-style `hasPreciseScrollingDeltas` bursts with `150 ms` cooldown so one tick advances exactly one image (`FR-016` / `U5`) in `Tests/ImageViewerCoreTests/Session/CacheAndGenerationTests.swift`

### Implementation (Green)

- [X] T032 Ensure `ImageIODecoder` preserves embedded ICC `CGColorSpace` untouched (do **not** clamp `CALayer.colorspace` to `sRGB`, per `UX-C1`), assigns explicit `CGColorSpace.sRGB` only for untagged/DeviceRGB images, and uses `CGInterpolationQuality.high` / Lanczos resampling for viewport downsampling (`FR-013`, `FR-014`) in `Sources/ImageViewerCore/Media/ImageIODecoder.swift` and `Sources/ImageViewerMacApp/Rendering/ImageCanvasView.swift`
- [X] T033 Update `DirectoryEnumerator` to perform fast extension-prefiltered listing with `ImageEntry.detectedFormat = nil` and zero file-header reads during enumeration while keeping `MagicByteSniffer` mandatory before decode (`FR-015`, `UX-C2`) in `Sources/ImageViewerCore/Session/DirectoryEnumerator.swift`
- [X] T034 Implement `WheelNavigationDebouncer` in `Sources/ImageViewerCore/Session/WheelNavigationDebouncer.swift` and wire it into `CanvasHostNSView.scrollWheel(with:)` (panning takes priority when zoomed in `fitMode == .manual && zoomScale > 1.0`, per `UX-C3`, `FR-016`) in `Sources/ImageViewerMacApp/Rendering/ImageCanvasView.swift`
- [X] T035 Add IINA-style immersive fullscreen (`F` key, double-click toggle, `.autoHideMenuBar`/`.autoHideDock`, hover-reveal chrome) (`FR-002` / `U6`) in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift`

---

## Dependencies & Execution Order

- **Phase 1 (`T001`–`T008`)** blocks Phases 2–6.
- Within each user story, Red test tasks precede Green implementation tasks.
- `T022` (strings) and `T023` (`otool -L`) can run in parallel with UI tasks.
- **Phase 7 (`T024`–`T028`)** executes **after** both Phases 2–6 and Phase 8 (`T029`–`T035`) complete (`UX-C4`).

## MVP Scope

- **MVP**: Phase 1 + Phase 2 (`US1`) + Phase 3 (`US2`) + Phase 4 (`US3`) delivers full everyday viewing (zoom/pan/fit/fullscreen, drag-and-drop, EXIF auto-orientation & rotation).
- **Full `008`**: Add Phase 5 (`US4`), Phase 6 (`US5`), and Phase 7 verification.


---

## Phase 9: Convergence

> Re-run Phase 7 verification (`T024`–`T027`) after completing `T036`–`T038`. Write failing-first (`Red`) tests in `Tests/ImageViewerMacAppTests/MacViewerModelTests.swift` / `Tests/ImageViewerCoreTests/Media/ImageIODecoderTests.swift` before each production edit per Constitution Principle III.

- [X] T036 Move fullscreen presentation options to `NSWindowDelegate.window(_:willUseFullScreenPresentationOptions:)` (`.fullScreen`, `.autoHideMenuBar`, `.autoHideDock`) and wire top-edge hover reveal (`12 pt` trigger zone with `NSTrackingArea` avoiding system menu-bar hot-zone collisions) to update `MacViewerModel.isTopHovering` (with Red-first state test in `MacViewerModelTests.swift`) in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` per FR-002 (partial)
- [X] T037 Update `.onDrop(of: [.fileURL], ...)` in `MainViewerView` to inspect dropped `NSItemProvider` entries sequentially in order (capped at first `64` providers to prevent DoS), validate temporary-URL / security-scoped lifetime safely inside `loadFileRepresentation` (falling back safely on failure), and open only the first valid local file via `MacViewerModel.handleDroppedURLs(_:)` (with Red-first multi-item drop test in `MacViewerModelTests.swift`) in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` per FR-003 (partial)
- [X] T038 Implement `MetalImageRenderer` (`MTKView`/`CAMetalLayer`, Apple system frameworks `Metal`/`MetalKit`/`MetalPerformanceShaders` only, zero external packages) with `isPaused = true`, `enableSetNeedsDisplay = true` (zero idle GPU loop), `framebufferOnly = false` (for `MPSImageLanczosScale`), hardware linear-light mipmapping (`generateMipmaps: true`, `MTLSamplerState` `.linear`/`.linear`/`.linear`), `CAMetalLayer.colorspace` matched to source `CGColorSpace` so wide-gamut `Display P3` ICC is never clamped (`FR-013`), GPU memory bounded within `<= 512 MB` (`FR-009`), and graceful `CALayer` (`.trilinear` + `magnificationFilter = .linear`) fallback when `MTLCreateSystemDefaultDevice() == nil` or `!MPSSupportsMTLDevice(device)`, plus unit tests in `Sources/ImageViewerMacApp/Rendering/MetalImageRenderer.swift` and `Tests/ImageViewerMacAppTests/MacViewerModelTests.swift` per FR-014 (partial)
- [X] T039 Extract a shared pure `ViewportGeometry` helper in `ImageViewerCore` (landscape/portrait viewport × `0/90/180/270°` rotation × `fitToWindow`/`actualSize`/pan clamping) used by both `CanvasHostNSView` and tests, and add deterministic unit tests for both landscape (`16:9`, e.g., `2560×1440`) and portrait (`9:16`, e.g., `1440×2560` and narrow `<= 900 pt`) viewports in `Tests/ImageViewerCoreTests/Domain/ViewerUXCoreTests.swift` and `Tests/ImageViewerMacAppTests/MacViewerModelTests.swift` per FR-001, FR-005 (missing)
- [X] T040 Sync `contentsScale` / drawable size inside `CanvasHostNSView.viewDidChangeBackingProperties()` (and fallback `imageLayer.contentsScale`), set fallback `magnificationFilter = .linear` + `minificationFilter = .trilinear`, apply `CATransition` (`FR-010`) consistently on the active host layer without conflicting with `MTKView` `needsDisplay`, and wire `ViewportGeometry` + `MetalImageRenderer` so `90°` rotated aspect fit avoids pre-rotation box clipping across landscape/portrait viewports in `Sources/ImageViewerMacApp/Rendering/ImageCanvasView.swift`; track physical dual-monitor checks via `specs/008-core-viewer-ux/quickstart.md` §5 per FR-002, FR-014 (partial)


---

## Phase 10: Convergence

> Triggered by real user screenshot review of `ImageViewer 설정` (`SettingsView`) showing clipped left labels (`최대 픽셀 상한`, `슬라이드쇼 간격`), clipped right About text (`Ezenitac-AiServic`), raw English `effect.rawValue` (`crossfade`) in Korean locale, and zero automated layout-bounds/clipping verification in `MacViewerModelTests`.

- [X] T041 Add **automated `NSHostingView` layout-bounds / non-clipping tests** (no `XCUITest` or TCC required — works on CLT-only macOS and CI) asserting that `SettingsView` (`ko` and `en`), `InfoHUDView`, and `SidebarView` report `fittingSize.width <= 460` (for `SettingsView`) / finite bounds with zero horizontal overflow, and that `AppLocale` / localized transition effect names exist in both `ko.lproj` and `en.lproj` in `Tests/ImageViewerMacAppTests/MacViewerModelTests.swift` per FR-008, FR-012, SC-006 (missing)
- [X] T042 Fix `SettingsView` macOS layout clipping by moving the About/License `VStack` **outside** the `Form` two-column label/control grid (full-width `VStack` with `.padding(20)` and proper `.frame(minWidth: 460, idealWidth: 500)` without double fixed-width `460 pt` squeezing), using compact `LabeledContent`/clean `Form` rows (or `.formStyle(.grouped)`) so neither left labels nor right controls/About text ever clip in `ko` or `en` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` per FR-012, SC-006 (contradicts)
- [X] T043 Localize all `SlideshowTransitionEffect` picker labels (`none`, `crossfade`, `push`, `wipe`, `zoomFade`, `centerOpen`, `iris`, `random`) instead of rendering raw `effect.rawValue`, with matching keys in `Sources/ImageViewerMacApp/Resources/ko.lproj/Localizable.strings` and `Sources/ImageViewerMacApp/Resources/en.lproj/Localizable.strings`, wired into `SettingsView` in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` per FR-008, FR-010, FR-012 (partial)
