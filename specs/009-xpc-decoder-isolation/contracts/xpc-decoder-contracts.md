# Contracts: XPC Decoder Isolation (`009-xpc-decoder-isolation`)

**Feature**: `009-xpc-decoder-isolation` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## 1. Service Protocol (`ImageViewerDecoderXPCProtocol`)
```swift
@objc public protocol ImageViewerDecoderXPCProtocol: NSObjectProtocol {
    func inspectMetadata(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxPixelCount: Int64,
        maxCompressedBytes: Int64,
        reply: @escaping (Data?, NSNumber?) -> Void
    )

    func decodeFrame(
        generationID: UInt64,
        fileHandle: FileHandle,
        frameIndex: Int,
        maxPixelCount: Int64,
        maxCompressedBytes: Int64,
        maxOutputBytes: Int64,
        reply: @escaping (xpc_object_t?, Data?, NSNumber?) -> Void
    )
}
```
- **Reply payload**: JSON-encoded bounded metadata (`<= 1_064_960` bytes incl. `<= 1 MB` ICC profile) + optional `ViewerError` raw code.
- **No raw host paths**: helper receives an open `FileHandle` only; never returns directory paths, usernames, or control characters (`LogRedactor.sanitize`).

## 2. Helper Entitlements Contract (`packaging/macos/DecoderService.entitlements`)
MUST contain **strictly**:
- `com.apple.security.app-sandbox`: `true`

MUST **NOT** contain:
- `com.apple.security.inherit`
- `com.apple.security.files.user-selected.read-only` or `read-write`
- `com.apple.security.files.bookmarks.app-scope`
- `com.apple.security.network.client` or `network.server`

## 3. Connection, Timeout & Recovery Contract (`IsolatedDecoderClient`)
1. **Normal browsing**: Reuse single healthy `NSXPCConnection` to `com.ezenitac.imageviewer.DecoderService`.
2. **Per-request timeout**: `15.0 s` default (`ContinuousClock` / cancellable `Task`); image switch cancels immediately.
3. **Crash / interruption / timeout / malformed reply**:
   - Immediately call `connection.invalidate()`.
   - Record `failedFileKey` so the **same file** receives **`0` automatic retries**.
   - Emit redacted localized diagnostic (`ko` / `en`).
   - On next user selection of a **different** image, respawn a fresh `NSXPCConnection`.
4. **No silent in-process fallback**: Production builds MUST NOT bypass the isolated helper into unrestricted in-process `ImageIO` parsing (`FR-007`).

## 4. `IOSurface` Kernel Validation Contract (`IOSurfaceValidator`)
Every received `xpc_object_t` MUST pass `IOSurfaceLookupFromXPCObject` + `IOSurfaceValidator.validate(...)` before constructing any `MTLTexture` (see `data-model.md` §5).
