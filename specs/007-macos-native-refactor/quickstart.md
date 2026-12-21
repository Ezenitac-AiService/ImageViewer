# Quickstart & Validation Guide: macOS-Native ImageViewer

**Feature**: `007-macos-native-refactor` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

This guide defines how to validate the refactored Apple Silicon macOS project both locally (including Command Line Tools-only hosts) and on GitHub Actions CI runners (`macos-15`, `macos-26`).

## Prerequisites

- **Local host (CLT-only — e.g., observed `Mac17,5` `Apple A18 Pro`, `macOS 27.3`, `Swift 6.4.4`, `no xcodebuild`)**:
  - Can run pure SwiftPM builds, core/app/perf tests (`Swift Testing` + `ContinuousClock`), sanitizer tests, repo/doc verification scripts, **and** `packaging/macos/package-macos.sh` + `packaging/verify/assert-macos-bundle.sh` (all macOS signing/packaging tools exist in CLT).
  - Cannot run `XCTest`/`XCUITest` or build `iOS` targets without full Xcode (`iPhoneOS.sdk` and `devicectl` are Xcode-only).
- **CI / Release host (`macos-15` and `macos-26`, Apple Silicon `arm64`)**:
  - Preinstalled Xcode with Swift 6 toolchain and GUI session for `open -a` Launch Services verification and TCC-free `e2e-acceptance-check.py`.

## Validation Steps

### 1. Verify Archive Tag & Retired-Target Removal (`SC-001`, `SC-002`)
```bash
# Confirm immutable archive tag exists for pre-cutover Rust/Linux state
git tag --list 'legacy-rust-*'

# Confirm zero retired files remain on main
test ! -e Cargo.toml && test ! -e Cargo.lock && test ! -e deny.toml && test ! -d crates && test ! -d packaging/linux

# Run repo governance checks (stale refs, bilingual doc links, ko/en string parity, zero external deps)
python3 packaging/verify/verify-repo-governance.py
```

### 2. Core SwiftPM Build & Comprehensive Non-UI Test Suites (`SC-003`, `SC-005`, `SC-007`)
```bash
# Strict Swift 6 compilation
swift build -Xswiftc -swift-version -Xswiftc 6

# Run Unit, Component, Contract, Integration, Property/Fuzz, Security, Pixel-Invariant, Fault-Injection, and Regression tests
swift test -Xswiftc -swift-version -Xswiftc 6

# Run Concurrency & Memory Sanitizer passes (separate scratch paths prevent swiftpm-xctest-helper hangs)
swift test --scratch-path .build-tsan -Xswiftc -swift-version -Xswiftc 6 --sanitize=thread
swift test --scratch-path .build-asan -Xswiftc -swift-version -Xswiftc 6 --sanitize=address
```
See [contracts/test-strategy.md](./contracts/test-strategy.md) for all 15 test disciplines.

### 3. Package, Entitlements & Signing Verification (`SC-004`, CI or Xcode Host)
```bash
packaging/macos/package-macos.sh
packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app
```
Expected assertions:
- Architecture is strictly `arm64` (`lipo -archs`).
- `LSMinimumSystemVersion` is `15.0`.
- Entitlements include `app-sandbox`, `user-selected.read-only`, `bookmarks.app-scope`, and exclude `read-write`, `network.client`, `disable-library-validation`.
- `codesign --verify --deep --strict` succeeds.

### 4. Launch Services (`open -a`) E2E Verification (`SC-004`, CI or GUI macOS Host)
```bash
packaging/verify/launch-check.sh dist/ImageViewer.app packaging/verify/fixtures/reference.png launch-verification-macos-arm64.json
```
Expected JSON evidence: app started under App Sandbox via `open -a`, window displayed, reference image rendered, clean exit `0`, signing mode (`developer-id` or `ad-hoc`) recorded explicitly.

### 5. TCC-Free E2E & Acceptance Verifier (CI / GUI Host)
Run `python3 packaging/verify/e2e-acceptance-check.py` on both `macos-15` and `macos-26` to verify Launch Services launch, PID-owned window existence (`window-probe.swift`), and clean exit. Interactive `AXUIElement`/VoiceOver checks run in Step 6 (a dedicated `XCUITest` `.xcodeproj` target is deferred beyond milestone 1).

### 6. Clean-Device Release Acceptance Checklist
Before publishing a non-draft release from the generated draft:
1. Mount `ImageViewer-macos-arm64.dmg` on a clean Apple Silicon Mac running macOS 15+.
2. Verify Finder "Open With" enters single-file mode, then grants parent-folder access for sibling navigation.
3. Confirm release notes disclose `iOS` pending status, signing/notarization status (and ad-hoc bookmark limitation if ad-hoc), and retired targets (Linux Ubuntu Desktop, Android, Intel `x86_64` macOS, Rust workspace).
