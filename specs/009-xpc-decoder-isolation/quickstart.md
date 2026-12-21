# Quickstart & Validation Guide: `009-xpc-decoder-isolation`

**Feature**: `009-xpc-decoder-isolation` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## Validation Steps

### 1. Core, Helper & Fault-Injection Tests (`Swift Testing`, Zero External Deps)
```bash
swift test
swift test --scratch-path .build-tsan --sanitize=thread
swift test --scratch-path .build-asan --sanitize=address
```
Expected: All `ImageViewerCoreTests`, `ImageViewerMacAppTests`, `ImageViewerDecoderServiceTests`, and `ImageViewerPerfTests` pass with zero skipped tests, zero data races, and zero memory errors — including:
- `IOSurfaceValidator` kernel-property mismatch / `> 512 MB` / unallowlisted `OSType` rejection
- `IsolatedDecoderClient` simulated crash, disconnect, malformed reply, `15 s` timeout, `0` same-file retries, respawn on next file
- `ColorSpacePayload` `<= 1 MB` ICC cap and `bgr10a2Unorm` / `rgba16Float <= 512 MB` adaptive selection
- Automated `NSHostingView` layout-bounds check (Constitution Principle III)

### 2. Packaging, Inside-Out Signing, Helper Entitlements & `otool -L` Gate
```bash
packaging/macos/package-macos.sh
packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app
```
Expected:
- Main app (`dist/ImageViewer.app`) and embedded helper (`dist/ImageViewer.app/Contents/XPCServices/DecoderService.xpc`) both target `arm64`, `LSMinimumSystemVersion == 15.0`.
- Helper has **standalone** `app-sandbox = true` only (NO `inherit`, NO `network.client`, NO `user-selected.*`, NO `bookmarks.*`).
- Both executables pass `codesign --verify --deep --strict` and **`otool -L` confirms 0 non-system dynamic libraries**.

### 3. Governance & Bilingual Key Parity Check
```bash
python3 -m unittest packaging/verify/test_verify_repo_governance.py
python3 packaging/verify/verify-repo-governance.py
```
Expected: `100%` `ko.lproj` / `en.lproj` parity for all new helper-error diagnostic strings.

### 4. Launch Services E2E Check (`macos-15`, `macos-26` CI & Local GUI)
```bash
packaging/verify/launch-check.sh dist/ImageViewer.app packaging/verify/reference.png /tmp/launch-009.json
python3 packaging/verify/e2e-acceptance-check.py /tmp/launch-009.json
```
Expected: `status: "pass"`, `window_onscreen: true`, clean launch with embedded `DecoderService.xpc`.
