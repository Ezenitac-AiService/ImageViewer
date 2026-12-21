# Interface Contracts: Native Video Thumbnails & Playback (`016-video-media`)

## Core Separation Contract (`V4`)
- `DirectoryEnumerator.candidateExtensions`: **images only** (unchanged; reused by `ZipArchiveReader`, keeping `.zip`/`.cbz` archives images-only per `Q3: A`).
- `DirectoryEnumerator.videoExtensions: Set<String> = ["mp4", "mov", "m4v"]` (used exclusively by folder enumeration when discovering local mixed media).

## `⌘O` Archive Routing Contract (`FR-008`, `Q4`)
- `MacViewerModel.openSelectedURL(_ url: URL, acquireSecurityScope: Bool = true)` routes:
  - directory → `openFolder(url:acquireSecurityScope:)`
  - `.zip` / `.cbz` → `openArchive(url:acquireSecurityScope:)`
  - video (`.mp4`/`.mov`/`.m4v`) → `openSingleVideo(url:acquireSecurityScope:)`
  - otherwise → `openSingleFile(url:acquireSecurityScope:)`
- Used consistently by `menu.open` (`⌘O`), `handleDroppedURLs`, and `application(_:open:)`.

## Video Playback Lifecycle Contract (`V2`, `FR-005`)
- `@MainActor VideoPlayerController`:
  - `load(url: URL, autoplay: Bool, muted: Bool, loop: Bool) -> Bool` (rejects non-file URLs, symlinks, and failing `VideoMagicByteSniffer` checks)
  - `togglePlayPause()`
  - `teardown()` (`pause()` → `disableLooping()` → `removeAllItems()` → `player = nil`)
- `VideoCanvasView.dismantleNSView` sets `nsView.player = nil`.
- `MacViewerModel` calls `videoController.teardown()` when switching entries, opening Trash/Rename modals, opening archives, or terminating.
