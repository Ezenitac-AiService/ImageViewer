**언어 / Language**: [한국어](CAPABILITIES.md) | **[English](CAPABILITIES.en.md)**

# Capabilities & Tiers

| Capability / Format | Tier | Notes |
|---------------------|------|-------|
| JPEG, PNG/APNG, GIF, BMP, TIFF, WebP, ICO, HEIC, HEICS, AVIF | **Core** | Apple `ImageIO` concrete leaf UTIs (`macOS 15+`, `arm64`) |
| Single-file launch / folder browsing / Grid & Waterfall browser (`⌘G`) / sibling folder jump (`⌥←`/`⌥→` & mouse side buttons) / recursive subfolder mode / zoom & pan / drag-and-drop / EXIF auto-orientation & view rotation / Info HUD, sidebar & persistent bottom thumbnail strip (`alwaysShow` default) / reversible Trash deletion (`Delete`/`⌘⌫`, `←`/`→` confirmation, `⌘Z` Undo) / slideshow transitions / immersive fullscreen / wide-gamut color management / `ko`·`en` UI | **Core** | Least-privilege App Sandbox (`user-selected.read-write` for Trash only, `bookmarks.app-scope`), Mos-safe wheel debounce, Metal linear-light mipmaps, `⌥⌘T` strip mode cycle, multi-column `LazyVStack` masonry |
| `iOS` | **Unavailable** | Currently unsupported (`macOS 15+ arm64` only) |
| Read-only `.zip` / `.cbz` archive viewer | **Core** | Random-access streaming inside `DecoderService.xpc`, `64 KB` raw DEFLATE (`CWE-409`), `ZipCrypto` + WinZip `AES` `AE-2`, `CP949`/`CP932` fallback + 5-rule default natural sort |
| JXL, EXR, PSD, DDS, HDR/Radiance (extended formats) & Metal HDR/EDR display | **Extended** | Dynamic `CGImageSourceCopyTypeIdentifiers()` intersection, scriptable-first magic byte sniffing, EDR toggle default ON (`.rgba16Float` + extended linear colorspace together) |
| Reveal in Finder / Copy File & Image (PNG) / Rename (extension preserved, 2-step APFS case-only rollback) / Move (same-volume atomic) & Copy / Unified single-slot `⌘Z` Undo / 7-color Finder Tags (custom preserved, OR filter) | **Core** | Explicit user-initiated actions under Constitution `v4.4.0` (zero writes in `DecoderService.xpc`); archive mode allows Copy Image & parent archive Reveal only |
| Native `.mp4`, `.mov`, `.m4v` video thumbnails & inline playback | **Core** | Zero-dependency Apple `AVFoundation`/`AVKit` (async `image(at:)`, explicit `AVQueuePlayer`/`AVPlayerLooper` `teardown()`), muted autoplay + loop default, `Space` play/pause, excluded from archives |
| PCX, `.mkv`, `.avi`, `.7z`, `.rar` | **Unavailable** | Deferred to subsequent milestones |
| Auto-updater | **Unavailable** | Zero bundled network clients |
| XPC decoder helper isolation (`DecoderService.xpc`) | **Core** | Standalone minimal sandbox (`app-sandbox` only, no `inherit`), zero-CPU-copy `IOSurface` + kernel-property cross-check, `15 s` timeout, `0` same-file retries |
