**언어 / Language**: [한국어](SECURITY.md) | **[English](SECURITY.en.md)**

# Security Policy

- All external images, videos, archives, paths, drag-and-drop payloads, bookmarks, and settings files are treated as untrusted (Zero Trust).
- **Least-privilege App Sandbox + Hardened Runtime (`v4.4.0`)**:
  - Main app (`ImageViewerMacApp`): `user-selected.read-write` is restricted to **explicit user-initiated actions only (reversible Trash movement, Rename/same-volume Move/Copy, and Finder color tag writes)**; permanent unlinking and silent background modifications are prohibited. Aside from `bookmarks.app-scope`, no network entitlement is granted.
  - Isolated decoder (`DecoderService.xpc`): runs in a standalone minimal sandbox (`app-sandbox` only, no `inherit`) with **strictly zero write access**.
- **Isolated XPC Decoder (`DecoderService.xpc`)**: All image and archive decoding runs out-of-process with zero-CPU-copy `IOSurface` handoff, kernel-attribute cross-validation, a `15s` timeout, and `0` same-file retries.
- **Text and QR recognition**: The `Vision` framework of macOS runs only inside the isolated decoder. Neither the app nor the decoder has a network entitlement. Recognized content is untrusted: its size and form are checked, and it is never written to logs, settings, or error messages. Only `http` and `https` addresses of QR codes are handed to the default browser, after a question that shows the complete address.
- **`ImageIO` defense in depth**: One-shot `CGImageSourceSetAllowableTypes` with concrete leaf UTIs only (never abstract `public.image`), `kCGImageSourceShouldCache: false`, `512 MB` compressed cap, `150 MP` default pixel cap, and scriptable/document payload rejection (`SVG`, `MVG`, `PDF`, `EPS`, `PS`, `HTML`).
- **Archive, video & path safety**: `.zip`/`.cbz` archives are strictly read-only random-access streams (`64 KB` raw DEFLATE, `CWE-409` defense) with nested videos and writes blocked. `.mp4`/`.mov`/`.m4v` files require scriptable-first ISO BMFF `ftyp` magic-byte sniffing and local regular-file validation. Recursive enumeration, folder jumps, and file organization reject symlinks (`CWE-22`) and stay inside authorized roots.
- **Settings persistence**: Atomic bounded JSON at `Application Support/ImageViewer/settings.json` (`<= 64 KB`, symlink-rejected).
- **Newest OS policy**: Only the newest major version of `macOS` is supported, from `macOS 27.3` on (`arm64`, as of December 2026), because Apple corrected vulnerabilities in reading images in 27.2 and 27.3. An OS without security updates is never a target. Reviewed when a new major version ships. `macOS 27.2` and earlier are not supported.
- **Checked Macs**: The app is checked on the MacBook Pro 14-inch (M5) and the MacBook Neo. The MacBook Air (M5) is a target too but was not checked, and neither is any other Mac with Apple Silicon. A security report is nevertheless judged by the code, **whatever Mac it comes from**, and is never closed because that Mac is not checked.
- Please report vulnerabilities privately rather than opening public issues.
