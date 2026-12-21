# Viewer UX & Bundle Contracts: `008-core-viewer-ux`

**Feature**: `008-core-viewer-ux` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## 1. Gesture & Keyboard Shortcut Contract

| Shortcut / Gesture | Action | Notes |
|--------------------|--------|-------|
| Pinch (`magnify`) / `⌘+` / `⌘-` | Zoom in/out (`0.1...32.0×`) | Switches `fitMode` to `.manual` |
| Drag / Scroll (when zoomed) | Pan (`\|x\|, \|y\| <= 100,000`) | Finite clamped |
| `⌘0` | Fit to window | Resets `zoomScale = 1.0`, `panOffset = .zero`, `fitMode = .fitToWindow` |
| `⌘1` | Actual size (`100%`) | `fitMode = .actualSize`, centered |
| `⌃⌘F` / `F` / Double-click | Toggle IINA-style immersive fullscreen | Auto-hides menu bar, Dock, and top chrome (hover reveals); preserves image/zoom/pan/rotation |
| Wheel (image nav) | Previous / Next image | Ignores `momentumPhase`; accumulates `hasPreciseScrollingDeltas` + `150 ms` cooldown (prevents Mos double-skip) |
| `⌘R` / `⇧⌘R` | Rotate view +90° / -90° | In-memory only (`read-only` sandbox); resets on image switch |
| `⌘I` | Toggle Info HUD | Hidden by default on launch; basename only (no full host path) |
| `⌘L` | Toggle folder file list sidebar | Hidden by default on launch; lazy list; `singleFile` shows current + grant action |
| `←` / `→` / sidebar click | Navigate images | Instant switch (NO slideshow transition); resets rotation & zoom/pan |
| `Space` | Toggle slideshow | Uses configured `SlideshowTransitionSettings` immediately |

## 2. Drag-and-Drop & LaunchServices Contract

1. Only local `URL` values with `isFileURL == true` are accepted; non-file URLs/text fail closed without network access.
2. When multiple files are dropped simultaneously, only the **first valid file** opens in `singleFile` mode.
3. Legacy LaunchServices `-psn_*` CLI arguments are stripped/ignored silently at startup.
4. `application(_:open:)` handles re-delivery while the app is already running.
5. Dropped URLs outside the sandbox container MUST acquire access via `startAccessingSecurityScopedResource()` and balance every successful start with `stopAccessingSecurityScopedResource()` on file/folder switch, close, or termination (`Error 257` and kernel handle leak prevention).
6. Every dropped path runs through `MagicByteSniffer`, `PathGuard`, and `ResourceLimits`.

## 3. Bundle Dynamic Library Contract (`assert-macos-bundle.sh`)

`otool -L <ImageViewer.app>/Contents/MacOS/ImageViewerMacApp` MUST contain **only**:
- `/System/Library/...`
- `/usr/lib/...`
- `@rpath/...` / `@executable_path/...` (if any)

Any `/opt/homebrew/...` or `/usr/local/...` non-system dynamic library fails the bundle gate.

## 4. Settings/About Contract

- Fixed readable width (`460 pt`) with wrapped text in `ko` and `en`.
- Source link targets exclusively `https://github.com/Ezenitac-AiService/ImageViewer`.
- Slideshow transition effect and duration changes save atomically (`<= 64 KB` JSON) and update the active slideshow **immediately**.
