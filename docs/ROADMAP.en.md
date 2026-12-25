**언어 / Language**: [한국어](ROADMAP.md) | **[English](ROADMAP.en.md)**

# ImageViewer Roadmap, Analysis & Research Record

> Last updated: `2026-12-25` (`main` @ `b72d5aa`, Constitution `v6.1.0`)
> Durable reference restoring project status, verified research findings, and deferred milestones across sessions.

---

## 1. Completed & Merged Milestones (`main` @ `54f397b`)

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
| `018-gestures-and-view-locks` | PR #23 (`df48323`), #24 (`b192240`), #25 (`d7eab86`), #26 (`54f397b`) | Minimum OS `macOS 26`, hold-to-zoom, rotation and zoom locks, right-drag gestures, wheel and edge-click options, browser multi-select and batches, New Folder from Selection, Show Info |

---

## 2. Active Draft Milestone

### `017-flowvision-ui-ux-parity` (Implemented on branch `017-gallery-implementation`, PR pending)
- Path: `specs/017-flowvision-ui-ux-parity/` (spec, plan, research, data model, contracts, tasks; PRs #19 and #20 merged)
- **Clean-room rule**: Zero `FlowVision` GPL code copied; UX patterns only.
- **Implemented scope (`US1`–`US4`, tasks `T001`–`T067`)**:
  - `US4`: Folders and `.zip`/`.cbz` as equal virtual containers with continuous traversal, Back/Forward history (50), stop at boundary + `2 s` confirm auto-advance
  - `US2`: `Justified` row layout, rich cards, collage/cover cards, size slider, ↑/↓ row movement
  - `US1`: Unified toolbar (breadcrumbs, media summary, width-based collapse), five sort keys (EXIF capture date parsed in XPC), fullscreen cursor auto-hide
  - `US3`: `[Folders | Files]` sidebar tree, favorites (up to 20), `⌘F` filter with keep/reset-across-folders settings
- **Performance**: The natural-sort comparator now tokenizes each name once; 10,000-entry first screen `2.0 s → 0.7 s`
- **Deferred**: `US5` / `FR-009` (hold-to-zoom, right-drag gestures, rotation/zoom locks, multi-select, Show Info) moved to `018`
- **Awaiting manual checks (`T066`)**: sandboxed `.app` bookmark size, VoiceOver boundary announcement, fullscreen cursor hide, SMB latency

---

## 3. Planned / Deferred Milestones

1. **`019-tabs-and-vision-tools`** — Phase 4 split from `017` (`specs/019-tabs-and-vision-tools/`, three PRs and three follow-up PRs; features implemented, follow-up work open)
   - **Merged (PR ①)**: independent windows, file changes shared between windows, one file operation at a time
   - **Merged (PR ②, #33 `62f6b06`)**: tabs, restoring windows and tabs, Always on Top
   - **Merged (PR ③, #35 `b72d5aa`)**: text recognition, reading QR codes
   - **Merged (PR ④, #36 `f64e209`)**: division of the checks between the local full run and GitHub
   - **In progress**: the PR for minimum OS `macOS 27`, then PR ⑤ (locations that cannot be read or do not answer, an old message over an empty folder)
   - Native `NSWindow` tabs (`⌥⌘`-click and wheel-click background tabs, `⌘⇧T` reopen), Always-on-Top
   - On-device Apple `Vision` OCR / QR (zero external deps / network)
2. **`020-release-hardening` — Signing, Notarization & Manual Acceptance**
   - Developer ID signing & Apple notarization (persistent cross-rebuild bookmarks)
   - Physical HDR/EDR hardware brightness verification
   - Real `JXL`/`EXR`/`PSD`/`DDS`/`HDR`/video fixture visual verification
   - Manual desktop checks: Finder `Reveal`, sandboxed `NSOpenPanel`, cross-app `Cmd+V`, `AXUIElement`/VoiceOver
3. **`021-perf-harness` — Apple Silicon Benchmark Harness**
   - Automated measurement for 10,000-file first image `<= 1 s`, control latency `<= 100 ms`, memory target `<= 470 MB`
5. **Deferred / `Unavailable` Formats**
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
- **Division of PR checks (Constitution `v6.0.0`)**: The full checks (normal, TSan, ASan, timing) run on the development Mac, and GitHub CI checks the build, functional tests, and packaging on `macOS 27` (`xcode-27` runner). The 8 tests of the real text recognition run only in the local full run, because macOS cannot prepare the recognition model on the image of GitHub (`019` T135). The command for the local full run and the change of the CI settings are implemented in `019` tasks T123 and T124 (PR ④). The correction for locations that cannot be read or do not answer (T114, PR ⑤) follows after the PR for the move to `macOS 27`. Evidence: `specs/019-tabs-and-vision-tools/research.md` R16.
- **GitHub Ruleset**: Blocks `--admin` bypass; the required checks `Build, Test & Package` and `Governance Audit` must report `SUCCESS` before merge.
- **5-Rule Natural Sort (`012`)**: CP949/CP932 fallback → NFC + pure-Swift ASCII fullwidth mapping (never `.fullwidthToHalfwidth` on Hangul) → path segment split → base-name before extension → numeric tokens with deferred leading-zero tie-break.
