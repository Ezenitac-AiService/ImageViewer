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

1. **FR-000** (revised): No `macOS 15` release is published. A rendered release note
   (`render-release-notes.py`) has no `macOS 15` status line and says `macOS 15 Sequoia` and
   earlier are not supported. `release.yml` passes `IMAGEVIEWER_VERSION` from the tag.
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
| New Folder from Selection | Select 4 images, menu, accept name | Folder with 4 files. `⌘Z` restores them and moves the empty folder to the Trash (C8) |
| Rollback | Fixture with a locked file in the middle | Error names it, 0 files displaced, empty folder in the Trash |
| Long batch + cancel | Move 5,000 files on a slow volume, press Cancel mid-way | Progress appears after 1 s. All moved files return. No Undo entry (FR-015a) |
| Batch Trash confirm | Turn off "confirm before Trash", trash 1 item, then 3 items | 1 item: no prompt. 3 items: one prompt (follow-up Q1) |
| Large selection | 10,000 disposable files: tag all, Trash all, `⌘Z` | Controls keep responding. Progress appears after 1 s, without Cancel for tags and Undo (FR-015b) |
| Selection and menu bar | Select 3 other cards, use the File and Tags menus. Then open the New Folder prompt | Commands act on the 3 cards, Rename is disabled. With the prompt open, no file command runs (FR-015, FR-019) |
| Partial Undo | Trash 5, empty 2 from the Trash, `⌘Z` | 3 restored, a notice names the 2 missing (follow-up Q3) |
| Quit during a batch | Move 10,000 disposable files, press `⌘Q` midway. Repeat with `⌘Z` running, and by closing the last window | The batch rolls back, or Undo finishes, then the app quits. The last window stays open until then. No file is displaced (FR-015a) |
| Two windows | Open two folders from Finder, press `⌘F`, type | The key window's field gets the text (FR-019) |
| Gestures on a video | Enable gestures, show a video, right-drag ←/→, then right-click | Container prev/next. The player's own menu and controls still work (C2) |
| Archive Show Info | Select 3 pages inside a `.cbz`, Show Info | Uncompressed total, compressed total as secondary (follow-up Q4) |
| Disabled cases | Selection inside `.cbz`; selection with a folder; a file on an external volume | Menu disabled with a reason |
| Show Info | 1,000 files; then 2 large folders | Immediate total < 1 s; "Calculating…" then a total matching Finder (C9) |

Perf tests (`ImageViewerMacAppTests/SelectionPerfTests.swift`):

- Show Info: 1,000 files under `PerfBudget.scaled(1 s)`.
- New Folder from Selection: 500 files, 0 loss, one Undo restores 500.
- `10,000` items: every selection operation keeps the main actor free within
  `PerfBudget.scaled(100 ms)` (T081, T095).

## Manual checks (not automatable in headless CI)

- **M1**: Hold-to-zoom and gestures feel right with a real mouse, a Magic Mouse, and a trackpad
  (the trackpad must be unchanged).
- **M2**: VoiceOver announces the lock indicator, the gesture hint, the selected count, and the
  "Calculating…" state.
- **M3**: The Show Info total matches Finder's Get Info for an APFS folder with clones and sparse
  files (R12).
- **M4**: On `macOS 15`, the `018` build is refused by the OS with the standard minimum-version
  message.
- **M5**: The ruleset change is made and verified on GitHub before merging PR ① (R4).
