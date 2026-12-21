# Implementation Plan: macOS-Native Project Structure Refactoring & Linux Desktop Removal

**Branch**: `007-macos-native-refactor` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

**Note**: Produced by `/speckit-plan` following Constitution `v4.1.0`, [research.md](./research.md), [data-model.md](./data-model.md), and [contracts/](./contracts/).

## Summary

Retire Linux Ubuntu Desktop, Android, Intel `x86_64` macOS, and the Rust Cargo workspace cleanly from `main` (preserving history under immutable archive Git tag `legacy-rust-v1.1.0-alpha.2`), and rebuild ImageViewer as an **Apple-only, Apple Silicon (`arm64`), macOS 15 (Sequoia)+** native **Swift 6** application with **zero external Swift package dependencies**. The architecture separates a platform-independent shared core module (`ImageViewerCore`, ready for future `iOS` reuse) from a **SwiftUI shell + AppKit/CoreAnimation hybrid rendering canvas**, enforces **least-privilege App Sandbox + Hardened Runtime**, decodes milestone 1 core formats via hardened **`ImageIO`**, persists bounded `64 KB` atomic JSON settings inside Application Support, and validates quality via a comprehensive **15-discipline test pyramid** spanning unit, component, contract, integration, property/fuzzing, negative security, concurrency/leak/sanitizer, pixel-invariant, performance/soak, accessibility/localization, packaging/entitlements, E2E (`open -a` Launch Services + `window-probe.swift` + `e2e-acceptance-check.py`; `XCUITest` deferred), acceptance/UAT, regression, and chaos/fault-injection testing.

## Technical Context

**Language/Version**: Swift 6 (`-swift-version 6`, strict concurrency; locally observed `Swift 6.4.4`, CI-verified across `macos-15` and `macos-26` toolchains with `#available` guards)

**Primary Dependencies**: Zero external Swift packages (Apple system frameworks only: `Foundation`, `SwiftUI`, `AppKit`, `CoreGraphics`, `CoreAnimation`, `ImageIO`, `UniformTypeIdentifiers`, `Security`)

**Storage**: Atomic validated JSON file at `<SandboxContainer>/Library/Application Support/ImageViewer/settings.json` (`<= 64 KB`, symlink-rejected, zero legacy Rust migration); app-scoped Security-Scoped Bookmark for optional parent-folder grant

**Testing**: 15-discipline zero-external-dependency suite using **Swift Testing** (`@Test`, `#expect`, `#require`, parameterized property/fuzz, and `ContinuousClock` responsiveness checks for CLT-only portability; optional `XCTest`/`XCTMetric` when running under full Xcode), **TSan/ASan** (isolated `--scratch-path` builds), and shell/Python/Swift verifiers (`packaging/verify/` using TCC-free `open -a` Launch Services + `window-probe.swift` + diagnostic/exit verification; interactive `AXUIElement`/VoiceOver/`XCUITest` UI scripting is separated into clean-Mac acceptance / future `.xcodeproj` milestone so CI never hangs on headless macOS TCC prompts). Full matrix in [contracts/test-strategy.md](./contracts/test-strategy.md).

**Target Platform**: Apple Silicon (`arm64`) **`macOS 15 (Sequoia)+`** (active N-2 rolling policy); shared core designed for future **`iOS` (`arm64`)** (app UI & device verification disclosed as pending). Retired/deleted from `main`: Linux Ubuntu Desktop, Android, Intel `x86_64` macOS, Rust workspace.

**Project Type**: Native macOS desktop application + shared Swift core library (`SwiftPM`)

**Performance Goals**: Interim responsiveness floor: `<= 100 ms` on-screen control response; `<= 1 s` first image in a 10,000-file folder. Smooth animation playback via `CALayer` bypassing SwiftUI per-frame view invalidation. Historical `v1.0.6` figures remain aspirational until measured by native harness.

**Constraints**: App Sandbox (`user-selected.read-only`, `bookmarks.app-scope`, zero `network.client`), Hardened Runtime, `150 MP` default pixel cap (`10–1000 MP`), `512 MB` stream/file cap, `<= 8` LRU cache, `64 KB` settings cap, concrete leaf-UTI `CGImageSourceSetAllowableTypes` one-shot startup lock, `kCGImageSourceShouldCache: false`, local host has `no xcodebuild` (CLT only).

**Scale/Scope**: Single-user desktop image viewer; 10 concrete `ImageIO` formats in milestone 1; `ko`/`en` bilingual UI & root GitHub docs; exotic formats, `.zip`/`.cbz`, XPC decoder isolation, auto-updater, and full `iOS` app UI deferred.

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle / Gate | Status | Evidence / Alignment |
|------------------|--------|----------------------|
| **I. Korean Comm & Bilingual Root Docs** | PASS | User replies & commits in Korean; root `*.md`/`*.en.md` updated in lockstep with bidirectional links. |
| **II. English Specs & Code** | PASS | All `specs/007-*`, Swift symbols, tests, and doc comments authored in English; UI strings complete in `ko`/`en`. |
| **III. TDD (NON-NEGOTIABLE)** | PASS | Red-Green-Refactor enforced across all 15 test disciplines; test tasks precede implementation in `/speckit-tasks`. |
| **IV. Zero Hardcoding / Mocking / Bypass** | PASS | Zero mocking frameworks; OS boundaries behind domain-owned Swift protocols; Swift 6 strict concurrency; zero `#if DEBUG` security bypasses. |
| **V. Evidence-Based Research** | PASS | Phase 0 `research.md` cites official Apple/GitHub docs, 2026 N-2 lifecycle, and directly observed local toolchain (`macOS 27.3`, `Swift 6.4.4`, `no xcodebuild`). |
| **VI. Skeptical Verification** | PASS | In-process `ImageIO` residual risk, ad-hoc bookmark CDHash invalidation, CLT-only local gap, and pending `iOS` verification explicitly disclosed. |
| **VII. Zero Trust Security** | PASS | Least-privilege App Sandbox, Hardened Runtime, concrete leaf-UTI one-shot allowlist, `ShouldCache: false`, compressed/pixel/settings caps, symlink rejection, redacted logs. |
| **VIII. GPLv3 & Zero-Dep Gate** | PASS | Zero external Swift packages (`SC-007`), `LICENSE` (`GPL-3.0-only`), `edith2580` attribution, `com.ezenitac.imageviewer`, `NOTICE*` preserved. |
| **Target Platforms & CI Gates** | PASS | Apple Silicon `arm64` only, `macOS 15+` N-2 policy, `macos-15` & `macos-26` CI runners, Launch Services (`open -a`) verification. |

*Post-Design Re-Check*: **PASS** — zero unjustified violations.

## Project Structure

### Documentation (this feature)

```text
specs/007-macos-native-refactor/
├── spec.md                              # Clarified & 3x-audited specification
├── plan.md                              # This file
├── research.md                          # Phase 0 evidence-based decisions
├── data-model.md                        # Phase 1 entities, caps & state machines
├── quickstart.md                        # Phase 1 validation guide
├── contracts/
│   ├── platform-interfaces.md           # Domain protocols, entitlements & Launch Services contract
│   └── test-strategy.md                 # 15-discipline comprehensive test pyramid
├── checklists/
│   └── requirements.md                  # Spec quality checklist (16/16 passing)
└── tasks.md                             # Phase 2 output (/speckit-tasks — not created here)
```

### Source Code (repository root after cutover)

```text
Package.swift                            # Swift 6 package, zero external dependencies
Sources/
├── ImageViewerCore/                     # Shared Apple-platform core (macOS + future iOS)
│   ├── Domain/                          # ImageFormat, CapabilityTier, ResourceLimits, ViewerSession, ViewerError
│   ├── Security/                        # MagicByteSniffer, PathGuard, LogRedactor, OverflowMath, FormatAllowlist
│   ├── Persistence/                     # AppSettings, SettingsStore (atomic <=64 KB JSON, symlink check)
│   ├── Session/                         # DirectoryEnumerator, LRUDecodedCache, GenerationCoordinator
│   ├── Media/                           # ImageDecoding protocol, ImageIOMetadataReader, ImageIODecoder, AnimationTiming
│   └── Localization/                    # LocalizedStringKey table & Resource helper
├── ImageViewerMacApp/                   # Native macOS 15+ arm64 app (SwiftUI + AppKit/CoreAnimation)
│   ├── App/                             # ImageViewerApp (@main), AppDelegate (Finder Open With / Dock Drop)
│   ├── Platform/                        # MacBookmarkStore, MacFilePanel, MacSystemLocale, MacStartupAllowlist
│   ├── Rendering/                       # ImageCanvasView (NSViewRepresentable + CALayer/CAMetalLayer), AnimationPlayer
│   ├── Views/                           # MainViewerView, Toolbar, SettingsView, AboutView, DiagnosticBanner
│   └── Resources/
│       ├── Info.plist                   # LSMinimumSystemVersion=15.0, Bundle ID, file associations
│       ├── ko.lproj/Localizable.strings
│       └── en.lproj/Localizable.strings
Tests/
├── ImageViewerCoreTests/                # Unit, Component, Contract, Integration, Property/Fuzz, Negative Security,
│                                        # Concurrency/Leak, Pixel-Invariant, Fault-Injection, Regression (Swift Testing)
├── ImageViewerMacAppTests/              # AppKit/ViewModel integration & rendering-geometry tests (Swift Testing)
└── ImageViewerPerfTests/                # Swift Testing + ContinuousClock responsiveness & throughput checks (CLT-portable)
# Note: ImageViewerUITests (XCUITest) is deferred to a future Xcode-project milestone.

packaging/
├── macos/
│   ├── package-macos.sh                 # SwiftPM arm64 build, .app assembly, codesign, DMG creation
│   ├── ImageViewer.entitlements         # Least-privilege App Sandbox entitlements
│   └── Info.plist.in
├── release-notes.md.in                  # Apple-only release notes (disclosing iOS pending & signing mode)
└── verify/
    ├── assert-macos-bundle.sh           # arm64, LSMinimumSystemVersion=15.0, entitlements, codesign verify
    ├── launch-check.sh                  # Launch Services (open -a) sandbox E2E verifier
    ├── verify-repo-governance.py        # Zero external deps, stale refs, bilingual links, ko/en parity
    ├── render-release-notes.py
    ├── window-probe.swift
    ├── reference.png
    └── fixtures/                        # Real sample + hostile/malformed/spoofed test fixtures

.github/workflows/
├── ci.yml                               # macos-15 & macos-26 arm64: build, tests, TSan/ASan, bundle, open -a, e2e-acceptance-check.py
├── dependency-audit.yml                 # Zero-external-dependency & license/governance audit on macos-15
└── release.yml                          # arm64 DMG build, verify on macos-15 & macos-26, checksums, DRAFT release
```

### Retired Paths Deleted from `main` (Preserved Under `legacy-rust-v1.1.0-alpha.2` Tag)
- `Cargo.toml`, `Cargo.lock`, `deny.toml`, `crates/`
- `packaging/linux/`
- Linux/Android/Intel `x86_64` CI and release workflow jobs

**Structure Decision**: Single root `Package.swift` with clean library/executable target separation (`ImageViewerCore` for future `iOS` reuse + `ImageViewerMacApp` for native `macOS 15+` `arm64`) avoids Xcode project merge pain, runs pure core tests on CLT-only hosts, enforces zero external dependencies, and supports every milestone 1 test layer from fast unit tests to TCC-free Launch Services E2E on CI (deferring an `.xcodeproj` `XCUITest` harness to a subsequent milestone).

## Implementation Phases Overview (for `/speckit-tasks`)

1. **Phase A — Governance Preservation & Clean Cutover**: Create immutable tag `legacy-rust-v1.1.0-alpha.2`; remove `Cargo.*`, `deny.toml`, `crates/`, `packaging/linux/`, and stale Linux/Android/Intel CI jobs; remove temporary Sync Impact Report comment from `constitution.md`.
2. **Phase B — Shared Core (`ImageViewerCore`) via TDD**: Write failing tests first across Unit, Property/Fuzz, Negative Security, Contract, Fault-Injection, and Concurrency layers; implement domain types, overflow math, magic-byte sniffer, path guard, log redactor, concrete leaf-UTI allowlist, bounded JSON `SettingsStore`, `LRUDecodedCache`, `DirectoryEnumerator`, and `ImageIO` decoder pipeline.
3. **Phase C — Native macOS App (`ImageViewerMacApp`)**: Implement earliest-startup `CGImageSourceSetAllowableTypes` lock, least-privilege App Sandbox bookmark store, SwiftUI shell/menu/settings/About/bilingual `.lproj` resources, and AppKit/CoreAnimation rendering canvas with cancellable background animation playback.
4. **Phase D — Full Test Pyramid Execution**: Add and run `ImageViewerMacAppTests`, `ImageViewerPerfTests` (`Swift Testing` + `ContinuousClock`), TCC-free `e2e-acceptance-check.py`, pixel-invariant tests, isolated `--scratch-path` TSan/ASan passes, and hostile-fixture tests (`XCUITest` deferred beyond milestone 1).
5. **Phase E — Packaging, CI/CD & Bilingual Docs**: Update `packaging/macos/`, `packaging/verify/`, `.github/workflows/`, `docs/CAPABILITIES*.md`, `docs/FIRST_LAUNCH*.md`, `.github/ISSUE_TEMPLATE/`, and all root Korean/English doc pairs (`README*`, `CONTRIBUTING*`, `SECURITY*`, `CHANGELOG*`, `THIRD_PARTY_NOTICES*`, `NOTICE*`).

## Complexity Tracking

> No constitutional violations require exceptions. All architectural decisions satisfy Constitution `v4.1.0` directly.
