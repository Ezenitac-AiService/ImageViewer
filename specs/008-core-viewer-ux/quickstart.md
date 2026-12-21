# Quickstart & Validation Guide: `008-core-viewer-ux`

**Feature**: `008-core-viewer-ux` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## Validation Steps

### 1. Core & App Tests (`Swift Testing`, Zero External Deps)
```bash
swift test
swift test --scratch-path .build-tsan --sanitize=thread
swift test --scratch-path .build-asan --sanitize=address
```
Expected: All unit, property, EXIF orientation (`1`–`8` + malformed), `ViewTransform`, `SlideshowTransitionSelector` (`random` non-repeating), drag-and-drop security, `ImageInfoSnapshot` redaction, and `MacViewerModel` tests pass with zero skipped tests.

### 2. Bundle Packaging, Entitlements & Non-System Dylib Check
```bash
packaging/macos/package-macos.sh
packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app
```
Expected: `arm64`-only, `LSMinimumSystemVersion == 15.0`, least-privilege App Sandbox, strict `codesign`, and **zero non-system dynamic libraries** (`otool -L`).

### 3. Governance & Bilingual Key Parity Check
```bash
python3 -m unittest packaging/verify/test_verify_repo_governance.py
python3 packaging/verify/verify-repo-governance.py
```
Expected: `100%` `ko.lproj` / `en.lproj` parity for all new HUD, sidebar, transition, rotation, and About strings.

### 4. Launch Services E2E Check (`macos-15`, `macos-26` CI & Local GUI)
```bash
packaging/verify/launch-check.sh dist/ImageViewer.app packaging/verify/reference.png /tmp/launch-008.json
python3 packaging/verify/e2e-acceptance-check.py /tmp/launch-008.json
```
Expected: `status: "pass"`, `window_onscreen: true`.

### 5. Dual-Monitor Manual Acceptance Checklist (Landscape + Portrait)
Because GitHub Actions CI runners (`macos-15`, `macos-26`) provide only a single virtual display, verify the following physically on a dual-monitor setup (one landscape monitor + one portrait monitor) per Constitution Principle VI:

- **Landscape monitor (e.g., `16:9` / `2560×1440`)**:
  - Open both a landscape photo and a portrait photo; verify `fitToWindow` (`⌘0`), `actualSize` (`⌘1`), and `90°` rotation (`⌘R` / `⇧⌘R`) preserve aspect ratio without clipping.
  - Enter and exit immersive fullscreen (`⌃⌘F`, `F`, double-click); confirm menu bar/Dock/top chrome auto-hide and reveal within the `12 pt` top-edge hover zone.
- **Portrait monitor (e.g., `9:16` / `1440×2560`, including narrow scaled width `<= 900 pt`)**:
  - Open both a portrait photo and a landscape photo; verify `fitToWindow` (`⌘0`), `actualSize` (`⌘1`), and `90°` rotation (`⌘R` / `⇧⌘R`) preserve aspect ratio without clipping or excessive letterboxing.
  - Toggle Info HUD (`⌘I`) and folder sidebar (`⌘L`); confirm controls remain readable without overlapping within `minWidth: 640`.
  - Enter and exit immersive fullscreen (`⌃⌘F`, `F`, double-click); confirm chrome auto-hides and reveals cleanly on top-edge hover.
- **Cross-monitor transition**:
  - Drag the open window between the landscape and portrait monitors (including differing backing scale factors / color profiles); confirm `contentsScale` sharpness, wide-gamut color consistency, and active image/zoom state remain intact.
  - Open a high-frequency monochrome manga screentone page on both monitors at `fitToWindow` and zoomed in (`⌘+` / pinch); verify Metal linear-light mipmapping / `MPSImageLanczosScale` prevents tone clumping, darkening, and moiré while zooming in stays crisp.
