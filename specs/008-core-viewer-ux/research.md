# Phase 0 Research: Core macOS Viewer UX & Interaction Completion

**Feature**: `008-core-viewer-ux` | **Date**: 2026-12-21 | **Constitution**: `v4.1.0`

## 1. Trackpad Pinch Zoom & Pan on AppKit/CoreAnimation Canvas

- **Decision**: Handle trackpad magnification (`NSMagnificationGestureRecognizer` / `magnify(with:)`) and drag/scroll pan events directly inside `CanvasHostNSView` (`NSViewRepresentable`), forwarding normalized finite deltas to `MacViewerModel` / `ViewerSession`. Apply zoom, pan, and view-only 90° quarter-turn rotation via `CATransaction` (`setDisableActions(true)` for instant manual actions).
- **Rationale**: Keeping high-frequency gesture handling in AppKit avoids SwiftUI view-hierarchy diffing during pinch/pan and guarantees smooth 60/120 Hz feedback while keeping `ViewTransform` math pure, `Sendable`, and unit-testable inside `ImageViewerCore`.

## 2. EXIF Auto-Orientation (`1`–`8`) & Future XPC Contract

- **Decision**: Extract `kCGImagePropertyOrientation` inside `ImageIOMetadataReader` / `ImageIODecoder`, map raw tags `1...8` to domain `ExifOrientation` (defaulting malformed/out-of-range tags to `.up`), apply upright transform consistently for both full-frame and thumbnail decoding (`kCGImageSourceCreateThumbnailWithTransform: true` or deterministic CoreGraphics/CoreAnimation transform), and include `exifOrientation` on `ImageMetadata` and `ImageInfoSnapshot`.
- **Rationale**: Finalizing `ImageMetadata` and `ExifOrientation` inside `ImageViewerCore` before milestone `009` lets a future XPC helper implement the exact same `ImageDecoding` protocol with zero UI rewrite.

## 3. Native Slideshow Transitions (`CALayer` / `CATransition` & Mask Layers)

- **Decision**: Implement slideshow transition effects (`none`, `crossfade`, `push`, `wipe`, `zoomFade`, `centerOpen`, `iris`, `random`) natively on `CanvasHostNSView` using CoreAnimation (`CATransition` / opacity + transform / `CAShapeLayer` mask) with duration clamped to `0.2...2.0 s` (default `crossfade`, `0.6 s`). Trigger transitions **only** when `isSlideshowAdvance == true`; manual arrow/sidebar navigation stays instant (`setDisableActions(true)`). Use an opaque background layer and clear previous content cleanly so differing aspect ratios never bleed stale pixels.
- **Rationale**: Independently re-specifies real user feedback from `edith2580/ImageViewer` `v2.1.0` & `v2.2.3` (unit consistency in seconds, immediate live application on Settings change, non-repeating `random`) natively on Apple CoreAnimation with zero external dependencies.

## 4. Safe In-Window Drag-and-Drop & `-psn_*` Handling

- **Decision**: Register `NSFilenamesPboardType` / `.fileURL` via `NSView.registerForDraggedTypes([.fileURL])` (or SwiftUI `.onDrop(of: [.fileURL])`), filtering strictly to local `isFileURL == true`, ignoring non-file URLs/text, and routing the first valid file (in `singleFile` mode) or folder through the exact same `MagicByteSniffer`, `PathGuard`, and `ResourceLimits` checks as open-panel launches. Filter out legacy LaunchServices `-psn_*` arguments at startup, and ensure `application(_:open:)` handles re-delivery while running.
- **Rationale**: Preserves least-privilege App Sandbox (`user-selected.read-only`, zero `network.client`) and prevents hostile URL/scriptable drops.

## 5. Non-System Dynamic Library Gate (`otool -L`)

- **Decision**: Extend `packaging/verify/assert-macos-bundle.sh` to inspect `otool -L` output on `ImageViewer.app/Contents/MacOS/ImageViewerMacApp` and fail if any linked dylib resides outside `/System/Library/` or `/usr/lib/` (or `@rpath`/`@executable_path`).
- **Rationale**: Prevents accidental Homebrew or non-system dylib links (lesson independently drawn from upstream `v2.2.2`).

## 6. Settings / About Layout & Fork Source Link

- **Decision**: Give `SettingsView` a fixed readable width (`460 pt`), wrapping text for long Korean/English descriptions and paths, separate action buttons cleanly onto their own line, and add a `Link` / `NSWorkspace.shared.open` pointing exclusively to `https://github.com/Ezenitac-AiService/ImageViewer`.
- **Rationale**: Zero `network.client` entitlement required (macOS hands off to the user's default browser); prevents button/label overlap across locales.
