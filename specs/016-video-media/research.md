# Phase 0 Research: Native Video Thumbnails & Playback (`016-video-media`)

## Decisions

### 1. Native Apple Media Stack & Clean-Room `IINA` UX Methodology (`Q1: A`, `Q6`)
- **Decision**: Use Apple's built-in `AVFoundation` / `AVKit` (`AVQueuePlayer`, `AVPlayerLooper`, `AVPlayerView` with `.floating` / `.inline` controls) with **zero external packages** (no `mpv` / `libmpv`). Study `https://github.com/iina/iina` strictly for macOS UX methodology (clean auto-hiding controls, aspect-preserving inline/fullscreen playback, context-sensitive `Space` play/pause, immediate teardown on media switch) with **zero code copied**.
- **Rationale**: Maintains Constitution Principle VIII zero-dependency mandate and delivers familiar macOS playback polish.

### 2. Async Thumbnail Generation (`V1`)
- **Decision**: Use `AVAssetImageGenerator.image(at:)` (macOS 13+ async/await API) with `appliesPreferredTrackTransform = true` and `maximumSize = CGSize(width: 256, height: 256)`. Never call `macOS 15`-deprecated synchronous `copyCGImage(at:actualTime:)`.
- **Rationale**: Eliminates deprecation warnings, respects Swift 6 strict concurrency, and stays strictly within thumbnail cache bounds (`<= 64` entries / `<= 16 MB`).

### 3. Explicit Teardown & Retain-Cycle Prevention (`V2`)
- **Decision**: Encapsulate playback in a `@MainActor` `VideoPlayerController` exposing `load(url:autoplay:muted:loop:)`, `togglePlayPause()`, and `teardown()`. `teardown()` executes strictly in order: `player?.pause()` → `playerLooper?.disableLooping(); playerLooper = nil` → `player?.removeAllItems(); player = nil`. `VideoCanvasView.dismantleNSView` sets `nsView.player = nil`.
- **Rationale**: Prevents lingering audio and `AVPlayerLooper` / `AVQueuePlayer` / `AVPlayerView` strong retention leaks when switching items, opening Trash/Rename modals, or closing windows.

### 4. Trust Boundary & Video Magic Byte Validation (`V3`, `V4`, `W1`)
- **Decision**: Validate every video file before playback/thumbnailing with `VideoMagicByteSniffer` in `ImageViewerCore`: reject scriptable/document payloads first, then verify ISO BMFF `ftyp` at offset `4..<8` with a strict video-brand allowlist at offset `8..<12` (`isom`, `iso2`, `iso6`, `mp41`, `mp42`, `mmp4`, `avc1`, `qt  `, `M4V `, `M4VH`, `M4VP`, `3gp4`, `3gp5`) — explicitly separate from image brands (`heic`, `heix`, `mif1`, `msf1`, `avif`, `avis`). Keep `DirectoryEnumerator.videoExtensions` (`mp4`, `mov`, `m4v`) strictly separate from `candidateExtensions` so `ZipArchiveReader` remains **images-only** (`Q3: A`, `V4`).
- **Trust Boundary (`W1`)**: Live `AVPlayerView` playback runs in the main app using local regular file URLs inside authorized scope; Apple's OS media pipeline delegates hardware decode out-of-process (`VTDecoderXPCService`), and the main app **omits `com.apple.security.network.client`**, blocking any rogue remote reference atoms at the kernel sandbox layer.

### 5. `Space` Shortcut Dispatch (`W2`) & Xcode 16.4 Safety (`V5`)
- **Decision**: Reuse the existing `Navigation -> Slideshow` `Space` menu action and branch internally (`currentEntry?.mediaKind == .video` → `toggleVideoPlayPause()`, else `toggleSlideshow()`). Any new `@MainActor` parameter on `MacViewerModel.init(...)` MUST default to optional `= nil` (`V5`) to avoid the Xcode 16.4 (`macos-15`) SILGen crash discovered in PR #17.
