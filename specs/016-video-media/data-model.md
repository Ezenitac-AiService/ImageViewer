# Data Model: Native Video Thumbnails & Playback (`016-video-media`)

## Entities (`ImageViewerCore`)

### `MediaKind` (`String, Codable, Equatable, Sendable`)
- `.image` (default for backward compatibility, `W3`)
- `.video`

### `VideoFormat` (`String, CaseIterable, Codable, Sendable`)
- `mp4 = "public.mpeg-4"` (extensions: `["mp4"]`)
- `mov = "com.apple.quicktime-movie"` (extensions: `["mov"]`)
- `m4v = "com.apple.m4v-video"` (extensions: `["m4v"]`)

### `VideoMagicByteSniffer` (`Sendable`)
- `static let allowedVideoBrands: Set<String> = ["isom", "iso2", "iso6", "mp41", "mp42", "mmp4", "avc1", "qt  ", "M4V ", "M4VH", "M4VP", "3gp4", "3gp5"]`
- `static func detect(leadingBytes data: Data) throws -> VideoFormat`
  - Rejects scriptable/document payloads first (`ViewerError.spoofedOrScriptablePayload`).
  - Verifies `ftyp` at offset `4..<8` and checks major brand at offset `8..<12` against `allowedVideoBrands`.
  - Fails closed (`ViewerError.unsupportedFormat`) on truncated, image-only (`heic`/`avif`), or unknown headers.

### `ImageEntry` Extension (`W3`)
- Add `public let mediaKind: MediaKind` (default `.image` so all existing `007`–`015` callers and tests remain unchanged).

### `AppSettings` Fields (`schemaVersion = 1`, backward-compatible defaults `Q2: A`)
- `videoAutoplayEnabled: Bool` (default `true`, legacy JSON fallback `true`)
- `videoMutedByDefault: Bool` (default `true`, legacy JSON fallback `true`)
- `videoLoopEnabled: Bool` (default `true`, legacy JSON fallback `true`)
