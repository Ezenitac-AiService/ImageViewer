---

description: "Actionable, TDD-ordered task list for macOS-native refactoring & Linux/Android/Intel removal"
---

# Tasks: macOS-Native Project Structure Refactoring & Linux Desktop Removal

**Input**: Design documents from `specs/007-macos-native-refactor/`

**Prerequisites**: `plan.md`, `spec.md`, `research.md`, `data-model.md`, `contracts/platform-interfaces.md`, `contracts/test-strategy.md`, `quickstart.md`, Constitution `v4.1.0`

**Tests**: **MANDATORY** per Constitution Principle III (Classical Red-Green-Refactor TDD) and `contracts/test-strategy.md` (15 testing disciplines, zero external Swift packages). All test tasks MUST be written and observed failing before their corresponding implementation tasks.

**Organization**: Tasks are grouped by user story (`US1`, `US2`, `US3`) so each story is independently implementable and testable.

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies on incomplete tasks)
- **[Story]**: User story label (`[US1]`, `[US2]`, `[US3]`) — used in user-story phases only
- Exact repository-relative file paths included in every task

---

## Phase 1: Setup (Archive & Project Scaffold)

**Purpose**: Preserve pre-cutover history under an immutable tag, remove temporary review comments, and initialize the zero-dependency Swift 6 package skeleton.

- [X] T001 Create annotated immutable archive Git tag `legacy-rust-v1.1.0-alpha.2` on the final pre-cutover Rust/Linux commit (preserving history per `FR-001` / `C5`)
- [X] T002 Remove temporary Sync Impact Report HTML comment block at the top of `.specify/memory/constitution.md` before committing `v4.1.0`
- [X] T003 Create root zero-dependency Swift 6 package manifest `Package.swift` defining `ImageViewerCore`, `ImageViewerMacApp`, `ImageViewerCoreTests`, `ImageViewerMacAppTests`, and `ImageViewerPerfTests` (no external packages, `-swift-version 6`, `platforms: [.macOS(.v15)]`)
- [X] T004 [P] Create directory layout under `Sources/ImageViewerCore/`, `Sources/ImageViewerMacApp/`, `Tests/ImageViewerCoreTests/`, `Tests/ImageViewerMacAppTests/`, and `Tests/ImageViewerPerfTests/` per `plan.md` (`ImageViewerUITests` deferred beyond milestone 1)

---

## Phase 2: Foundational (Core Domain, Security & Boundary Protocols)

**Purpose**: Blocking core types, Zero Trust security guards, overflow-safe math, and domain-owned protocols shared by all stories.

**⚠️ CRITICAL**: User Story 2 and User Story 3 CI verification depend on this phase.

### Foundational Tests (Red — Write First, Confirm Failure)

- [X] T005 [P] Write unit & property/fuzz tests for `ResourceLimits`, overflow-safe arithmetic, and `ImageFormat` concrete leaf UTIs (rejecting abstract `public.image` and scriptable/document types) in `Tests/ImageViewerCoreTests/Security/FormatAndLimitsTests.swift`
- [X] T006 [P] Write negative security & fuzz tests for leading binary magic-byte sniffing (disguised `SVG`, `MVG`, `PDF`, `EPS`, `PS`, `HTML` with `.png`/`.jpg` extensions) in `Tests/ImageViewerCoreTests/Security/MagicByteSnifferTests.swift`
- [X] T007 [P] Write negative security & fault-injection tests for path canonicalization, root-boundary delimiter checks, symlink rejection, and prefix-collision escapes in `Tests/ImageViewerCoreTests/Security/PathGuardTests.swift`
- [X] T008 [P] Write unit & negative security tests for host-path redaction and CR/LF/ANSI control-character stripping in `Tests/ImageViewerCoreTests/Security/LogRedactorTests.swift`

### Foundational Implementation (Green)

- [X] T009 [P] Implement `ImageFormat`, `CapabilityTier`, and `ViewerError` (citing `data-model.md` `ImageFormat` concrete leaf UTIs & `ViewerError` enum cases) in `Sources/ImageViewerCore/Domain/CoreTypes.swift`
- [X] T010 [P] Implement `ResourceLimits` and overflow-safe arithmetic helpers (citing `data-model.md` `ResourceLimits.maxPixelCount`, `ResourceLimits.maxCompressedFileBytes`, `ResourceLimits.maxAnimationStreamBytes`, `ResourceLimits.maxDecodedCacheEntries`, `ResourceLimits.maxSettingsFileBytes`, `ResourceLimits.defaultMinFrameDelaySeconds`) in `Sources/ImageViewerCore/Domain/ResourceLimits.swift`
- [X] T011 [P] Implement domain-owned boundary protocols (`ImageDecoding`, `FolderBookmarkStoring`, `DirectoryEnumerating`, `SettingsPersisting`, `FilePanelPresenting`) per `contracts/platform-interfaces.md` in `Sources/ImageViewerCore/Domain/PlatformProtocols.swift`
- [X] T012 Implement `MagicByteSniffer` and `FormatAllowlist` (one-shot `CGImageSourceSetAllowableTypes` helper with concrete leaf UTIs only, never `public.image`) in `Sources/ImageViewerCore/Security/MagicByteSniffer.swift` and `Sources/ImageViewerCore/Security/FormatAllowlist.swift`
- [X] T013 [P] Implement `PathGuard` (canonicalization, root-boundary check, symlink rejection) in `Sources/ImageViewerCore/Security/PathGuard.swift`
- [X] T014 [P] Implement `LogRedactor` (host-path stripping, CR/LF/control-char removal) in `Sources/ImageViewerCore/Security/LogRedactor.swift`

**Checkpoint**: `swift test --filter Security` and `FormatAndLimitsTests` pass under `-swift-version 6`.

---

## Phase 3: User Story 1 - Retire Linux Ubuntu Desktop, Android & Intel macOS (Priority: P1) 🎯 MVP

**Goal**: Completely delete retired Rust workspace, Linux packaging, and Android/Intel `x86_64` obligations from `main` and enforce clean repository governance automatically.

**Independent Test**: Archive tag `legacy-rust-v1.1.0-alpha.2` exists; zero retired files remain on `main`; `python3 packaging/verify/verify-repo-governance.py` passes with zero active Linux/Android/Intel/Rust claims outside allowed historical exceptions.

### Tests for User Story 1 (Red — Write First)

- [X] T015 [P] [US1] Write repository governance verifier test covering retired-path absence, stale-reference scan (`SC-002` exceptions: `CHANGELOG*`, `NOTICE*`, `specs/001-*`–`specs/006-*`), zero external Swift packages (`SC-007`), and bidirectional `*.md` ↔ `*.en.md` link validation in `packaging/verify/test_verify_repo_governance.py`

### Implementation for User Story 1 (Green)

- [X] T016 [US1] Delete retired Rust workspace files (`Cargo.toml`, `Cargo.lock`, `deny.toml`, `crates/`) from `main` after verifying archive tag `legacy-rust-v1.1.0-alpha.2`
- [X] T017 [P] [US1] Delete retired Linux packaging directory (`packaging/linux/`) and obsolete Rust helper script `packaging/verify/component-count.sh` from `main`
- [X] T018 [US1] Implement `packaging/verify/verify-repo-governance.py` enforcing zero retired paths, zero external Swift packages, stale-reference rules, `ko`/`en` string parity, and bidirectional doc links (depends on T015)

**Checkpoint**: User Story 1 is independently verified (`python3 -m unittest packaging/verify/test_verify_repo_governance.py` and `python3 packaging/verify/verify-repo-governance.py` pass).

---

## Phase 4: User Story 2 - Native Apple Silicon macOS App & Shared Core (Priority: P1)

**Goal**: Deliver the complete `ImageViewerCore` pipeline and native `ImageViewerMacApp` (`macOS 15+`, `arm64`, SwiftUI shell + AppKit/CoreAnimation canvas, App Sandbox + Hardened Runtime, `ko`/`en` localization) with full TDD coverage across unit, component, contract, integration, pixel-invariant, concurrency, leak, performance, and fault-injection suites.

**Independent Test**: All `ImageViewerCoreTests`, `ImageViewerMacAppTests`, and `ImageViewerPerfTests` pass; packaged `arm64` `.app` launches via `open -a`, renders `reference.png`, enforces single-file mode until parent-folder grant, and exits cleanly.

### Shared Core Tests (Red — Write First)

- [X] T019 [P] [US2] Create shared one-shot `CGImageSourceSetAllowableTypes` test bootstrap (invoked once per test process per `contracts/test-strategy.md` §2) in `Tests/ImageViewerCoreTests/Support/ImageIOTestBootstrap.swift`
- [X] T020 [P] [US2] Write unit, fault-injection & negative security tests for `SettingsStore` (`<= 64 KB`, symlink rejection, atomic write, disk-full/read-only recovery, unknown `schemaVersion`, zero legacy Rust migration) in `Tests/ImageViewerCoreTests/Persistence/SettingsStoreTests.swift`
- [X] T021 [P] [US2] Write unit & concurrency tests for `LRUDecodedCache` (`<= 8` entries) and `GenerationCoordinator` (rapid cancellation races, out-of-order discard) in `Tests/ImageViewerCoreTests/Session/CacheAndGenerationTests.swift`
- [X] T022 [P] [US2] Write component, integration & pixel-invariant tests for `ImageIODecoder` (real sample fixtures across 10 `ImageFormat` cases, EXIF orientation quadrants, ICC/Display P3 retention, `public.heics` multi-frame count, WebP zero-duration `0.1 s` fallback, decompression-bomb rejection, `kCGImageSourceShouldCache: false`) in `Tests/ImageViewerCoreTests/Media/ImageIODecoderTests.swift`
- [X] T023 [P] [US2] Write contract & fault-injection tests for `DirectoryEnumerator` (skipping symlinks, deterministic sorting, mid-session deletion) and `FolderBookmarkStoring` (stale refresh, revoked/ad-hoc CDHash invalidation fallback) in `Tests/ImageViewerCoreTests/Session/DirectoryAndBookmarkTests.swift`
- [X] T024 [P] [US2] Write regression & fuzz tests for truncated/corrupted headers and concurrent decode/evict stress in `Tests/ImageViewerCoreTests/Media/FuzzAndRegressionTests.swift`

### Shared Core Implementation (Green)

- [X] T025 [P] [US2] Implement `AppSettings` and `SettingsStore` (citing `data-model.md` `AppSettings.schemaVersion`, `AppSettings.locale`, `AppSettings.maxPixelMegapixels`, `AppSettings.slideshowIntervalSeconds`, `AppSettings.lastFolderBookmarkData`, atomic JSON in sandbox Application Support, `<= 64 KB`, symlink rejection) in `Sources/ImageViewerCore/Persistence/SettingsStore.swift`
- [X] T026 [P] [US2] Implement `LRUDecodedCache`, `ViewerSession`, `AccessMode`, `BookmarkState`, `ImageEntry`, and `GenerationCoordinator` (citing `data-model.md` `ViewerSession.accessMode`, `ViewerSession.generation`, `ViewerSession.zoomScale`, `ViewerSession.panOffset`, `ViewerSession.slideshowIntervalSeconds`, `ResourceLimits.maxDecodedCacheEntries`) in `Sources/ImageViewerCore/Session/ViewerSession.swift` and `Sources/ImageViewerCore/Session/LRUDecodedCache.swift`
- [X] T027 [P] [US2] Implement `DirectoryEnumerator` (regular non-symlink sorting, `PathGuard` integration) in `Sources/ImageViewerCore/Session/DirectoryEnumerator.swift`
- [X] T028 [US2] Implement `ImageIOMetadataReader`, `AnimationTiming` (safe `0.1 s` fallback, `public.heics` sequence handling), `DecodedImageFrame`, and `ImageIODecoder` (citing `data-model.md` `DecodedImageFrame.durationSeconds`, `DecodedImageFrame.estimatedBytes`, `kCGImageSourceShouldCache: false`, `autoreleasepool`, checked overflow math) in `Sources/ImageViewerCore/Media/ImageIODecoder.swift` (depends on T009–T014, T026)
- [X] T029 [P] [US2] Implement bilingual localization key definitions (`ko`/`en`) and safe `ViewerError` formatter in `Sources/ImageViewerCore/Localization/LocalizedStrings.swift`

### Native macOS App Tests (Red — Write First)

- [X] T030 [P] [US2] Write AppKit/ViewModel integration & rendering-geometry tests (Retina `2x` scaling, zoom/pan clamps, single-file mode disabling sibling navigation until folder grant) in `Tests/ImageViewerMacAppTests/MacViewerModelTests.swift`
- [X] T031 [P] [US2] Write `Swift Testing` + `ContinuousClock` performance & responsiveness-floor tests (CLT-portable; optional `XCTMetric` under full Xcode) in `Tests/ImageViewerPerfTests/ViewerPerformanceTests.swift`
- [X] T032 [P] [US2] Write TCC-free automated E2E Launch Services & acceptance verifier (`open -a` + `window-probe.swift` + diagnostic/clean-exit checks; interactive `AXUIElement`/VoiceOver/`XCUITest` deferred to clean-Mac acceptance / future `.xcodeproj` milestone per `R4-01`) in `packaging/verify/e2e-acceptance-check.py`

### Native macOS App Implementation (Green)

- [X] T033 [P] [US2] Implement `MacBookmarkStore`, `MacFilePanel`, `MacSystemLocale`, and earliest-startup `MacStartupAllowlist` in `Sources/ImageViewerMacApp/Platform/`
- [X] T034 [P] [US2] Create `ko.lproj/Localizable.strings` and `en.lproj/Localizable.strings` in `Sources/ImageViewerMacApp/Resources/` (`packaging/macos/Info.plist.in` in `T038` is the single source of truth for `Info.plist`)
- [X] T035 [US2] Implement AppKit/CoreAnimation `ImageCanvasView` (`NSViewRepresentable` + `CALayer`/`CAMetalLayer`, bypassing SwiftUI per-frame invalidation) and `AnimationPlayer` (sliding-window background decoding with `autoreleasepool`) in `Sources/ImageViewerMacApp/Rendering/`
- [X] T036 [US2] Implement SwiftUI shell (`ImageViewerApp` `@main`, `AppDelegate` Finder/Dock single-file open handler, `MainViewerView`, menu bar commands, `SettingsView`, `AboutView` with `edith2580` / `Ezenitac-AiService` GPLv3 §5 notices, `DiagnosticBanner`) in `Sources/ImageViewerMacApp/App/` and `Sources/ImageViewerMacApp/Views/`

**Checkpoint**: `swift test -Xswiftc -swift-version -Xswiftc 6`, TSan, and ASan passes succeed on core and macOS app tests.

---

## Phase 5: User Story 3 - Packaging, CI/CD, Governance & Bilingual Docs (Priority: P2)

**Goal**: Deliver least-privilege App Sandbox packaging, Apple Silicon CI/release workflows (`macos-15`, `macos-26`), `open -a` Launch Services verification, and synchronized Korean/English documentation.

**Independent Test**: Packaging & entitlements verifier passes, `open -a` launch verification writes valid JSON evidence on `macos-15` and `macos-26`, and `verify-repo-governance.py` confirms complete bilingual doc parity.

### Packaging & Verification Scripts

- [X] T037 [P] [US3] Create least-privilege sandbox entitlements file (`app-sandbox`, `user-selected.read-only`, `bookmarks.app-scope`; omitting `read-write`, `network.client`, `disable-library-validation`) in `packaging/macos/ImageViewer.entitlements`
- [X] T038 [US3] Rewrite `packaging/macos/Info.plist.in` (single source of truth: `LSMinimumSystemVersion=15.0`, `com.ezenitac.imageviewer`, allowed file associations) and `packaging/macos/package-macos.sh` for SwiftPM Apple Silicon `arm64` build, rendered `Info.plist` embedding, `.app` assembly, Hardened Runtime + entitlements signing, optional Developer ID notarization, and `.dmg` creation (depends on T003, T034, T037)
- [X] T039 [P] [US3] Update `packaging/verify/assert-macos-bundle.sh` to verify `arm64`-only arch, `LSMinimumSystemVersion == 15.0`, strict codesign, and exact entitlement allow/deny lists
- [X] T040 [P] [US3] Update `packaging/verify/launch-check.sh` to launch `.app` via Launch Services (`open -a`) under App Sandbox, verify window + `reference.png` + clean exit, and record signing mode (`developer-id` vs `ad-hoc`) in JSON output
- [X] T041 [P] [US3] Update `packaging/release-notes.md.in` and `packaging/verify/render-release-notes.py` to list Apple Silicon `arm64` macOS 15+, disclose `iOS` pending status & ad-hoc bookmark limitation, and document retired targets

### CI/CD Workflows

- [X] T042 [US3] Rewrite `.github/workflows/ci.yml` for Apple Silicon `macos-15` & `macos-26` running build, `-swift-version 6` strict concurrency, `swift test`, isolated `--scratch-path` TSan & ASan passes (`R4-02`), `assert-macos-bundle.sh`, `open -a` `launch-check.sh`, and TCC-free `packaging/verify/e2e-acceptance-check.py` (depends on T032, T038–T040)
- [X] T043 [P] [US3] Rewrite `.github/workflows/dependency-audit.yml` to run `packaging/verify/verify-repo-governance.py` (zero external deps, stale refs, bilingual links, `ko`/`en` parity) on `macos-15`
- [X] T044 [US3] Rewrite `.github/workflows/release.yml` for `arm64` `.dmg` build, launch verification on `macos-15` & `macos-26`, SHA-256 checksums, release notes, and DRAFT release creation (depends on T038–T041)

### Synchronized Bilingual Documentation (`ko` default + `en` counterpart)

- [X] T045 [P] [US3] Update `README.md` & `README.en.md` for Apple Silicon `macOS 15+` native Swift app, `iOS` pending disclosure, and retired targets (bidirectional links + GPLv3 notices intact)
- [X] T046 [P] [US3] Update `CHANGELOG.md` & `CHANGELOG.en.md`, `CONTRIBUTING.md` & `CONTRIBUTING.en.md`, `SECURITY.md` & `SECURITY.en.md` (including in-process `ImageIO` residual risk & N-2 rolling policy), `THIRD_PARTY_NOTICES.md` & `THIRD_PARTY_NOTICES.en.md` (zero external packages in milestone 1), and `NOTICE` & `NOTICE.en.md` (preserving `edith2580` copyright + GPLv3 §5(a)/(d) date notice)
- [X] T047 [P] [US3] Update `docs/CAPABILITIES.md` & `docs/CAPABILITIES.en.md`, `docs/FIRST_LAUNCH.md` & `docs/FIRST_LAUNCH.en.md` (single-file mode vs folder grant + ad-hoc bookmark caveat), and `.github/ISSUE_TEMPLATE/` bilingual forms

**Checkpoint**: All CI workflows, packaging scripts, and bilingual doc pairs align with Constitution `v4.1.0`.

---

## Phase 6: Final Polish & Cross-Cutting Verification

**Purpose**: End-to-end verification across all quality gates and honest disclosure of any local CLT-only gaps.

- [X] T048 Run `python3 packaging/verify/verify-repo-governance.py` and confirm `SC-001`, `SC-002`, `SC-006`, and `SC-007` pass
- [X] T049 Run `swift build -Xswiftc -swift-version -Xswiftc 6`, `swift test -Xswiftc -swift-version -Xswiftc 6`, and isolated `--scratch-path .build-tsan` / `.build-asan` sanitizer passes locally (`R4-02`), confirming zero skipped/disabled tests (`SC-003`, `SC-005`)
- [X] T050 Execute full `quickstart.md` validation checklist locally (`package-macos.sh` + `assert-macos-bundle.sh` verified; GUI `open -a`, `macos-15`/`macos-26` CI matrix, and `iOS` remain honestly disclosed as pending)

---

## Dependencies & Execution Order

### Phase Dependencies
- **Setup (Phase 1)**: Starts immediately — `T001` (archive tag) MUST complete before `T016`/`T017` (deletions).
- **Foundational (Phase 2)**: Depends on `T003`–`T004`; BLOCKS `US2` (`ImageViewerCore` & `ImageViewerMacApp`).
- **US1 (Phase 3)**: Depends on `T001`; can run in parallel with Phase 2!
- **US2 (Phase 4)**: Depends on Phase 2 completion.
- **US3 (Phase 5)**: Entitlements/docs (`T037`, `T045`–`T047`) can run in parallel; `package-macos.sh` and CI workflows depend on `US2` app targets.
- **Polish (Phase 6)**: Depends on Phases 3–5.

### Parallel Opportunities
- Foundational tests `T005`–`T008` in parallel; models `T009`–`T011`, `T013`, `T014` in parallel.
- US2 core tests `T019`–`T024` in parallel; core modules `T025`–`T027`, `T029` in parallel; app tests `T030`–`T032` in parallel.
- US3 bilingual docs `T045`–`T047` and verifiers `T039`–`T041` in parallel.

### MVP Scope
- **MVP Increment**: Phase 1 + Phase 3 (`US1` — clean archive tag + deletion of retired Rust/Linux/Android/Intel targets + governance verifier) delivers immediate risk/maintenance reduction.
- **Full Milestone 1 Delivery**: Phase 1 → Phase 2 → Phase 3 → Phase 4 (`US2`) → Phase 5 (`US3`) → Phase 6.

## Notes
- All 15 testing disciplines from `contracts/test-strategy.md` map directly to concrete tasks: Unit (`T005`, `T008`, `T020`, `T021`), Component (`T022`), Contract (`T023`, `T039`), Integration (`T022`, `T030`), Property/Fuzz (`T005`, `T006`, `T024`), Negative Security (`T006`, `T007`, `T008`, `T020`, `T022`), Concurrency/Race/Leak (`T021`, `T049`), Pixel-Invariant (`T022`), Performance/Soak (`T031`), Accessibility/Localization (`T032`, `T018`), Packaging/Entitlements/Zero-Dep (`T039`, `T018`), E2E (`T032`, `T040`), Acceptance/UAT (`T032`, `T050`), Regression/Governance (`T015`, `T018`, `T024`, `T048`), and Chaos/Fault-Injection (`T020`, `T023`).
- Every constrained field in `data-model.md` is explicitly cited in its implementing task (`T009`, `T010`, `T025`, `T026`, `T028`).

---

## Phase 7: Convergence

**Purpose**: Remaining gaps identified by `/speckit-converge` against `spec.md`, `plan.md`, `tasks.md`, and Constitution `v4.1.0`.

- [X] T051 Update `.github/ISSUE_TEMPLATE/bug_report.yml` and `.github/ISSUE_TEMPLATE/feature_request.yml` to remove stale Rust, Intel `x86_64`, `Linux`, and `Android` options and reflect Apple Silicon `arm64` `macOS 15+` and pending `iOS` status per `FR-001`, `FR-011`, `SC-002` (`contradicts`; closes remaining part of `T047`)
- [X] T052 Update both `packaging/release-notes.md.in` (add `@MACOS_15_STATUS@` and `@MACOS_26_STATUS@` placeholders) and `packaging/verify/render-release-notes.py` (remove stale `macos-x64` placeholders and read the `status` key from `launch-verification-macos-15-arm64.json` / `launch-verification-macos-26-arm64.json`) per `FR-002`, `FR-011`, `T041` (`contradicts`)
- [X] T053 Implement background cancellable decoding with `GenerationCoordinator` in `MacViewerModel` and add `AnimationPlayer` (sliding-window frame playback wrapped in `autoreleasepool`, enforcing `kCGImageSourceShouldCache: false`, `ResourceLimits.maxAnimationStreamBytes` `512 MB` budget, and `AnimationTiming` `0.1 s` safe fallback) in `Sources/ImageViewerMacApp/Rendering/AnimationPlayer.swift` per `FR-006`, `T035` (`partial`)
- [X] T054 Run isolated `--scratch-path .build-tsan` and `--scratch-path .build-asan` Swift 6 sanitizer test passes and confirm zero races, crashes, or disabled tests per `FR-008`, `T049`, `Constitution III` (`partial`)
- [X] T055 Write failing-first `MacViewerModelTests` for settings persistence/clamping and slideshow toggling, then add interactive `SettingsView` controls (`maxPixelMegapixels`, `slideshowIntervalSeconds`, `locale` persisted via `SettingsStore`) and slideshow toggle command in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` per `FR-004`, `FR-005`, `T036`, `Constitution III` (`partial`)
