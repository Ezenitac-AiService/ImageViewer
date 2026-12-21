# Phase 0 Research: Out-of-Process Decoder Isolation (`009-xpc-decoder-isolation`)

**Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md) | **Constitution**: `v4.2.0`

## 1. IPC Transport: `NSXPCConnection` vs Swift `XPCSession`
- **Decision**: Use **`NSXPCConnection`** targeting the embedded service `com.ezenitac.imageviewer.DecoderService` inside `Contents/XPCServices/DecoderService.xpc`.
- **Rationale**:
  - `NSXPCConnection` supports `NSFileHandle` descriptor passing, `xpc_object_t` (`IOSurfaceCreateXPCObject` / `IOSurfaceLookupFromXPCObject`), `NSSecureCoding` metadata envelopes, `invalidationHandler` / `interruptionHandler`, and `setCodeSigningRequirement(_:)` (`macOS 13+`).
  - Native Swift `XPCSession` (`macOS 14+`) simplifies `Codable` RPC messages, whereas mixing low-level `IOSurface` `xpc_object_t` + `NSFileHandle` transfer and `setCodeSigningRequirement` is directly documented and battle-tested on `NSXPCConnection` with Command Line Tools-only `MacOSX*.sdk`.
- **Official References**:
  - Apple Developer Documentation: `NSXPCConnection`, `setCodeSigningRequirement(_:)`, `IOSurfaceCreateXPCObject(_:)`, `IOSurfaceLookupFromXPCObject(_:)`.

## 2. Standalone Helper Sandbox (NO `com.apple.security.inherit`)
- **Decision**: Embed `packaging/macos/DecoderService.entitlements` containing **only**:
  - `com.apple.security.app-sandbox = true`
  - Explicitly **omit** `com.apple.security.inherit`, `com.apple.security.files.user-selected.*`, `com.apple.security.files.bookmarks.app-scope`, and `com.apple.security.network.client`.
- **Rationale**:
  - Per Apple Technical Q&A QA1773 and App Sandbox Design Guide, `com.apple.security.inherit` inherits parent entitlements (violating `FR-002`) and prohibits declaring separate sandbox constraints.
  - Passing an open read-only `FileHandle` (POSIX `fd`) per request lets the standalone sandboxed helper decode **only** that authorized file without directory enumeration, bookmark, or network access.

## 3. `IOSurface` Zero-CPU-Copy Transfer & Pixel Format Mapping
- **Decision**:
  - Transfer decoded pixels via `IOSurfaceCreateXPCObject` / `IOSurfaceLookupFromXPCObject`.
  - Adaptive pixel precision honoring `ResourceLimits` (`<= 512 MB`):
    - Standard sRGB: `kCVPixelFormatType_32BGRA` (`4 B/px`) → `MTLPixelFormat.bgra8Unorm_srgb`.
    - Wide-gamut `Display P3` / `>= 10-bit`: packed `10-bit` `4 B/px` (`bgr10a2Unorm` / `kCVPixelFormatType_30RGBLEPackedWideGamut` when supported by device/driver) default; fallback to `kCVPixelFormatType_32BGRA` with explicit `Display P3` ICC metadata if driver rejects 10-bit packed surface.
    - High-precision `kCVPixelFormatType_64RGBAHalf` (`8 B/px`) → `MTLPixelFormat.rgba16Float`: permitted **only** when total allocation fits `<= 512 MB` (`<= ~67 MP`).
  - Because `MTLDevice.makeTexture(descriptor:iosurface:plane:)` requires `storageMode = .shared` and `mipmapLevelCount = 1`, the main app performs a **GPU-side blit/copy** into a private mipmapped `MTLTexture` + `blit.generateMipmaps(for:)` (zero CPU pixel copy).
  - Always cross-check `IOSurfaceGetWidth`, `IOSurfaceGetHeight`, `IOSurfaceGetAllocSize <= 512 MB`, and allowlisted `IOSurfaceGetPixelFormat` against `DecodeResult` metadata before creating any `MTLTexture`.

## 4. Embedded `.xpc` Bundle Assembly Without Full Xcode
- **Decision**: Build `ImageViewerDecoderService` as a SwiftPM executable target inside `Package.swift` (zero external deps, Swift 6 strict concurrency), then assemble `dist/ImageViewer.app/Contents/XPCServices/DecoderService.xpc/Contents/{MacOS,Info.plist}` inside `packaging/macos/package-macos.sh`, signing the helper **inside-out** before signing the outer `.app` bundle with Hardened Runtime.
- **Verification**: Extend `packaging/verify/assert-macos-bundle.sh` to validate `DecoderService.xpc` architecture (`arm64`), `LSMinimumSystemVersion == 15.0`, standalone entitlements (`app-sandbox = true`, no `inherit`, no `network.client`, no `user-selected.*`, no `bookmarks.*`), strict `codesign --verify --deep --strict`, and `otool -L` confirming **zero non-system dynamic libraries**.

## 5. Peer Code-Signing Requirement (`Developer ID` vs Local `ad-hoc`)
- **Decision**: Never add `#if DEBUG` security bypasses (Constitution Principle IV).
  - For embedded bundle-local `XPCServices`, rely on macOS LaunchServices bundle containment + `codesign` designated requirement check where a Team ID is present.
  - On `ad-hoc` local/CI builds (lacking a Team ID), explicitly document per Constitution Principle VI that `anchor apple generic` Team ID checks cannot match ad-hoc signatures.

## 6. Lifecycle, Timeout & Fault Recovery
- **Decision**:
  - Reusable persistent helper worker during normal browsing.
  - Single default `15 s` per-request timeout; immediate cancellation when the user switches images.
  - Zero (`0`) automatic retries on the same crashing/timed-out file; immediately invalidate the helper connection, fail closed with a redacted `ko`/`en` diagnostic, and respawn a fresh worker only on the next image selection.
  - Production builds never silently fall back to unrestricted in-process decoding (`FR-007`).
