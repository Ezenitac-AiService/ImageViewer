---

description: "Actionable TDD-ordered task list for 009-xpc-decoder-isolation"
---

# Tasks: Out-of-Process Decoder Isolation (`009-xpc-decoder-isolation`)

**Input**: Design documents from `specs/009-xpc-decoder-isolation/`

**Prerequisites**: `plan.md`, `spec.md`, `research.md`, `data-model.md`, `contracts/xpc-decoder-contracts.md`, `quickstart.md`, Constitution `v4.2.0`

**Tests**: **MANDATORY** per Constitution Principle III (Red-Green-Refactor TDD). All test tasks precede implementation tasks.

## Format: `[ID] [P?] [Story] Description`

---

## Phase 1: Foundational IPC Models, Protocol & Kernel Validator (TDD)

**Purpose**: Pure `Sendable` IPC types, `@objc` XPC protocol, and untrusted `IOSurface` kernel-property validator in `ImageViewerCore`.

### Tests (Red — Write First)

- [X] T001 [P] Write unit & negative security tests for `IOSurfaceValidator` (width/height mismatch, `> 150 MP` / `> 512 MB` `allocSize`, unallowlisted `OSType` pixel format, `rgba16Float` over `512 MB`, ICC profile `> 1 MB`) and `ColorSpacePayload` / `HelperHealthState` in `Tests/ImageViewerCoreTests/IPC/IOSurfaceValidatorTests.swift`

### Implementation (Green)

- [X] T002 [P] Implement `ColorSpacePayload` (`iccProfileData <= 1_048_576`), `SurfacePixelFormat` (`bgra8`, `rgb10a2Packed`, `rgba16Half`), `HelperHealthState`, and `DecoderBoundaryMetrics` (citing `data-model.md` §2–§3, §6–§7) in `Sources/ImageViewerCore/IPC/DecoderIPCModels.swift`
- [X] T003 [P] Implement `IOSurfaceValidator` cross-checking `IOSurfaceGetWidth`, `IOSurfaceGetHeight`, `IOSurfaceGetAllocSize <= 512 MB`, allowlisted `IOSurfaceGetPixelFormat`, and `iccProfileData <= 1 MB` (citing `data-model.md` §5) in `Sources/ImageViewerCore/IPC/IOSurfaceValidator.swift` (depends on T002)
- [X] T004 [P] Define `@objc public protocol ImageViewerDecoderXPCProtocol` (`inspectMetadata` and `decodeFrame` using `FileHandle`, `xpc_object_t`, bounded JSON metadata, and `ViewerError` raw code; citing `contracts/xpc-decoder-contracts.md` §1) in `Sources/ImageViewerCore/IPC/DecoderXPCProtocol.swift`

---

## Phase 2: User Story 2 - Standalone Sandboxed XPC Helper Target & Packaging (Priority: P1)

**Purpose**: Build, embed, inside-out codesign, and audit `Contents/XPCServices/DecoderService.xpc` with **standalone** minimal sandbox (`app-sandbox = true` only, NO `com.apple.security.inherit`).

### Tests (Red — Write First)

- [X] T005 [US2] Write packaging/entitlements verification checks ensuring `DecoderService.xpc` has `app-sandbox = true` **only** (rejecting `com.apple.security.inherit`, `network.*`, `user-selected.*`, `bookmarks.*`), targets `arm64` `macOS 15.0+`, passes strict `codesign`, and links zero non-system dylibs (`otool -L`) in `packaging/verify/assert-macos-bundle.sh`

### Implementation (Green)

- [X] T006 [P] [US2] Create standalone helper entitlements (`com.apple.security.app-sandbox = true` ONLY, zero `inherit`/`network`/`write`/`bookmarks`) in `packaging/macos/DecoderService.entitlements`
- [X] T007 [P] [US2] Create helper XPC bundle metadata (`com.ezenitac.imageviewer.DecoderService`, `arm64`, `LSMinimumSystemVersion = 15.0`) in `packaging/macos/DecoderService.Info.plist.in`
- [X] T008 [US2] Add `ImageViewerDecoderService` executable target (zero external packages, Swift 6 strict concurrency) in `Package.swift`
- [X] T009 [US2] Implement `IsolatedImageDecoder` (validates `MagicByteSniffer`, concrete leaf UTIs, `kCGImageSourceShouldCache: false`, overflow-safe math, EXIF `1`–`8`, adaptive `8-bit`/`bgr10a2Unorm`/`rgba16Float <= 512 MB` `IOSurface` allocation, bounded ICC `<= 1 MB`, redacted errors) in `Sources/ImageViewerDecoderService/IsolatedImageDecoder.swift` (depends on T002, T004, T008)
- [X] T010 [US2] Implement `NSXPCListener.service()` bootstrap invoking one-shot `CGImageSourceSetAllowableTypes` at earliest startup in `Sources/ImageViewerDecoderService/main.swift` (depends on T009)
- [X] T011 [US2] Update `packaging/macos/package-macos.sh` to build `ImageViewerDecoderService`, embed `Contents/XPCServices/DecoderService.xpc`, and perform inside-out Hardened Runtime codesigning (helper first, then outer `.app`) (depends on T006–T010)

---

## Phase 3: User Story 1 & 4 - Crash-Resilient `IsolatedDecoderClient` & Zero Silent Fallback (Priority: P1) 🎯 MVP

**Purpose**: Reusable XPC client with `15 s` timeout, `0` automatic same-file retries, immediate invalidation on crash/timeout/malformed reply, respawn on next file, and zero silent in-process fallback in production.

### Tests (Red — Write First)

- [X] T012 [US1] Write fault-injection tests for `IsolatedDecoderClient` verifying helper crash recovery, `15 s` timeout cancellation, malformed IPC reply rejection, `0` automatic retries on the same failed file, fresh respawn on next different file, and stale `generationID` drop in `Tests/ImageViewerMacAppTests/IsolatedDecoderClientTests.swift`

### Implementation (Green)

- [X] T013 [US1] Implement `IsolatedDecoderClient` managing reusable `NSXPCConnection`, per-request `15 s` timeout (`ContinuousClock`), `invalidationHandler`/`interruptionHandler`, `failedFileKey` tracking (`0` same-file retries), `IOSurfaceValidator` check, and fresh respawn on next image selection (citing `contracts/xpc-decoder-contracts.md` §3) in `Sources/ImageViewerMacApp/IPC/IsolatedDecoderClient.swift` (depends on T003, T004)
- [X] T014 [P] [US4] Add synchronized `ko`/`en` localized keys for helper crash, timeout, unavailable, and `IOSurface` validation errors (path-redacted) in `Sources/ImageViewerMacApp/Resources/ko.lproj/Localizable.strings` and `Sources/ImageViewerMacApp/Resources/en.lproj/Localizable.strings`

---

## Phase 4: User Story 3 - Zero-CPU-Copy Metal `IOSurface` Integration & App Wiring (Priority: P2)

**Purpose**: Wire `MacViewerModel` and `MetalImageRenderer` to consume validated `IOSurface` frames with GPU-side mipmap generation and full `008` feature parity.

### Tests (Red — Write First)

- [X] T015 [US3] Write parity tests verifying `IOSurface`-backed texture import checks, color-space propagation (`Display P3` / `sRGB`), and `NSHostingView` layout-bounds checks remain green in `Tests/ImageViewerMacAppTests/MacViewerModelTests.swift`

### Implementation (Green)

- [X] T016 [US3] Extend `MetalImageRenderer` to import validated `IOSurface` via `MTLDevice.makeTexture(descriptor:iosurface:plane:)` (`storageMode = .shared`), blit GPU-side into a private mipmapped `MTLTexture`, and run `blit.generateMipmaps(for:)` + `MPSImageLanczosScale` (zero CPU pixel copy) in `Sources/ImageViewerMacApp/Rendering/MetalImageRenderer.swift` (depends on T003, T013)
- [X] T017 [US3] Wire `MacViewerModel.scheduleDecode` to route image inspection and frame decoding through `IsolatedDecoderClient` with **zero silent in-process fallback in production** (`FR-007`), preserving EXIF `1`–`8`, animated playback, zoom/pan, Info HUD, sidebar, and slideshow transitions in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` (depends on T013, T014, T016)

---

## Phase 5: Full Verification & Release Readiness

- [X] T018 Run `swift test`, isolated `--scratch-path .build-tsan --sanitize=thread`, and `--scratch-path .build-asan --sanitize=address` (`SC-001`, `SC-003`, `SC-004`, `SC-005`)
- [X] T019 Run `packaging/macos/package-macos.sh` and `packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app` confirming both main app and embedded `DecoderService.xpc` pass `arm64`, `macOS 15.0+`, standalone entitlements, strict `codesign`, and `otool -L` zero non-system dylibs (`SC-002`)
- [X] T020 Run `python3 -m unittest packaging/verify/test_verify_repo_governance.py` and `python3 packaging/verify/verify-repo-governance.py` (`100%` `ko`/`en` parity)
- [ ] T021 Run `packaging/verify/launch-check.sh dist/ImageViewer.app packaging/verify/reference.png /tmp/launch-009.json` and `python3 packaging/verify/e2e-acceptance-check.py /tmp/launch-009.json` (`SC-005`) — *Local dual-monitor Space note: `ImageViewerMacApp` + `DecoderService.xpc` both launched with zero crash logs (`PID=9531`), while the saved window frame restored on the portrait display (`X=1416, Y=-1001, 1184x1874`) returned `isOnscreen=false`; confirm green on single-display CI `macos-15`/`macos-26`*
- [X] T022 Update `docs/CAPABILITIES.md` and `docs/CAPABILITIES.en.md` to record XPC decoder isolation status

---

## Dependencies & Execution Order

- **Phase 1 (`T001`–`T004`)** blocks Phases 2–4.
- **Phase 2 (`T005`–`T011`)** builds and embeds the standalone `DecoderService.xpc` helper.
- **Phase 3 (`T012`–`T014`)** implements crash-resilient client & diagnostics (can proceed in parallel with `T006`–`T011` once Phase 1 finishes).
- **Phase 4 (`T015`–`T017`)** connects `IOSurface` → Metal GPU mipmaps and `MacViewerModel`.
- **Phase 5 (`T018`–`T022`)** executes full verification after Phases 1–4 complete.


---

## Phase 6: Convergence

- [X] T023 Restore multi-frame animated playback (`GIF`, `APNG`, `WebP`, `HEICS`) via isolated XPC `decodeFrame(url:generationID:frameIndex:limits:)` requests (respecting `0.1 s` safe delay fallback, `GenerationCoordinator` cancellation, and `<= 512 MB` budget) plus format-specific frame-delay extraction (`UnclampedDelayTime` → `DelayTime` across GIF/APNG/WebP/HEICS, reusing shared `AnimationTiming`) in `Sources/ImageViewerDecoderService/IsolatedImageDecoder.swift` and `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` per FR-006 (partial)
- [X] T024 Ensure the non-Metal `CALayer` fallback path in `CanvasHostNSView.display(...)` can display a validated `IOSurface` frame by locking with `IOSurfaceLock(surface, .readOnly, nil)` (`defer { IOSurfaceUnlock(...) }`) and copying into an owned bitmap `CGContext` to produce a safe `CGImage` (never wrapping an unlocked base pointer) so headless/non-Metal hosts never render a blank canvas in `Sources/ImageViewerMacApp/Rendering/ImageCanvasView.swift` per FR-006, SC-003 (partial)
- [ ] T025 Re-verify `T021` (`launch-check.sh` + `e2e-acceptance-check.py`) on a single-display CI runner (`macos-15` / `macos-26`) or active Space so `window_onscreen: true` and `status: "pass"` are confirmed with embedded `DecoderService.xpc` per SC-005 (partial)


---

## Phase 7: Convergence

> Triggered by real user screenshot showing `"이미지 디코더 프로세스가 비정상 종료되었습니다. 다음 이미지를 선택하면 자동 복구됩니다."` when opening a real image in `dist/ImageViewer.app`. Our fail-closed diagnostic banner worked, while our unit tests used only `FaultInjectingTransport` and never exercised real `NSXPCConnection` + `IsolatedImageDecoder` wire serialization.

- [X] T026 Diagnose and fix the live `NSXPCConnection` failure between `ImageViewerMacApp` and `DecoderService.xpc` (inspecting `xpc_object_t` reply-block bridging / `NSXPCInterface` `setXPCType` or `IOSurface` `NSSecureCoding`, `FileHandle` sandbox read, and logging the redacted `NSError` domain/code without host paths) so real images decode and render in `dist/ImageViewer.app` in `Sources/ImageViewerCore/IPC/DecoderXPCProtocol.swift`, `Sources/ImageViewerMacApp/IPC/IsolatedDecoderClient.swift`, and `Sources/ImageViewerDecoderService/IsolatedImageDecoder.swift` per FR-001, US1 (contradicts)
- [X] T027 Add an automated real-fixture integration test exercising `IsolatedImageDecoder.decodeFrame` directly with a real `FileHandle` for `packaging/verify/reference.png` (verifying `IOSurfaceCreateXPCObject` → `IOSurfaceLookupFromXPCObject` → `IOSurfaceValidator.validate` → `MetalImageRenderer`/fallback copy) so real encoding/decoding/bridging regressions are caught by `swift test` in `Tests/ImageViewerMacAppTests/IsolatedDecoderClientTests.swift` per SC-001, SC-003 (missing)


---

## Phase 8: Convergence

> Triggered by real user report: grayscale manga JPEG (`w=617, h=960, colorModel=Gray, kCGColorSpaceGenericGrayGamma2_2, model=monochrome`) failed to open via XPC helper because `IsolatedImageDecoder.makeIOSurface(...)` passed a 1-channel monochrome `CGColorSpace` into a 4-channel BGRA `CGContext`, returning `nil`.

- [X] T028 In `IsolatedImageDecoder.makeIOSurface(...)`, always use an RGB `CGColorSpace` (defaulting to `CGColorSpace.sRGB` when `image.colorSpace?.model != .rgb`, such as monochrome/grayscale manga pages or CMYK) and update the envelope `colorSpace` accordingly so `CGContext` creation always succeeds with accurate ColorSync conversion in `Sources/ImageViewerDecoderService/IsolatedImageDecoder.swift` per FR-006 (contradicts)
- [X] T029 Add a unit test decoding a real grayscale (`kCGColorSpaceGenericGrayGamma2_2`) `CGImage` through the RGB `IOSurface` conversion path verifying non-nil `IOSurface`, `sRGB` envelope color space, and 64-byte stride alignment in `Tests/ImageViewerCoreTests/IPC/IOSurfaceValidatorTests.swift` per SC-003 (missing)
