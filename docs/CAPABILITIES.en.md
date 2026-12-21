**언어 / Language**: [한국어](CAPABILITIES.md) | **[English](CAPABILITIES.en.md)**

# Capabilities & Tiers

| Capability / Format | Tier | Notes |
|---------------------|------|-------|
| JPEG, PNG/APNG, GIF, BMP, TIFF, WebP, ICO, HEIC, HEICS, AVIF | **Core** | Apple `ImageIO` concrete leaf UTIs (`macOS 15+`, `arm64`) |
| Single-file launch / folder browsing / zoom & pan / drag-and-drop / EXIF auto-orientation & view rotation / Info HUD, sidebar & persistent bottom thumbnail strip (`alwaysShow` default) / reversible Trash deletion (`Delete`/`⌘⌫`, `←`/`→` confirmation, `⌘Z` Undo) / slideshow transitions / immersive fullscreen / wide-gamut color management / `ko`·`en` UI | **Core** | Least-privilege App Sandbox (`user-selected.read-write` for Trash only, `bookmarks.app-scope`), Mos-safe wheel debounce, Metal linear-light mipmaps, `⌥⌘T` strip mode cycle |
| `iOS` | **Unavailable** | Currently unsupported (`macOS 15+ arm64` only) |
| PSD, DDS, PCX, JXL, EXR, `.zip`/`.cbz` | **Unavailable** | Deferred to subsequent milestones |
| Auto-updater | **Unavailable** | Zero bundled network clients |
| XPC decoder helper isolation (`DecoderService.xpc`) | **Core** | Standalone minimal sandbox (`app-sandbox` only, no `inherit`), zero-CPU-copy `IOSurface` + kernel-property cross-check, `15 s` timeout, `0` same-file retries |
