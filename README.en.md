**언어 / Language**: [한국어](README.md) | **[English](README.en.md)**

# ImageViewer

![ImageViewer app icon and horizontal banner on a dark slate-indigo background](docs/assets/github-banner.png)

`macOS 27.3+ arm64` · `Swift 6` · `GPL-3.0-only` · `Dependencies: 0` · `2.0.0-alpha.4`

A fast, secure native Apple Silicon macOS viewer for images, comic archives, and videos.

## Key Features

- **Adaptive Browser & Navigation**: Single-file/folder open, drag and drop, Grid, `Justified`, and Waterfall (Masonry) browser (`⌘G`), live filter (`⌘F`), previous/next sibling folder jump (`⌥←`/`⌥→` and mouse side buttons), optional recursive subfolder browsing (off by default), and persistent bottom thumbnail strip (`⌥⌘T`).
- **Two-Page Spread View (`020`)**: Supports Single Page, Two-Page Spread, and Auto When Wide with LTR/RTL reading direction and Odd+Even or Shift pairing (`⌥⌘P`). Wide landscape images, animations, and videos display solo, and state is kept per tab.
- **Tabs & Windows**: Open folders, archives, and images in tabs or independent windows, reopen closed tabs (`⌘⇧T`), and restore windows and tabs at the next start (off by default). Each window can stay on top.
- **Text Recognition & QR Codes**: Select and copy Korean and English text in images (`⇧⌘E`) and read QR codes (`⇧⌘K`). On animated images (folders and archives), recognition reads the currently displayed frame—all on your Mac.
- **Read-Only Archive Viewer**: Stream still and animated images (`GIF`, `WebP`, etc.) directly from `.zip` / `.cbz` archives with no temp extraction (encrypted archive support, Korean/Japanese filename encoding fallback, and natural filename sorting).
- **Extended Formats, HDR/EDR & Video**: Supports `JXL`, `EXR`, `PSD`, `DDS`, and `HDR/Radiance` with HDR/EDR high-dynamic-range display, plus native `.mp4`/`.mov`/`.m4v` thumbnails and inline playback.
- **Finder Integration & Color Tags**: Reveal in Finder, copy file/image (PNG), extension-preserving rename, atomic same-volume move/copy, Create Folder, 7-color Finder tags with OR filtering, Move to Trash (`Delete`/`⌘⌫`), and unified undo (`⌘Z`).
- **Viewing Controls & Localization**: EXIF auto-orientation and view rotation, rotation/zoom locks (`⌥⌘R`/`⌥⌘Z`), zoom/pan, slideshow transitions, Info HUD (`⌘I`), immersive fullscreen (`⌃⌘F`), and bilingual `ko`/`en` UI (**Language** in Settings applies without a restart; windows and menu items that macOS itself shows, such as the Open panel, keep the system language).

![Concept preview of ImageViewer showing translucent glass cards and a waterfall gallery window](docs/assets/web-hero.png)
<sub>The image above is a design concept preview for this project.</sub>

## Shortcuts

See [Capabilities](docs/CAPABILITIES.en.md) for the complete supported-format matrix, feature tiers, and exclusions.

| Category | Shortcut | Action |
| :--- | :--- | :--- |
| **Navigation** | `⌘G` | Toggle single image / Grid & Waterfall browser |
| **Navigation** | `⌘F` | Live browser filter (name, tags, type) |
| **Navigation** | `←` / `→`, `↑` / `↓` | Previous / next media item (`↑` / `↓` move a zoomed image) |
| **Navigation** | `⌥←` / `⌥→` | Previous / next sibling folder (mouse side buttons supported) |
| **View** | `Space` | Play/pause video or toggle image slideshow |
| **View** | `⌘L` / `⌘I` | Toggle sidebar / Info HUD |
| **View** | `⌥⌘T` | Cycle bottom thumbnail strip mode |
| **View** | `⌥⌘P` | Shift two-page spread pairing by one page |
| **View** | `⌘R` / `⇧⌘R` | Rotate view clockwise / counter-clockwise |
| **View** | `⌃⌘F` | Toggle immersive fullscreen |
| **Recognize** | `⇧⌘E` / `⇧⌘K` | Recognize text / read QR codes (on the Mac only) |
| **Organize** | `Delete` / `⌘⌫` | Move to Trash (confirmation supported) |
| **Organize** | `⌘Z` | Undo last action (Trash, Rename, Move, Copy, or New Folder) |

## Getting Started

### Requirements & Platforms

- **Supported**: Apple Silicon (`arm64`), **macOS 27.3 or later**, Swift 6.4+ toolchain (Xcode or Command Line Tools)
- **Target Macs**: MacBook Pro 14-inch (M5), MacBook Air (M5), MacBook Neo, and Mac mini (M1). The app is developed on the MacBook Pro and checked on the MacBook Pro and the Mac mini. The MacBook Neo is checked only when it is available, and the release notes say whether it was. Nothing is checked on a MacBook Air. It can be installed on other Macs with Apple Silicon and `macOS 27.3`, but is not checked there.
- **Faults on another Mac**: A fault that also appears on one of the target Macs is handled; otherwise the report is answered and closed. A security report is judged by the code, whatever Mac it comes from ([Security Policy](SECURITY.en.md)).
- **`macOS 27.0`–`27.2`**: Not supported, because the app opens images from strangers and Apple corrected vulnerabilities in reading images in 27.2 and 27.3. An update of `macOS` is recommended. Without it you can keep `2.0.0-alpha.1`, the last release that supported them, but the vulnerabilities stay.
- **Excluded / Unsupported**: `macOS 26 Tahoe` and earlier, `iOS` (currently unsupported), `Linux`, `Android`, Intel `x86_64`, and `Windows`

### Build & Run

```bash
# Clone the repository, then enter the project folder
cd ImageViewer

# Package release .app bundle and .dmg (Apple Silicon arm64)
./packaging/macos/package-macos.sh

# Launch the built app
open dist/ImageViewer.app
```

> [!NOTE]
> Packaging defaults to ad-hoc signing (`-`) and creates `dist/ImageViewer.app` and `dist/ImageViewer-macos-arm64.dmg`. Rebuilds can reset stored folder bookmarks; see [First Launch Guide](docs/FIRST_LAUNCH.en.md) for initial setup and folder authorization steps.

## Security & Architecture

- **Zero external dependencies**: Built exclusively with Apple system frameworks (`SwiftUI`, `AppKit`, `Metal`, `ImageIO`, `AVFoundation`, `Vision`).
- **No network entitlement**: Processes local files only, with zero telemetry and no bundled auto-updater.
- **Isolated decoding and reading**: Untrusted images and archives decode inside a separate read-only XPC helper (`DecoderService.xpc`), and folder listings and file reads run in a separate read-only XPC process (`FileReaderService.xpc`).

<details>
<summary>Technical Architecture & Security Details</summary>

- **Least-privilege App Sandbox (`v4.4.0`)**: `user-selected.read-write` is restricted to explicit user-initiated actions (Move to Trash, Rename, same-volume Move/Copy, Create Folder, and Finder color tag writes); permanent unlinking and silent background edits are prohibited. No network entitlement is granted beyond `bookmarks.app-scope`.
- **`DecoderService.xpc` & `FileReaderService.xpc` isolation**: Both run in standalone minimal sandboxes (`app-sandbox` only, no `inherit`). `DecoderService.xpc` uses zero-CPU-copy `IOSurface` handoff, kernel-attribute cross-validation, a `15s` timeout, and `0` same-file retries; `FileReaderService.xpc` bounds folder reads on silent volumes to `30s` so the app stays responsive.
- **`ImageIO` defense in depth**: One-shot `CGImageSourceSetAllowableTypes` with concrete leaf UTIs only, `kCGImageSourceShouldCache: false`, `512 MB` compressed cap, `150 MP` default pixel cap, disguised scriptable/document rejection (`SVG`, `MVG`, `PDF`, `EPS`, `PS`, `HTML`), and `O_NOFOLLOW` symlink rejection for directly opened images and videos.
- **Settings persistence**: Atomic bounded JSON at `Application Support/ImageViewer/settings.json` (`<= 64 KB`, symlink-rejected).

</details>

## Development, Verification & Documentation

```bash
# 1. Build with Swift 6
swift build -Xswiftc -swift-version -Xswiftc 6

# 2. Run unit & integration tests
swift test --no-parallel -Xswiftc -swift-version -Xswiftc 6

# 3. All checks before a PR: with TSan, ASan, timing, repository checks, and packaging (commit first)
python3 packaging/verify/local-check.py
```

- **Documentation**:
  - [Capabilities](docs/CAPABILITIES.en.md) — supported formats, feature tiers, and exclusions
  - [First Launch Guide](docs/FIRST_LAUNCH.en.md) — opening files, archives, videos, and folder permissions
  - [Security Policy](SECURITY.en.md) — App Sandbox (`v4.4.0`), `DecoderService.xpc` isolation, and reporting
  - [Changelog](CHANGELOG.en.md) — release history and feature updates
  - [Roadmap](docs/ROADMAP.en.md) — merged milestones, planned work, and technical notes
  - [Contributing](CONTRIBUTING.en.md) — development and pull request guidelines

## License & Upstream Courtesy

Licensed under **GNU GPLv3 (`GPL-3.0-only`)** and maintained as an independent fork of `edith2580/ImageViewer` (`v1.0.6`). Historical snapshots remain preserved under immutable tags `legacy-rust-v1.1.0-alpha.2` and `legacy-v1.0.6`.

Original `edith2580` copyright notices are preserved ([NOTICE](NOTICE.en.md), [THIRD_PARTY_NOTICES.en.md](THIRD_PARTY_NOTICES.en.md)). Please report bugs and questions in the `Ezenitac-AiService/ImageViewer` repository issues rather than the upstream repository.
