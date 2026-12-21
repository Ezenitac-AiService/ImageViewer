# Platform & Boundary Contracts: macOS-Native ImageViewer

**Feature**: `007-macos-native-refactor` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

All external OS boundaries sit behind narrow, domain-owned Swift protocols (`Sendable`) so core logic stays 100% testable without UI or mock frameworks (Constitution Principle IV).

## 1. Domain-Owned OS Boundary Protocols

```swift
/// Inspects and safely decodes validated raster/animated inputs.
public protocol ImageDecoding: Sendable {
    func inspectMetadata(url: URL, limits: ResourceLimits) throws -> ImageMetadata
    func decodeFrame(url: URL, index: Int, maxPixelSize: Int?, limits: ResourceLimits) throws -> DecodedImageFrame
}

/// Manages macOS App Sandbox Security-Scoped Bookmarks for parent folders.
public protocol FolderBookmarkStoring: Sendable {
    func createBookmark(for folderURL: URL) throws -> Data
    func resolveBookmark(_ data: Data) throws -> ResolvedFolderBookmark
}

/// Enumerates regular non-symlink image files inside a root directory.
public protocol DirectoryEnumerating: Sendable {
    func enumerateImages(in rootURL: URL) throws -> [ImageEntry]
}

/// Persists validated AppSettings atomically with 64 KB cap and symlink rejection.
public protocol SettingsPersisting: Sendable {
    func load() -> SettingsLoadResult
    func save(_ settings: AppSettings) throws
}

/// Presents native file/folder panels (macOS NSOpenPanel boundary).
@MainActor
public protocol FilePanelPresenting {
    func chooseImageOrFolder() -> URL?
    func chooseParentFolder(suggestedURL: URL?) -> URL?
}
```

## 2. Sandbox Entitlements Contract (`packaging/macos/ImageViewer.entitlements`)

Required keys:
- `com.apple.security.app-sandbox`: `true`
- `com.apple.security.files.user-selected.read-only`: `true`
- `com.apple.security.files.bookmarks.app-scope`: `true`

Explicitly **prohibited** keys in milestone 1:
- `com.apple.security.files.user-selected.read-write`
- `com.apple.security.network.client`
- `com.apple.security.network.server`
- `com.apple.security.cs.disable-library-validation`
- `com.apple.security.cs.allow-jit`

## 3. Process Startup Allowlist Contract

1. Earliest entry point (app `init` / test-bundle bootstrap) calls `CGImageSourceSetAllowableTypes(_:)` **exactly once** with the 10 concrete leaf UTIs defined in `data-model.md`.
2. Abstract UTIs (`public.image`) and vector/document UTIs (`public.svg-image`, `com.adobe.pdf`, `com.adobe.encapsulated-postscript`, `com.adobe.postscript`, `public.html`) are strictly excluded.
3. Non-`noErr` status fails closed with diagnostic logging (redacted) and prevents untrusted decoding.

## 4. Launch Services Contract (Packaging & CI Verification)

- **Bundle ID**: `com.ezenitac.imageviewer`
- **Minimum OS**: `LSMinimumSystemVersion = 15.0`
- **Architecture**: `arm64` only (`lipo -archs` MUST equal `arm64`)
- **CI Launch Verification**: Invoked via **`open -a <path>/ImageViewer.app <fixture>`** (Launch Services path, never raw POSIX path argument under App Sandbox).
- **Expected Record**: JSON output recording OS version, arch, entitlements check result, window appeared, reference fixture rendered, clean exit status, and signing mode (`developer-id` vs `ad-hoc`).

## 5. Localization Contract

- Plain `.lproj/Localizable.strings` for `ko.lproj` and `en.lproj` (zero third-party compiler tools).
- Every user-visible UI label, menu command, accessibility label, and `ViewerError` message MUST have synchronized `ko` and `en` keys.
- CI checks key parity between `ko.lproj/Localizable.strings` and `en.lproj/Localizable.strings`.
