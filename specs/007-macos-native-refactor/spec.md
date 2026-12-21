# Feature Specification: macOS-Native Project Structure Refactoring & Linux Desktop Removal

**Feature Branch**: `007-macos-native-refactor`

**Created**: 2026-12-21

**Updated**: 2026-12-21

**Status**: Ready for Planning

**Input**: User description: "프로젝트 구조 리펙토링 1. macOS 네이티브 2. linux ubuntu desktop 지원 삭제"

## Clarifications

### Session 2026-12-21 (Initial Scope & Clarify Pass)

- **C1 (Native Scope)**: Full native rewrite using macOS-native application architecture (Swift/SwiftUI with AppKit/CoreAnimation canvas where needed), retiring the current Rust workspace.
- **C2 (Target Platforms)**: Apple-only (`macOS` Apple Silicon `arm64` and `iOS` `arm64` retained as top-priority targets; `Linux Ubuntu Desktop`, `Android`, and Intel `x86_64` `macOS` removed).
- **C3 (File Disposition)**: Delete removed Linux/Android/retired Rust workspace files completely from `main`; preserve historical versions solely in Git history and immutable release tags.
- **C4 (First-Milestone Format Scope)**: Start with Apple system framework (`ImageIO`) core formats only; exotic formats and read-only `.zip`/`.cbz` archives are deferred to subsequent milestones under the capability-tier (`Unavailable` → `Extended`) process.
- **C5 (Archive Tag)**: Create an immutable archive Git tag (e.g., `legacy-rust-v1.1.0-alpha.2`) on the final Rust/Linux commit immediately prior to deleting them from `main`.
- **C6 (Settings Migration)**: Start fresh with native Apple settings persistence using secure finite defaults; do not auto-migrate legacy Rust `settings.json` files.

### Session 2026-12-21 (Adversarial Audit Resolutions)

- **C7 (Minimum macOS Deployment Target)**: **macOS 15 (Sequoia) or later** on Apple Silicon (`arm64`). Supersedes the earlier "widest possible Apple Silicon range" draft to ensure active Apple security patches for `ImageIO` and verifiable CI coverage on official GitHub Actions runners (`macos-15` and `macos-26`).
- **C8 (App Sandbox & Sibling Browsing)**: **App Sandbox + Hardened Runtime** enabled. Single-file launches from Finder/Dock start in single-file mode; sibling-image folder browsing activates only after explicit user parent-folder grant, persisted via Security-Scoped Bookmarks.
- **C9 (Dependencies & `ImageIO` Isolation)**: **Zero external Swift package dependencies** in milestone 1 (Apple system frameworks only). `ImageIO` runs in-process with defense-in-depth guards (compressed input byte cap, `kCGImageSourceShouldCache: false`, strict magic-byte/UTI allowlist blocking PDF/EPS/PS/SVG/HTML). Dedicated **XPC helper process isolation** is deferred to a subsequent security-hardening milestone and tracked as a residual risk.

### Session 2026-12-21 (Adversarial Audit Round 2 Resolutions)

- **C10 (Least-Privilege Sandbox Entitlements & Ad-Hoc Bookmark Limit)**: Enforce `com.apple.security.app-sandbox`, `com.apple.security.files.user-selected.read-only` (no `read-write`), `com.apple.security.files.bookmarks.app-scope`, and omit `com.apple.security.network.client`. Ad-hoc signed builds change CDHash on rebuild and invalidate previously stored Security-Scoped Bookmarks; persistent cross-update bookmarks require a stable Developer ID signing identity, and invalid/stale bookmarks must fall back cleanly to folder re-selection.
- **C11 (Bounded Settings Persistence & `ImageIO` Safeguards)**: Persist settings as an atomic, validated JSON file inside the sandbox container's Application Support directory (enforcing the `64 KB` cap and symlink rejection directly rather than relying on `UserDefaults`), invoke `CGImageSourceSetAllowableTypes` exactly once at earliest app startup, and verify sandboxed launch checks via Launch Services (`open -a`).

## Governance & Constitution Alignment Notice

> **Aligned**: `.specify/memory/constitution.md` has been amended to **`v4.1.0`** (2026-12-21) to match this specification's Apple-only target matrix, Swift 6 native architecture, App Sandbox + Hardened Runtime rules, and zero-external-dependency policy. Remove the temporary Sync Impact Report HTML comment from `constitution.md` before committing.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Retire Linux Ubuntu Desktop, Android, and Intel macOS Targets Completely (Priority: P1)

As a project maintainer, I want all Linux Ubuntu Desktop support (packaging scripts, desktop entry manifests, Linux-only CI/release build jobs, Linux-specific dependencies, and active Linux documentation claims), Android target references, and Intel `x86_64` macOS build obligations deleted completely from `main` (after recording an immutable archive Git tag) so the repository focuses exclusively on Apple Silicon `macOS` and `iOS` with zero dead cross-platform burden or misleading support claims.

**Why this priority**: Removing retired platforms immediately eliminates redundant build/CI maintenance, narrows the dependency and security attack surface, and establishes a clean Apple-only baseline.

**Independent Test**: Can be independently verified by confirming the archive tag exists on the final pre-deletion commit, checking out `main`, confirming zero active Linux/Android/Intel-macOS packaging, CI jobs, release assets, or platform references remain (outside excluded historical files), and verifying root bilingual documentation lists only active targets.

**Acceptance Scenarios**:

1. **Given** the final Rust/Linux commit is preserved under an immutable archive Git tag (e.g., `legacy-rust-v1.1.0-alpha.2`), **When** the refactoring is complete, **Then** all active Linux, Android, and Intel `x86_64` packaging files, build jobs, release assets, and target entries are deleted from `main`.
2. **Given** a contributor reviews the root Korean and English documentation (`README.md`, `README.en.md`, `CHANGELOG.md`, `CHANGELOG.en.md`, `CONTRIBUTING.md`, `CONTRIBUTING.en.md`), **When** they check supported platforms, **Then** only Apple Silicon `macOS` (`arm64`, macOS 15+) and `iOS` (`arm64`, scaffolding/shared core status clearly disclosed) are listed as active targets, and retired targets are documented in the changelog.
3. **Given** automated dependency and license auditing runs after cleanup, **When** the audit evaluates the active project, **Then** zero Linux-only, Android-only, or Intel-only dependencies or target triples remain.

---

### User Story 2 - Refactor Project Structure into a Native Apple Silicon macOS Application (Priority: P1)

As an Apple Silicon macOS user (macOS 15 Sequoia or later), I want ImageViewer restructured and rebuilt as a fully native macOS application (retiring the previous Rust workspace) so that launching, Finder/Dock file handling, window management, menus, rendering, image decoding, and system integration feel fully native, fast, sandboxed, and reliable while providing a clean shared core structure ready for future `iOS` reuse.

**Why this priority**: Moving to a native macOS application architecture is the core goal of the refactoring and dictates project layout, build pipelines, security boundaries, and performance characteristics.

**Independent Test**: Can be independently verified by building the Apple Silicon (`arm64`) macOS `.app` bundle from the native project structure, launching it on macOS 15+ (`arm64`), opening reference static and animated images via both folder selection and single-file Finder/Dock launch, verifying all core viewer features, sandbox behavior, and safety caps, and confirming clean shutdown with the retired Rust workspace removed from `main`.

**Acceptance Scenarios**:

1. **Given** the repository has migrated to a native Apple-platform structure with zero external Swift packages and the prior Rust workspace has been retired from `main`, **When** a developer inspects the workspace layout, **Then** platform-independent core logic (domain models, security guards, limits, settings, localization keys) is cleanly separated from macOS presentation code.
2. **Given** an Apple Silicon macOS 15+ user launches the packaged, sandboxed `ImageViewer.app` bundle (`arm64`), **When** they open an image folder or single image, navigate images, zoom/pan, run a slideshow, or adjust settings, **Then** all `ImageIO` core formats render accurately (preserving EXIF orientation and color profile) with smooth animation playback and Korean/English localization.
3. **Given** a user opens a single image via Finder "Open With" or Dock drag-and-drop under App Sandbox, **When** the app launches, **Then** it opens immediately in single-file mode and offers an explicit folder-access grant prompt (persisted via Security-Scoped Bookmark) before enabling sibling-image navigation.
4. **Given** a user attempts to open a malformed, oversized, spoofed, or scriptable file (e.g., SVG/PDF/PS/EPS/HTML disguised with an image extension), **When** the app validates the input, **Then** it fails closed with a safe, path-redacted localized diagnostic without crashing or leaking host paths.

---

### User Story 3 - Align Governance, CI/CD, and Bilingual Documentation (Priority: P2)

As a contributor or release manager, I want the amended Constitution (`v4.1.0`), automated macOS CI checks, release workflows, release-note templates, and bilingual Korean/English documentation synchronized with the native Apple Silicon architecture so every quality, security, and launch-verification gate enforces the real active baseline.

**Why this priority**: Without updated governance, CI, and release pipelines reflecting the native Apple-only architecture, builds and releases will fail or enforce obsolete Rust/Linux/Intel obligations.

**Independent Test**: Can be verified by inspecting Constitution `v4.1.0`, CI and release workflows, release-note templates, and root Korean/English documents, and executing the native macOS CI pipeline on GitHub Actions `macos-15` and `macos-26` (`arm64`) runners.

**Acceptance Scenarios**:

1. **Given** Constitution `v4.1.0` is adopted, **When** governance, CI workflows, release workflows, and release-note templates are inspected, **Then** all four agree on Apple Silicon `macOS` 15+ (`arm64`), zero external dependencies for milestone 1, App Sandbox + Hardened Runtime, and zero stale Rust/Linux/Android/Intel obligations.
2. **Given** a pull request is opened after refactoring, **When** CI runs on Apple Silicon macOS runners (`macos-15` and `macos-26`), **Then** build, strict concurrency/lint checks, automated unit/integration/security tests, dependency-count/license verification (zero external packages), and macOS bundle launch verification execute and produce pass/fail evidence.
3. **Given** a draft release is triggered, **When** the release pipeline completes, **Then** only the Apple Silicon (`arm64`) macOS `.dmg` (signed/hardened or clearly labeled ad-hoc until signing identity is configured), SHA-256 checksums, and macOS launch-verification records are attached to the draft release.

---

### Edge Cases

- **App Sandbox single-file launch vs. sibling navigation**: Launching a single image from Finder/Dock grants access only to that file; navigation must remain cleanly disabled in single-file mode until the user grants parent-folder access. Stale, revoked, or ad-hoc-invalidated Security-Scoped Bookmarks (from CDHash changes across rebuilds) must fail gracefully and prompt re-selection rather than crashing.
- **Animated WebP / HEICS `ImageIO` quirks**: Animated WebP frames may return missing or zero frame durations (requiring a safe fallback floor, e.g., `0.1 s`), and HEIF sequences must distinguish `public.heics` from static `public.heic` so multi-frame sequences are not flattened.
- **Sandboxed launch verification**: Automated CI launch checks must open fixture images via Launch Services (`open -a ImageViewer.app <fixture>`) rather than raw POSIX CLI path arguments so App Sandbox grants realistic file access without weakening sandbox rules.
- **High-frame-rate animated images**: Animated GIF, WebP, and HEIC sequences must not drive per-frame SwiftUI view-hierarchy invalidation; decoding must use lazy sliding-window caching with bounded byte limits and prompt memory release so RAM does not spike or hit OS termination.
- **AVIF & format decoding variance**: Software decoding of large AVIF files on older Apple Silicon chips must run strictly off the main thread with cancellation support so UI controls remain responsive.
- **Decompression bombs & spoofed payloads**: Tiny files declaring extreme dimensions, oversized compressed payloads, and scriptable/document containers (PDF, EPS, PS, SVG, HTML) disguised with raster extensions must be rejected *before* full decode allocation.
- **In-process `ImageIO` residual risk**: Until an XPC helper process is implemented in a subsequent milestone, `ImageIO` parser memory-corruption vulnerabilities remain a documented residual risk mitigated partially by App Sandbox, Hardened Runtime, active OS security updates (macOS 15+), compressed byte caps, `ShouldCache: false`, and strict format allowlisting.
- **Local host without full Xcode**: Hosts with only Command Line Tools (`swift` without `xcodebuild`, as observed on the current dev machine: `macOS 27.3`, `Swift 6.4.4`, `no xcodebuild`) can run pure core package tests (`swift test`) but cannot build/verify `.app` bundles, Asset Catalogs, or entitlements locally; unverified local gaps must be disclosed explicitly until verified on CI or an Xcode host.
- **Unverified `iOS` tier gap**: Because milestone 1 delivers the macOS native app and shared core layout without full `iOS` app feature parity or device launch verification, documentation and release notes must honestly mark `iOS` app verification as pending rather than verified.
- **Bilingual doc drift & GPLv3 attribution**: Updating root docs must keep Korean (`*.md`) and English (`*.en.md`) pairs synchronized with working language-switcher links while preserving `edith2580` / `Ezenitac-AiService` attributions and GPLv3 §5(a)/(d) notices.
- **Single-architecture disclosure**: Release notes must explicitly state that Intel (`x86_64`) macOS, Linux Ubuntu Desktop, and Android are retired as of this transition.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: Before deletion, an immutable archive Git tag (e.g., `legacy-rust-v1.1.0-alpha.2`) MUST be created on the final Rust/Linux commit. The repository MUST then completely delete all active Linux Ubuntu Desktop packaging scripts, desktop entry manifests, Linux distribution release assets, Android target configurations, and Intel `x86_64` macOS build configurations from `main`.
- **FR-002**: CI and release workflows MUST remove all Linux, Android, and Intel `x86_64` jobs and run exclusively on Apple Silicon `arm64` macOS runners (`macos-15` and `macos-26`), preserving build, static analysis, unit/integration/security tests, dependency checks, and macOS bundle launch verification.
- **FR-003**: After the archive tag is recorded, the repository MUST retire the previous Rust workspace from `main` and adopt a clean native Apple-platform structure separating platform-independent shared core logic (suitable for future `iOS` reuse) from the macOS application layer.
- **FR-004**: The native macOS application MUST target **macOS 15 (Sequoia) or later on Apple Silicon (`arm64`)** and preserve baseline core image-viewing capabilities (opening images/folders, navigation, zoom/pan, slideshow, settings persistence, EXIF orientation, color-profile preservation, and Korean/English localization) using Apple `ImageIO` core formats. Exotic formats and read-only `.zip`/`.cbz` archives are deferred to subsequent milestones under the capability-tier (`Unavailable` → `Extended`) process.
- **FR-005**: The native macOS application MUST enforce **App Sandbox** with least-privilege entitlements (`com.apple.security.app-sandbox = true`, `com.apple.security.files.user-selected.read-only = true`, `com.apple.security.files.bookmarks.app-scope = true`, and **no** `com.apple.security.network.client` entitlement) plus **Hardened Runtime**. It MUST follow macOS-native conventions (menu bar, keyboard/trackpad gestures, native dialogs, system locale, clean shutdown), and handle single-file Finder/Dock launches by starting in single-file mode and requesting explicit parent-folder access (persisted via Security-Scoped Bookmarks, with graceful re-selection fallback when a bookmark is stale or invalidated by ad-hoc rebuilds).
- **FR-006**: The image/animation rendering surface MUST avoid per-frame SwiftUI view-hierarchy invalidation by using an AppKit/CoreAnimation-backed rendering canvas with background, cancellable, lazy sliding-window decoding and bounded memory caching (`autoreleasepool` / byte-capped cache) to preserve responsive playback on high-frame animations.
- **FR-007**: All mandatory safety caps and Zero Trust security guards MUST be enforced in the native implementation: `150 MP` default pre-decode pixel cap (`10–1000 MP` clamp), `512 MB` stream/animation cap, `<= 8` decoded LRU cache, `64 KB` settings cap, compressed input file size cap prior to `ImageIO` parsing, `kCGImageSourceShouldCache: false`, strict leading binary magic-byte and concrete leaf-UTI allowlisting (invoking `CGImageSourceSetAllowableTypes` exactly once at earliest app startup—or once per test process bootstrap—with concrete leaf UTIs only, **never** abstract types like `public.image`, rejecting PDF, EPS, PS, SVG, HTML), path canonicalization with symlink rejection, and host-path-redacted/control-char-stripped logs. Native settings MUST be persisted atomically as a validated JSON file inside the sandbox container's Application Support directory (not `UserDefaults`), starting fresh with secure finite defaults without auto-migrating legacy Rust `settings.json`.
- **FR-008**: The codebase MUST enforce Swift 6 strict concurrency (`-swift-version 6`, `Sendable`, `@MainActor` isolation on UI/AppKit bridges, no unreviewed `@unchecked Sendable` bypasses) and compile cleanly across both `macos-15` and `macos-26` toolchains using explicit `#available` guards for post-macOS-15 APIs (avoiding unguarded drift from newer local toolchains such as `Swift 6.4.4`). It MUST follow Test-Driven Development (Red-Green-Refactor) with unit, integration, and negative security tests, zero disabled tests, zero mocks substituting for core domain logic, and zero test-bypass flags.
- **FR-009**: Milestone 1 MUST use **zero external Swift package dependencies** (Apple system frameworks only), verified automatically in CI so `GPL-3.0-only` license compliance and supply-chain integrity are enforced without relying on unavailable Rust tooling (`cargo-deny`). Any future external dependency requires explicit license/advisory audit gating.
- **FR-010**: Release packaging MUST support Hardened Runtime, least-privilege App Sandbox entitlements, and optional Developer ID signing/notarization. Unsigned/ad-hoc CI artifacts MUST be explicitly labeled as unnotarized and disclose that Security-Scoped Bookmarks do not persist across ad-hoc rebuilds (cross-update persistence requires a stable Developer ID signing identity). Existing license compliance (`GPL-3.0-only`), upstream attribution (`edith2580`), and detached identity (`com.ezenitac.imageviewer`, `Ezenitac-AiService/ImageViewer`) MUST be preserved unchanged.
- **FR-011**: Downstream alignment MUST keep release-note templates, bilingual GitHub issue templates, and root Korean/English documents (`README.md`/`README.en.md`, `CONTRIBUTING.md`/`CONTRIBUTING.en.md`, `CHANGELOG.md`/`CHANGELOG.en.md`, `SECURITY.md`/`SECURITY.en.md`, `THIRD_PARTY_NOTICES.md`/`THIRD_PARTY_NOTICES.en.md`, `NOTICE`/`NOTICE.en.md`) synchronized with Constitution `v4.1.0` (already amended on 2026-12-21).

### Out of Scope

- Full `iOS` app UI implementation and device launch verification (milestone 1 establishes the shared core module layout only; `iOS` verification status must be disclosed as pending).
- Dedicated XPC helper process isolation for `ImageIO` parsing (deferred to a follow-up security-hardening milestone; documented as a residual risk).
- Exotic non-`ImageIO` decoders (PSD, DDS, PCX, JXL, EXR) and read-only `.zip`/`.cbz` archive viewing (deferred under capability tiers).
- Auto-updater (`updater` remains retired/`Unavailable` in milestone 1; zero bundled network clients in the shipped app).
- Migration of legacy Rust `settings.json` files.
- Image editing, cloud sync, telemetry, Intel `x86_64` macOS, Linux Ubuntu Desktop, Android, and Windows support.

### Key Entities

- **Active Target Platform**: An Apple Silicon operating system officially maintained in this repository (`macOS` 15+ `arm64`, with shared core layout prepared for `iOS` `arm64`).
- **Retired Target Platform**: A previously supported or build-only platform (`Linux Ubuntu Desktop`, `Android`, and Intel `x86_64` `macOS`) whose active files, jobs, and documentation claims are deleted from `main` while preserved in Git history and tags.
- **Retired Workspace**: The prior cross-platform Rust implementation preserved under an immutable archive Git tag (`legacy-rust-*`) and deleted from `main` upon cutover.
- **Shared Core Module**: Platform-independent Swift domain logic (image session state, security guards, limits, settings, localization keys) designed for reuse across `macOS` and future `iOS` targets.
- **Security-Scoped Folder Grant**: An explicit user-authorized macOS sandbox bookmark granting persistent read access to a parent folder for sibling-image browsing.
- **Capability & Release Manifest**: The synchronized governance documents, capability register, release-note templates, and CI/release checks describing what targets and features are actually built, verified, and shipped.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: 0 active Linux Ubuntu Desktop, Android, or Intel `x86_64` build jobs, packaging scripts, desktop entry files, release assets, or dependencies remain on `main`.
- **SC-002**: 0 claims of active Linux Ubuntu Desktop, Android, Intel `x86_64` macOS, or Rust-workspace support remain in current root Korean/English documentation, issue templates, release-note templates, or Constitution `v4.1.0` (explicitly excluding immutable Git history, historical `CHANGELOG*` entries, `NOTICE`/`NOTICE.en.md` GPLv3 §5(a)/(d) modification records, and archived `specs/001-*`–`specs/006-*`).
- **SC-003**: 100% of active quality gates (build, Swift 6 strict concurrency & lint checks, automated unit/integration/security tests, and zero-external-dependency verification) pass on Apple Silicon macOS CI (`macos-15` and `macos-26`) with zero newly disabled or weakened tests.
- **SC-004**: 100% of shipped Apple Silicon (`arm64`) macOS release artifacts (`.app`/`.dmg`) build cleanly with least-privilege App Sandbox + Hardened Runtime entitlements and pass automated Launch Services (`open -a`) launch verification (starts, displays window, renders reference image, exits cleanly).
- **SC-005**: 100% of mandatory safety caps and Zero Trust negative security tests (including decompression-bomb rejection, compressed byte-size cap, spoofed scriptable-payload rejection, single-file sandbox boundary handling, and path redaction) pass without regression.
- **SC-006**: All root Korean (`*.md`) and English (`*.en.md`) documentation pairs remain synchronized with valid bidirectional switcher links, accurate `iOS` pending disclosure, and intact GPLv3 attribution notices.
- **SC-007**: Milestone 1 ships with `0` external Swift package dependencies and `0` bundled network clients.

## Assumptions

- Localization resources MUST NOT require third-party Homebrew/CLI compilers (preferring standard `.lproj/*.strings` or Xcode's bundled compiler on CI) so milestone 1 preserves the zero-external-dependency rule.
- Minimum supported macOS (`macOS 15 Sequoia`, currently `N-2` alongside `macOS 26 Tahoe` and `macOS 27 Golden Gate`) is governed by an annual **N-2 rolling review policy**: when Apple ships a new major macOS release and drops security patches for the oldest version, the deployment target should be re-evaluated promptly.
- Existing Git history and immutable release tags (including `legacy-v1.0.6`, `v1.1.0-alpha.1`, and the new `legacy-rust-*` archive tag created before cutover) are preserved untouched; deletion applies exclusively to `main` and future branches.
- Developers working on hosts without full Xcode (observed locally: `macOS 27.3`, `Swift 6.4.4`, `no xcodebuild`) rely on CI (`macos-15`/`macos-26`) or an Xcode-equipped host for `.app`/`.dmg` packaging and launch verification.
- Existing capability tier discipline (`Core` / `Extended` / `Unavailable`) continues to govern which formats and features are advertised and shipped.
- Interim responsiveness floors from prior governance remain the target (`<= 100 ms` on-screen control response, `<= 1 s` first image of a 10,000-file folder) until an automated native end-to-end performance measurement harness is established.
- GPLv3 licensing (`GPL-3.0-only`) and all Korean/English bilingual documentation rules remain mandatory.
