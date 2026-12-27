# Copyright & Modification Notice (NOTICE)

**Language / 언어**: [한국어](NOTICE) | **[English](NOTICE.en.md)**

```text
ImageViewer (Apple Silicon macOS Native Swift Edition)
Copyright (C) edith2580
Copyright (C) 2026 Ezenitac-AiService
```

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, version 3 of the License (`GPL-3.0-only`).

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
GNU General Public License in [LICENSE](LICENSE) for more details.

---

## Modification & Origin Notice (GNU GPLv3 Section 5(a))

- **Original Upstream Project**: https://github.com/edith2580/ImageViewer (Windows C#/.NET `v1.0.6` baseline)
- **Independent Fork & Modification Dates**: `2026-11-16` · `2026-11-17` · `2026-11-24` · `2026-12-21`–`2026-12-27` (Apple Silicon macOS-native Swift 6 cutover and subsequent feature/security updates) — `Ezenitac-AiService` (https://github.com/Ezenitac-AiService/ImageViewer)
- **Summary of Prominent Modifications**:
  - Re-architected from the Windows-only C#/.NET `v1.0.6` codebase into a native Apple Silicon `macOS 27.3+` Swift 6 architecture (`ImageViewerCore`, `ImageViewerMacApp`, `ImageViewerDecoderService`) with zero external Swift package dependencies.
  - Built on Apple system frameworks (`SwiftUI`, `AppKit`, `Metal`, `ImageIO`, `AVFoundation`, `Vision`) with a standalone minimal-sandbox XPC decoder (`DecoderService.xpc`), read-only `.zip`/`.cbz` streaming (including animated images), two-page spread view, tabs and window restore, Finder-style file organization (Trash, Rename, Move, Copy, Create Folder, color tags), on-device text/QR recognition, and zero network entitlements.
  - Isolated OS bundle identifiers (`com.ezenitac.imageviewer`) and issue/security/release workflows exclusively to `Ezenitac-AiService/ImageViewer`.
  - Earlier historical baselines remain preserved under immutable Git tags: the retired 2026-11 Rust workspace at `legacy-rust-v1.1.0-alpha.2` and the original Windows C#/.NET `v1.0.6` release at `legacy-v1.0.6`.

For the current zero-dependency status and historical Rust archive third-party attributions, see [THIRD_PARTY_NOTICES.en.md](THIRD_PARTY_NOTICES.en.md) ([한국어](THIRD_PARTY_NOTICES.md)).
