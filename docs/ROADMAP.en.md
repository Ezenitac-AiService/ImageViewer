**언어 / Language**: [한국어](ROADMAP.md) | **[English](ROADMAP.en.md)**

# ImageViewer Roadmap, Analysis & Research Record

> Last updated: `2026-12-21` (`main` @ `a733ea0`, Constitution `v4.4.0`)
> Durable reference restoring project status, verified research findings, and deferred milestones across sessions.

---

## 1. Completed & Merged Milestones (`main` @ `a733ea0`)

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

---

## 2. Active Draft Milestone

### `017-flowvision-ui-ux-parity` (Spec complete, awaiting `/speckit-plan`)
- Path: `specs/017-flowvision-ui-ux-parity/spec.md` (`16/16` checklist pass)
- **Clean-room rule**: Zero `FlowVision` GPL code copied; UX patterns only.
- **Confirmed decisions (`Q1`–`Q5`)**:
  - `Q1: B`: Phases 1 + 2 combined (Unified Toolbar + breadcrumbs + media counts + `.justified` row waterfall + rich cards + subfolder/archive container cards + thumbnail size slider + `[Folders | Files]` sidebar tree + `⌘F` live search/filter + continuous mixed container traversal)
  - `Q2: A`: Subfolder card default preview **Collage/Tile** (up to 3–4 images)
  - `Q3: A`: Container boundary default **Stop at boundary** (`autoAdvanceAcrossContainers = false`, optional Settings toggle)
  - `Q4: A`: **Single-click opens immediately** for all browser cards (images, videos, subfolders, `.zip`/`.cbz`)
  - `Q5: A`: Favorites stored inside `settings.json`, capped at **`20` entries** (safe under `64 KB` ceiling)
- **Differentiator**: Treats `.zip`/`.cbz` as first-class virtual containers alongside subfolders (cards, tree leaf nodes, breadcrumbs, continuous mixed traversal, read-only inside `DecoderService.xpc`).

---

## 3. Planned / Deferred Milestones

1. **`018-gestures-and-view-locks` (P2)** — Phase 3 split from `017`
   - Hold-to-zoom (`100%` / fit), optional right-drag gestures & `W/A/S/D`
   - Rotation/zoom locks, wheel mode (navigate vs zoom) & sensitivity, edge-click navigation, tooltip toggle
   - Browser multi-select (`Shift`/`⌘`), expanded context menu (New Folder from Selection, Show Info popover; zero `Shift+Delete` permanent delete)
2. **`019-tabs-and-vision-tools` (P3, optional)** — Phase 4 split from `017`
   - Native `NSWindow` tabs (`⌘`-click background tab, `⌘⇧T` reopen), Always-on-Top
   - On-device Apple `Vision` OCR / QR (zero external deps / network)
3. **`020-release-hardening` — Signing, Notarization & Manual Acceptance**
   - Developer ID signing & Apple notarization (persistent cross-rebuild bookmarks)
   - Physical HDR/EDR hardware brightness verification
   - Real `JXL`/`EXR`/`PSD`/`DDS`/`HDR`/video fixture visual verification
   - Manual desktop checks: Finder `Reveal`, sandboxed `NSOpenPanel`, cross-app `Cmd+V`, `AXUIElement`/VoiceOver
4. **`021-perf-harness` — Apple Silicon Benchmark Harness**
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
- **Xcode 16.4 (`macos-15` CI) SILGen Crash**: `@MainActor` default arguments on `MacViewerModel.init(...)` crash SILGen inside `@StateObject` (`signal 11/10`). Always use optional `= nil` defaults.
- **CLT-Only `SwiftUIMacros` Limit**: `@State` in SwiftUI views fails on CLT-only hosts; use `@Published` on `ObservableObject`.
- **GitHub Ruleset**: Blocks `--admin` bypass; `pull_request` `macos-26` check must report `SUCCESS` before merge.
- **5-Rule Natural Sort (`012`)**: CP949/CP932 fallback → NFC + pure-Swift ASCII fullwidth mapping (never `.fullwidthToHalfwidth` on Hangul) → path segment split → base-name before extension → numeric tokens with deferred leading-zero tie-break.
