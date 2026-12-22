# Quickstart & Validation: `018`

## Prerequisites

- Apple Silicon Mac on `macOS 26+`. Swift toolchain ≥ 6.2 (local reference: Swift `6.4.4`).
- Branch `018-gestures-and-view-locks` rebased on `main` (after `017`, `463f114`).

## Automated checks

```bash
swift build --build-tests -Xswiftc -swift-version -Xswiftc 6
swift test --skip-build
swift test --scratch-path .build-tsan -Xswiftc -swift-version -Xswiftc 6 --sanitize=thread
swift test --scratch-path .build-asan -Xswiftc -swift-version -Xswiftc 6 --sanitize=address
python3 -m unittest packaging/verify/test_verify_repo_governance.py
python3 packaging/verify/verify-repo-governance.py
packaging/macos/package-macos.sh && packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app
```

Timing assertions use `PerfBudget`: ×10 under sanitizers and ×3 when `CI` is set. The spec numbers
apply to local uninstrumented runs.

## Phase ① validation (US1)

1. **FR-000**: The GitHub release `v2.0.0-alpha.1` exists. Its notes say it is the last build for
   macOS 15, and its tag commit still declares `.macOS(.v15)`. Check with
   `gh release view v2.0.0-alpha.1`.
2. **FR-001**: Built bundle: `PlistBuddy -c 'Print :LSMinimumSystemVersion'` prints `26.0` for
   both `ImageViewer.app` and `DecoderService.xpc`.
3. **FR-002**: `grep -rn "macos-15" .github/workflows` returns nothing. The PR's checks list only
   `macos-26` jobs. The ruleset "Protect main" requires exactly the `macos-26` contexts (R4).
4. **FR-004**: The ko/en README, CAPABILITIES, FIRST_LAUNCH, ROADMAP, and CHANGELOG state
   `macOS 26+`, and the governance audit passes its parity rule.
5. **SC-003**: The first Phase ② PR merges with zero SDK-only compile fixes.

## Phase ② validation (US2–US4)

| Scenario | Steps | Expected |
|----------|-------|----------|
| Hold-to-zoom | Fit an image, hold the left button still for 0.3 s, release | 100% around the pointer, then exact restore (C1) |
| Hold-to-fit | Zoom to 300%, hold the right button (gestures off), release | Fit until release, then 300% restored |
| Rotation lock | `⌥⌘R`, `⌘R` once, then `→` ×5 and `D` | Every image at 90°, indicator visible (C4) |
| Zoom lock follows user | `⌥⌘Z` at 200%, zoom to 300%, `→` | Next image at 300% (Q4: A) |
| Gestures | Enable in Settings, right-drag ←/→/↑/↓ | Container prev/next, go up, back. Quick right click → menu (C2) |
| `W`/`S` | Press in single view and in browser. Press with the `⌘F` bar focused | Go up / back. Typed into the field when focused (C3) |
| Wheel zoom | Mode = zoom, sensitivity 5, wheel. Then `⌥`+wheel | Zooms faster. `⌥` navigates one image per tick (C5) |
| Edge click | Enable, click the left 10% at fit, then zoom in and click | Previous image, then a pan click (no navigation) |
| Multi-select | `⌘`-click ×3, `Shift`-click range, `⌘A`, `Esc` | Count updates, then clears (C6) |
| Batch Trash + Undo | Select 5, `⌘⌫`, confirm, `⌘Z` | All 5 trashed, then restored (C7) |
| New Folder from Selection | Select 4 images, menu, accept name | Folder with 4 files. `⌘Z` restores them and removes the folder (C8) |
| Rollback | Fixture with a locked file in the middle | Error names it, 0 files displaced, folder removed |
| Disabled cases | Selection inside `.cbz`; selection with a folder; a file on an external volume | Menu disabled with a reason |
| Show Info | 1,000 files; then 2 large folders | Immediate total < 1 s; "Calculating…" then a total matching Finder (C9) |

Perf tests (`ImageViewerPerfTests`):

- `ShowInfoPerfTests`: 1,000 files under `PerfBudget.scaled(1 s)`.
- `GroupIntoFolderPerfTests`: 500 files, 0 loss, one Undo restores 500.

## Manual checks (not automatable in headless CI)

- **M1**: Hold-to-zoom and gestures feel right with a real mouse, a Magic Mouse, and a trackpad
  (the trackpad must be unchanged).
- **M2**: VoiceOver announces the lock indicator, the gesture hint, the selected count, and the
  "Calculating…" state.
- **M3**: The Show Info total matches Finder's Get Info for an APFS folder with clones and sparse
  files (R12).
- **M4**: On `macOS 15`, the `018` build is refused by the OS with the standard minimum-version
  message. The `v2.0.0-alpha.1` build launches.
- **M5**: The ruleset change is made and verified on GitHub before merging PR ① (R4).
