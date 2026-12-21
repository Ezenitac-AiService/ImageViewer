# Data Model: Native Apple Silicon ImageViewer

**Feature**: `007-macos-native-refactor` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

All core domain types are immutable `Sendable` Swift value types living inside the platform-independent `ImageViewerCore` module so they can be shared cleanly between `macOS` and future `iOS` targets.

## 1. Platform & Capability Entities

### `ImageFormat` (enum, `String`, `CaseIterable`, `Sendable`)
Concrete leaf raster/sequence formats allowed by milestone 1 (`ImageIO` core):
- `jpeg` (`public.jpeg`)
- `png` (`public.png`) — includes APNG
- `gif` (`com.compuserve.gif`)
- `bmp` (`com.microsoft.bmp`)
- `tiff` (`public.tiff`)
- `webp` (`org.webmproject.webp`)
- `ico` (`com.microsoft.ico`)
- `heic` (`public.heic`)
- `heics` (`public.heics`) — animated HEIF sequence (must be distinguished from static `heic`)
- `avif` (`public.avif`)

**Validation Rule**: Never include abstract UTIs (`public.image`) or scriptable/document formats (`public.svg-image`, `com.adobe.pdf`, `com.adobe.encapsulated-postscript`, `com.adobe.postscript`, `public.html`, MVG). Leading magic bytes MUST match the concrete `ImageFormat` before decoding.

### `CapabilityTier` (enum, `Sendable`)
- `core`: Verified end-to-end on all shipped top-priority targets.
- `extended`: Verified individually with real fixtures + hostile tests + docs.
- `unavailable`: Deferred; unreachable and unadvertised in shipped UI.

## 2. Resource & Security Limits

### `ResourceLimits` (struct, `Codable`, `Equatable`, `Sendable`)
| Field | Type | Default | Valid Range / Rule |
|-------|------|---------|--------------------|
| `maxPixelCount` | `Int64` | `150_000_000` (150 MP) | Clamped to `10_000_000...1_000_000_000` (`10–1000 MP`) |
| `maxCompressedFileBytes` | `Int64` | `536_870_912` (512 MB) | Hard ceiling enforced prior to `CGImageSource` |
| `maxAnimationStreamBytes` | `Int64` | `536_870_912` (512 MB) | Sliding-window cache + frame budget |
| `maxDecodedCacheEntries` | `Int` | `8` | Clamped to `1...8` LRU entries |
| `maxSettingsFileBytes` | `Int` | `65_536` (64 KB) | Rejected & recovered to defaults if exceeded |
| `defaultMinFrameDelaySeconds` | `Double` | `0.1` | Safe fallback when `ImageIO` returns missing/zero duration |

All dimension/stride/byte calculations MUST use overflow-safe arithmetic (`multipliedReportingOverflow`, `addingReportingOverflow`).

## 3. Viewer Session & Navigation

### `AccessMode` (enum, `Equatable`, `Sendable`)
- `singleFile(url: URL)`: Launched from Finder/Dock with single-file sandbox scope; sibling navigation disabled until parent folder is granted.
- `folder(rootURL: URL, bookmarkState: BookmarkState)`: Full sibling browsing inside the granted folder.

### `BookmarkState` (enum, `Equatable`, `Sendable`)
- `none`
- `active`
- `staleNeedsRefresh`
- `invalidRequiresReselection` (covers revoked access and ad-hoc rebuild CDHash changes)

### `ViewerSession` (struct, `Equatable`, `Sendable`)
- `accessMode: AccessMode`
- `entries: [ImageEntry]` (canonicalized non-symlink regular files sorted deterministically)
- `currentIndex: Int?`
- `generation: UInt64` (monotonically increasing cancellation token preventing stale decode overwrites)
- `zoomScale: Double` (default `1.0`, finite, clamped to `0.1...32.0`)
- `panOffset: CGPoint` (default `.zero`, finite, clamped to `|x|, |y| <= 100_000` domain ceiling and viewport bounds in UI layer)
- `slideshowIntervalSeconds: Double` (default `3.0`, finite, clamped to `0.5...60.0`)
- `isSlideshowActive: Bool`
- `localePreference: AppLocale` (`system`, `ko`, `en`)

### `ImageEntry` (struct, `Identifiable`, `Equatable`, `Sendable`)
- `id: String` (canonical relative filename/key; never exposes raw host path in diagnostics)
- `url: URL`
- `detectedFormat: ImageFormat?`
- `fileSizeBytes: Int64`

### `DecodedImageFrame` (struct, `@unchecked` avoided — wraps immutable `CGImage` metadata cleanly via `Sendable` wrapper or isolated actor ownership)
- `generation: UInt64`
- `frameIndex: Int`
- `frameCount: Int`
- `durationSeconds: Double` (clamped with safe floor `>= 0.01s`, missing/zero → `0.1s`)
- `pixelWidth: Int`, `pixelHeight: Int`
- `estimatedBytes: Int64` (checked overflow-safe calculation)
- `orientationApplied: Bool`

## 4. Persisted Settings (`settings.json`)

Stored at `<SandboxContainer>/Library/Application Support/ImageViewer/settings.json` (atomic write, reject symlink, reject `> 64 KB`, zero secrets, zero migration from legacy Rust file).

### `AppSettings` (struct, `Codable`, `Equatable`, `Sendable`)
| Field | Type | Default | Constraints |
|-------|------|---------|-------------|
| `schemaVersion` | `Int` | `1` | Must equal `1`; unknown versions recover safely to defaults |
| `locale` | `AppLocale` | `.system` | Enum: `system`, `ko`, `en` |
| `maxPixelMegapixels` | `Int` | `150` | Clamped `10...1000` |
| `slideshowIntervalSeconds` | `Double` | `3.0` | Finite, clamped `0.5...60.0` |
| `lastFolderBookmarkData` | `Data?` | `nil` | Optional app-scoped Security-Scoped Bookmark; bounded size |

## 5. Safe Diagnostics

### `ViewerError` (enum, `Error`, `Equatable`, `Sendable`)
Every error maps to localized `ko`/`en` messages and a redacted log string (full host paths stripped, CR/LF control characters removed):
- `unsupportedFormat`
- `spoofedOrScriptablePayload`
- `fileTooLarge`
- `pixelLimitExceeded`
- `arithmeticOverflow`
- `symlinkRejected`
- `pathEscapeRejected`
- `decodeFailed`
- `sandboxAccessDenied`
- `bookmarkInvalidated`
- `settingsCorruptedOrOversized`

## 6. State Transitions

### Bookmark & Folder Access Lifecycle
```text
[Launch]
  ├── Single file via Open With / Drop ──► AccessMode.singleFile
  │        └── User grants parent folder ──► Create Bookmark ──► AccessMode.folder(active)
  ├── Saved Bookmark exists
  │        ├── Resolve OK & fresh ──► startAccessing ──► AccessMode.folder(active)
  │        ├── Resolve OK & stale ──► Re-mint & persist ──► AccessMode.folder(active)
  │        └── Resolve fails (revoked / ad-hoc CDHash change) ──► BookmarkState.invalidRequiresReselection
  └── Folder selected via NSOpenPanel ──► Create Bookmark ──► AccessMode.folder(active)
```

### Decode Request Lifecycle
```text
[Select Entry (gen = G)] ──► Cancel previous task
  ──► Validate magic bytes & file size cap
  ──► Inspect ImageIO properties (ShouldCache: false)
  ──► Overflow-safe pixel cap check
  ──► Decode on background queue inside autoreleasepool
  ──► Check session.generation == G
        ├── Match ──► Insert into bounded LRU cache & display on CALayer
        └── Stale ──► Discard immediately (no UI update)
```
