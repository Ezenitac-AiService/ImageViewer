# Phase 0 Research: macOS-Native Refactoring & Linux Desktop Removal

**Feature**: `007-macos-native-refactor` | **Date**: 2026-12-21 | **Constitution**: `v4.1.0`

Every decision below is backed by official Apple/GitHub documentation, 2026 security lifecycle facts, or directly observed host outputs (`macOS 27.3`, `Build 26C62`, `arm64`, `Swift 6.4.4`, `no xcodebuild`).

## 1. Host & CI Toolchain Constraints

- **Decision**: Author a pure **SwiftPM** package layout (`Package.swift`, `-swift-version 6`, zero external dependencies) for the shared core and macOS app target, paired with a deterministic shell packager (`packaging/macos/package-macos.sh`) that builds the `.app` bundle, embeds `Info.plist`, signs with Hardened Runtime + least-privilege App Sandbox entitlements, and produces the `.dmg`. Keep `.lproj/*.strings` plain localization resources so no third-party compiler (`xcstringstool`) is required.
- **Rationale**:
  - Directly observed local host runs `macOS 27.3` (`arm64`) with `Swift 6.4.4` and **no `xcodebuild`** (Command Line Tools only). Pure SwiftPM (`swift build`, `swift test`) works on both CLT-only developer hosts and full-Xcode GitHub Actions runners (`macos-15`, `macos-26`).
  - Embedding `Info.plist` (`-Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist`) and signing via native `plutil` + `codesign` avoids Xcode project XML merge conflicts and satisfies `SC-007` (zero external dependencies).
  - Interactive UI automation (`XCUITest`) is deferred to a future `.xcodeproj` milestone because headless GitHub-hosted `macos-15`+ runners block `kTCCServiceAccessibility`; milestone 1 CI uses TCC-free `open -a` + `window-probe.swift` + `e2e-acceptance-check.py`.
- **Alternatives considered**:
  - *Xcode `.xcodeproj` only*: Breaks local `swift test` without Xcode; higher merge-conflict overhead.
  - *XcodeGen*: Adds a third-party build dependency, violating `SC-007` / Principle VIII.
  - *`.xcstrings` + Homebrew `xcstringstool`*: Violates zero-external-dependency rule.

## 2. OS Deployment Target & Rolling N-2 Policy

- **Decision**: Target **macOS 15 (Sequoia)+** on **Apple Silicon (`arm64`)** exclusively, governed by an annual **N-2 rolling review policy**.
- **Rationale**:
  - As of December 2026, Apple's N-2 security support window covers `macOS 27 (Golden Gate)` (`N`), `macOS 26 (Tahoe)` (`N-1`), and `macOS 15 (Sequoia)` (`N-2`). Older releases (`macOS 14` EOL Sep 2026, `macOS 13` EOL Sep 2025, `macOS 12` EOL Sep 2024, `macOS 11` EOL late 2023) no longer receive routine `ImageIO` security patches, violating Zero Trust (Principle VII).
  - GitHub Actions official Apple Silicon runners provide **`macos-15`** and **`macos-26`**, making every declared OS target runtime-verifiable in CI (Principle VI).
  - GitHub retains only the 3 most recent Xcode versions per runner image, so pinning `-swift-version 6` and guarding post-macOS-15 APIs with `#available` prevents drift from local `Swift 6.4.4` / `macOS 27.3`.
- **Alternatives considered**:
  - *macOS 11 Big Sur+ ("widest Apple Silicon")*: Rejected — EOL since late 2023 and unverifiable on GitHub-hosted CI.
  - *Universal (`arm64` + `x86_64`)*: Rejected per user decision (`C2`) — removes Intel build/verification cost and aligns with Apple Silicon focus.

## 3. UI & Rendering Architecture (Hybrid SwiftUI + AppKit/CoreAnimation)

- **Decision**: Use **SwiftUI** for the app shell, menu bar commands, toolbar, settings sheet, diagnostics banners, and About dialog; use an **AppKit/CoreAnimation (`NSViewRepresentable` + layer-backed `NSView` / `CALayer` / `CAMetalLayer`)** canvas for image and animated-sequence rendering.
- **Rationale**:
  - Driving animated GIF/WebP/HEICS frames via SwiftUI `TimelineView`/`Image(nsImage:)` triggers full view-hierarchy invalidation per frame, spiking CPU and battery use.
  - Updating `CALayer.contents` directly inside an AppKit-bridged view bypasses SwiftUI layout diffing and composites on the macOS render server, while wrapping decode batches in `autoreleasepool` bounds transient Core Graphics memory.
- **Alternatives considered**:
  - *Pure SwiftUI `Image` + `Timer`*: Rejected due to per-frame layout invalidation overhead.
  - *Pure AppKit (`NSWindowController` / nibs)*: Unnecessarily verbose for settings/chrome/future `iOS` core sharing.

## 4. `ImageIO` Decoding, Security & Known Format Quirks

- **Decision**: Decode milestone 1 core formats via Apple **`ImageIO`** (`CGImageSource`) using:
  1. One-shot process-wide `CGImageSourceSetAllowableTypes(_:)` (officially available on **`macOS 14.2+` / `iOS 17.2+`**, so natively available on `macOS 15+` with no fallback shim) called at earliest app startup (and once per test process bootstrap) with **concrete leaf UTIs only** (`public.jpeg`, `public.png`, `com.compuserve.gif`, `com.microsoft.bmp`, `public.tiff`, `org.webmproject.webp`, `com.microsoft.ico`, `public.heic`, `public.heics`, `public.avif`) — **never** abstract `public.image` (which encompasses vector/document formats like `public.svg-image`).
  2. Leading binary magic-byte sniffing *before* passing bytes/URLs to `ImageIO`, rejecting `SVG`, `MVG`, `PDF`, `EPS`, `PS`, and `HTML` even when disguised with raster extensions.
  3. Compressed input byte cap prior to decoding (`512 MB` max stream/file cap), `kCGImageSourceShouldCache: false`, overflow-safe dimension/stride checks (`150 MP` default cap, `10–1000 MP` clamp), and `kCGImageSourceThumbnailMaxPixelSize` for downsampled viewport/thumbnail decodes.
  4. Explicit `public.heics` handling for animated HEIF sequences and a safe zero/missing frame-duration fallback (`0.1 s`) for animated WebP/GIF quirks.
  5. Background serial/bounded decoding wrapped in `autoreleasepool` with cancellation generation tokens so out-of-order tasks cannot overwrite current frames (especially critical for CPU-heavy `AVIF` software fallback).
- **Rationale**: Official Apple `ImageIO` security guidance, WebKit decoder-hardening precedent, and documented `CGImageSourceSetAllowableTypes` one-shot behavior.
- **Residual Risk**: In-process `ImageIO` parser memory-corruption vulnerabilities remain partially mitigated until a dedicated XPC helper decoder process is delivered in a subsequent milestone (explicitly disclosed per Principle VI).
- **Alternatives considered**:
  - *Abstract `UTType.image` allowlist*: Rejected — does not safely exclude SVG/document subtypes.
  - *Immediate XPC helper in milestone 1*: Deferred per user decision (`C9`) to avoid over-scoping initial cutover.
  - *Third-party Swift image libraries (SDWebImage, etc.)*: Rejected for milestone 1 per `SC-007` (zero external dependencies).

## 5. App Sandbox, Code Signing & Security-Scoped Bookmarks

- **Decision**: Ship macOS builds with **Hardened Runtime** and least-privilege **App Sandbox** entitlements:
  - `com.apple.security.app-sandbox = true`
  - `com.apple.security.files.user-selected.read-only = true` (never `read-write`)
  - `com.apple.security.files.bookmarks.app-scope = true`
  - `com.apple.security.network.client` **omitted** (OS-level guarantee matching zero network clients)
  - Single-file Finder/Dock launches enter **single-file mode**; sibling-image navigation unlocks only after explicit user parent-folder consent persisted via Security-Scoped Bookmarks.
  - Ad-hoc CI builds (`codesign -s -`) change CDHash every rebuild and invalidate bookmarks across updates; runtime logic handles invalid/stale bookmarks gracefully via folder re-selection fallback, and release notes disclose that cross-update persistence requires a stable Developer ID signing identity.
- **Rationale**: Official Apple App Sandbox & Code Signing documentation; least-privilege security posture (Principle VII).
- **Alternatives considered**:
  - *Unsandboxed Developer ID*: Rejected per user decision (`C8`).
  - *`user-selected.read-write`*: Rejected — violates least privilege for a read-only viewer.

## 6. Bounded Settings Persistence

- **Decision**: Persist settings atomically as a validated JSON file inside the sandbox container's `~/Library/Containers/com.ezenitac.imageviewer/Data/Library/Application Support/ImageViewer/settings.json` (enforcing `<= 64 KB` cap, symlink rejection, finite bounds clamping, and safe default recovery on corruption). Do not use `UserDefaults` for domain settings and do not auto-migrate legacy Rust `settings.json`.
- **Rationale**: `UserDefaults` offers no built-in `64 KB` cap or symlink rejection; a bounded atomic JSON file makes security limits directly testable in unit and negative security tests.
- **Alternatives considered**:
  - *`UserDefaults`*: Rejected — cannot deterministically enforce `64 KB` cap/symlink rejection.
  - *Legacy Rust `settings.json` migration*: Rejected per user decision (`C6`).

## 7. Comprehensive Test Methodology (Zero External Packages)

- **Decision**: Use Apple-native **Swift Testing (`import Testing`)** across all unit/component/contract/integration/parameterized-property/security/performance-floor tests (`ContinuousClock` for CLT-only host portability, with optional `XCTMetric` when running inside full Xcode). Run pure core suites in parallel by default under Swift 6 strict concurrency. Use shell/Python/Swift scripts (`packaging/verify/`) for packaging/entitlements/TCC-free Launch Services (`open -a`) E2E verification; defer a dedicated `XCUITest` `.xcodeproj` target beyond milestone 1.
- **Rationale**: Directly observed local Command Line Tools (`no xcodebuild`) do not bundle `XCTest`, while Swift Testing (`@Test`, `#expect`, `#require`, `@Test(arguments:)`) works out of the box on both CLT-only hosts and full-Xcode CI runners with **zero external packages** (`SC-007`) and zero headless TCC hangs.
- **Alternatives considered**:
  - *Third-party snapshot/fuzzing packages (`swift-snapshot-testing`, etc.)*: Rejected for milestone 1 to maintain zero external dependencies; deterministic pixel-invariant assertions (`CGImage` RGBA comparison / geometry bounds) and deterministic PRNG-seeded fuzz harnesses built directly on Swift Testing replace them cleanly.

## 8. Archive Tag & Clean Cutover Strategy

- **Decision**: Before deleting any retired Rust/Linux/Android/Intel files from `main`, create an immutable annotated Git tag `legacy-rust-v1.1.0-alpha.2` pointing to the final pre-cutover commit. Then delete `Cargo.toml`, `Cargo.lock`, `deny.toml`, `crates/`, `packaging/linux/`, and Intel/Linux CI jobs cleanly from `main`.
- **Rationale**: Matches prior `legacy-v1.0.6` precedent and satisfies `FR-001`/`FR-003`/`C5` with full traceability.
