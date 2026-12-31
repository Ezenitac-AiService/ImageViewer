**언어 / Language**: [한국어](ROADMAP.md) | **[English](ROADMAP.en.md)**

# ImageViewer Roadmap, Analysis & Research Record

> Last updated: `2026-12-29` (`feat/028-us3-reconciliation`, Constitution `v8.1.0`)
> Durable reference restoring project status, verified research findings, and deferred milestones across sessions.

---

## 1. Completed & Merged Milestones (`main` @ `9c6186a`)

| Feature | PR / Commit | Summary |
|---------|-------------|---------|
| `007-macos-native-refactor` | PR #10 (`372df32`) | Zero-dependency Swift 6 / Apple Silicon `macOS 15+` native architecture |
| `008-core-viewer-ux` | PR #11 (`43b870d`) | Zoom/pan, fullscreen, EXIF, slideshow, `MetalImageRenderer` |
| `009-xpc-decoder-isolation` | PR #11 (`43b870d`) | Standalone minimal-sandbox `DecoderService.xpc` (zero-CPU-copy `IOSurface`) |
| `010-thumbnail-strip` | PR #12 (`0cc6784`) | Persistent `84 pt` bottom thumbnail strip (`alwaysShow` default, `⌥⌘T`) |
| `011-trash-deletion` | PR #13 (`1289cda`) | Reversible Trash (`Delete`/`⌘⌫`), in-window modal, `⌘Z` restore |
| `012-archive-viewer` | PR #14 (`04a57e0`) | Read-only `.zip`/`.cbz` streaming (`64 KB` raw DEFLATE, `CP949`/`CP932`, `ZipCrypto`/`AES`, 5-rule natural sort) |
| `013-waterfall-and-folder-nav` | PR #15 (`71a9e30`) | Grid/masonry browser (`⌘G`), sibling folder jump (`⌥←`/`⌥→`, mouse side buttons), recursive mode |
| `014-hdr-and-extended-formats` | PR #16 (`4f142e0`) | HDR/EDR toggle (default ON, 3-part activation), `JXL`/`EXR`/`PSD`/`DDS`/`HDR` extended formats |
| `015-finder-organize-and-tags` | PR #17 (`eac98c2`) | Constitution `v4.4.0`, Reveal/Copy (PNG), Rename (ext kept, 2-step APFS rollback), Move/Copy, unified single-slot `⌘Z` Undo, 7-color Finder tags & OR filter |
| `016-video-media` | PR #18 (`a733ea0`) | Native `.mp4`/`.mov`/`.m4v` thumbnails (`image(at:)`) & inline playback (muted autoplay + loop), context `Space`, `⌘O` archive routing fix |
| `017-flowvision-ui-ux-parity` | PR #21 (`463f114`) | Unified toolbar, `Justified` rows, sidebar, `⌘F` filter, continuous traversal of folders and archives (details in section 2) |
| `018-gestures-and-view-locks` | PR #23 (`df48323`), #24 (`b192240`), #25 (`d7eab86`), #26 (`54f397b`) | Minimum OS `macOS 26`, hold-to-zoom, rotation and zoom locks, right-drag gestures, wheel and edge-click options, browser multi-select and batches, New Folder from Selection, Show Info |
| `019-tabs-and-vision-tools` | PR #31 (`480452a`), #33 (`62f6b06`), #35 (`b72d5aa`), #36 (`f64e209`), #38 (`c9b8b1c`), #39 (`ae61aa1`), #40 (`8193d6c`), #41 (`7c04597`), #42 (`c7962d9`), #43 (`1d73ef7`), #46 (`9cf3ca2`), #44 (`d309ddd`), #47 (`6b93587`), #49 (`5309fb1`), #50 (`1a8a95c`), #52 (`382f7d9`), #53 (`fe2c13f`), #55 (`aa17108`), #56 (`1a0f351`), #57 (`ea0963a`), #58 (`000f571`), #60 (`35d6af2`), #62 (`49e93b0`), #63 (`4426acd`), #64 (`9c6186a`) | Independent windows, tabs and window restore, always on top, `Vision` text and QR recognition, division of local full checks, minimum OS `macOS 27.3`, release build/check commands, Mac mini (M1) added as target Mac, private folder exclusion (`T180`), launch-app guard and defense-in-depth hardening (`T151`/`T178`), Open decisions `O2`–`O9` fixes, deferred tab restore meeting M1 `500 ms` limit, window/tab close, tab bar, and video restore fixes (`T181`–`T190`), removal of unused decoding code (`T193`), format check before the length of a video is read (`T195`), and fixes for the fullscreen toolbar (`T197`) and a hang in the menu translation (`T199`) |
| `020-two-page-spread-view` | PR #45 (`4fd5100`), #55 (`aa17108`) | Two-page spread view for wide screens: single page, two pages, two pages only when wide, reading direction (from left or right), shift by one page (`⌥⌘P`), solo display for videos, animated images, and wide images; PR #55 fixed 7 spread defects (`T179`) |
| `021-archive-gif-and-webp-webm` | PR #54 (`258dcd3`) | Fixed animated image playback (GIF, WebP, etc., including encrypted archives) inside `.zip`/`.cbz`, strict WebP container header validation, last-frame retention on corrupt trailing frames, and current-frame text/QR recognition |
| `029-wide-color-gamut-pipeline` | PR #71 (`c1564c6`), PR #72 (`3ed45cf`) | Canonical `extendedLinearDisplayP3` 16-bit surface eliminating wide-gamut SDR washout, unnamed custom ICC preservation, gain-map/linear HDR detection & GPU SDR tone-mapping, live multi-display adaptation (`DisplayCapabilityMonitor`), SDR P3 thumbnails/clipboard, `512 MB` fallback, Info HUD/Show Info color metadata UI |
| `022-webm-hardware-playback` | PR #73 (`d42cbc3`), PR 2 | Zero-dependency `DecoderService.xpc` EBML/WebM parsing + compact-binary framing, hardware-only `VideoToolbox` (VP9 M1+, AV1 M3+/M5, fail-closed M1 AV1 notice), `AlphaMode = 1` Metal compositing, overlay transport & shortcuts, `VideoCanvasView` dynamic HDR/SDR (`FR-011`), archive exclusion |

---

## 2. Merged, Manual Checks Open

### `017-flowvision-ui-ux-parity` (merged as PR #21, manual checks `T066` open)
- PRs #19 and #20 merged
- **Clean-room rule**: Zero `FlowVision` GPL code copied; UX patterns only.
- **Implemented scope (`US1`–`US4`, tasks `T001`–`T067`)**:
  - `US4`: Folders and `.zip`/`.cbz` as equal virtual containers with continuous traversal, Back/Forward history (50), stop at boundary + `2 s` confirm auto-advance
  - `US2`: `Justified` row layout, rich cards, collage/cover cards, size slider, ↑/↓ row movement
  - `US1`: Unified toolbar (breadcrumbs, media summary, width-based collapse), five sort keys (EXIF capture date parsed in XPC), fullscreen cursor auto-hide
  - `US3`: `[Folders | Files]` sidebar tree, favorites (up to 20), `⌘F` filter with keep/reset-across-folders settings
- **Performance**: The natural-sort comparator now tokenizes each name once; 10,000-entry first screen `2.0 s → 0.7 s`
- **Deferred**: `US5` / `FR-009` (hold-to-zoom, right-drag gestures, rotation/zoom locks, multi-select, Show Info) moved to `018`
- **Awaiting manual checks (`T066`)**: sandboxed `.app` bookmark size, VoiceOver boundary announcement, fullscreen cursor hide, SMB latency

### `020-two-page-spread-view` (merged as PR #45, checks `T036` and `T041` open)
- **Awaiting manual checks**: in the packaged app, the four arrangements, the change with the window size, moving with the arrow keys, edge clicks, and the wheel, `⌥⌘P`, the state of each tab, VoiceOver, and the Korean and English texts

---

## 3. Planned / Deferred Milestones

> Renumbered from `020-release-hardening` and `021-perf-harness` to `024` and `025` to avoid colliding with merged `020-two-page-spread-view` and `021-archive-gif-and-webp-webm`, while keeping `022`/`023` reserved for WebM and Korean subtitles.

1. **`023` — Korean Subtitle Handling (reserved)**
   - Evaluate video subtitle display and Korean subtitle encoding/rendering quality
3. **`024-release-hardening` — Signing, Notarization & Manual Acceptance** (formerly `020-release-hardening`, reconciled in `028` US3)
   - **Satisfied (`1`)**: Sandboxed `.app` bookmark size check (`017` `T066`/`H1`, `04191d7`, `Mac17,2`, `macOS 27.3.1`, `800 B` bookmark / `settings.json` `2165 B <= 4096 B`)
   - **Gated on external account, hardware, or human check (`8`)**: Developer ID signing & Apple notarization, physical HDR/EDR display brightness verification, real `JXL`/`EXR`/`PSD`/`DDS`/`HDR`/video fixture visual verification, fullscreen pointer return on real mouse movement (`H3`; auto-hide verified), VoiceOver speech checks (`H2`, `H9`, `H10`), real network volume (`H4`), clean-Mac first launch (`H11`), Mac mini View menu across 20 openings (`H12`)
   - **Open (`1`)**: Manual desktop acceptance records for Finder `Reveal`, sandboxed `NSOpenPanel`, and cross-app `Cmd+V`
4. **`025-perf-harness` — Apple Silicon Benchmark Harness** (formerly `021-perf-harness`, reconciled in `028` US3)
   - **Satisfied (`6`, `f13bd89`, `Macmini9,1`, `8 GB`, `macOS 27.3.1`, Swift `6.4.4`, all met at attempt 1)**: 10,000-entry first screen `706 ms` (`<= 1 s`), `openFolder` 10,000 pictures to first shown `746 ms` (`<= 1 s`), filter per keystroke `8.23 ms` (`<= 100 ms`), layout/cache/header/info/new-folder/selection/lookup budgets, all measured main-actor control latencies max `92.9 ms` (`<= 100 ms`), memory growth after `100` silent tries `0 MB` (`<= 10 MB`)
   - **Open (`2`)**: Standing `<= 470 MB` peak-memory automated gate (currently only interactive `footprint` output exists in `limits-check.py memory`), and syncing the remaining `11` timing rows plus interactive part 2 from M1
5. **`019` follow-up — volumes that stop answering (`027` US1 + `028` US2 complete)**
   - Folder listings and file reads run in the read-only `FileReaderService.xpc`, and file commands (Rename, Move, Copy, Trash, tags, New Folder, Undo) run off the main actor under per-volume locks and `FileCommandExecutor` (`8` standing per volume, `16` global), bounding both to `30 s` (`1 s` waiting notice with VoiceOver announcement, Undo slot cleared on unverified timeout/rollback, `2 s` `⌘Q`/`⌘W` wait with **Keep Waiting** / **Quit Anyway** or **Close Anyway**). Remaining limits: quitting during `AVFoundation` video/thumbnail/length reads, an in-flight OS kernel file call, or external item choices on a silent volume can prevent immediate relaunch until the volume answers.
6. **Deferred / `Unavailable` Formats**
   - `.7z`, `.rar` extended archives (requires GPLv3/security audit & dependency decision)
   - `.pcx`, `.mkv`, `.avi` non-native formats
   - `iOS` (excluded under Constitution `v4.4.0`)

---

## 4. Verified Research & Technical Gotchas

- **Korean macOS Finder Color Tags (`_kMDItemUserTags`)**: Actual system defaults are **`"빨간색"`, `"주황색"`, `"노란색"`, `"녹색"`, `"파란색"`, `"보라색"`, `"회색"`** (indices `6,7,5,2,4,3,1`); English uses both `Gray` and `Grey`. Pass **`[String]()`** (never `nil`) to clear tags; always preserve unrelated custom tags.
- **APFS & Normalization**: APFS is normalization-insensitive & preserving. Case-only renames (`photo.jpg` → `Photo.jpg`) on `volumeSupportsCaseSensitiveNamesKey == false` volumes require a **2-step intermediate UUID rename with rollback on step-2 failure**.
- **`FileManager.moveItem` Cross-Volume Risk**: Degrades to non-atomic `copy` + `remove` across volumes. Always check `volumeIdentifierKey` and fail closed cross-volume.
- **`NSPasteboard` Image Copy**: Always call `clearContents()` first; write `.png` via `NSPasteboardItem` to avoid uncompressed `NSImage` TIFF bloat.
- **`AVFoundation` (`macOS 15+`)**: Synchronous `AVAssetImageGenerator.copyCGImage(at:actualTime:)` is **deprecated** — use async `image(at:)`. Enforce explicit `teardown()` (`pause` → `disableLooping` → `removeAllItems` → `player = nil`) and `dismantleNSView`.
- **ISO BMFF `ftyp` Disambiguation**: `HEIC`/`HEICS`/`AVIF` share `ftyp` at offset `4`. `VideoMagicByteSniffer` rejects scriptable payloads first and allowlists video brands only (`isom`, `mp42`, `qt  `, `M4V `, etc.), keeping `videoExtensions` separate from `candidateExtensions`.
- **(Historical, before `macos-15` CI was dropped) Xcode 16.4 SILGen Crash**: `@MainActor` default arguments on `MacViewerModel.init(...)` crash SILGen inside `@StateObject` (`signal 11/10`). Always use optional `= nil` defaults.
- **CLT-Only `SwiftUIMacros` Limit**: `@State` in SwiftUI views fails on CLT-only hosts; use `@Published` on `ObservableObject`. The current development Mac (MacBook Pro 14-inch, M5, 32 GB) has full Xcode 27.3 and no such limit, but the rule stays for contributors with CLT only.
- **Division of PR checks (Constitution `v7.0.0`, `019` PR ⑧)**: The full run on the development Mac (normal, TSan, ASan, timing, real text recognition, packaging, launch) decides about a merge and leaves the `Local Full Run` sign-off on the commit when it passes. GitHub runs only the repository checks on Linux and no macOS job, because some macOS jobs of GitHub never received a runner and were cancelled, the passed PR runs took 8 to 145 minutes (median 23) until the result, and the virtual Macs of GitHub could not check the real text recognition or the timing. How: `CONTRIBUTING.en.md`.
- **GitHub Ruleset**: Blocks `--admin` bypass; the required checks `Local Full Run` and `Governance Audit` must report `SUCCESS` before merge (before PR ⑧: `Build, Test & Package` and `Governance Audit`).
- **5-Rule Natural Sort (`012`)**: CP949/CP932 fallback → NFC + pure-Swift ASCII fullwidth mapping (never `.fullwidthToHalfwidth` on Hangul) → path segment split → base-name before extension → numeric tokens with deferred leading-zero tie-break.
