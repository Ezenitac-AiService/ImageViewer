# Contracts: Read-Only Archive Viewer (`012-archive-viewer`)

## 1. XPC Protocol Additions (`ImageViewerCore/IPC/DecoderXPCProtocol.swift`)

All archive parsing, decompression, decryption, and image decoding run inside standalone-sandboxed `DecoderService.xpc` (`Q3: A`):

1. `indexArchive(generationID:fileHandle:maxEntries:sortModeRaw:reply:)`
   - Reply: `(Data?, NSNumber?)` (`ArchiveIndexResult` JSON or `ViewerError` raw code).
   - Reads only EOCD + Central Directory (`Q7: A`), enforces `maxEntries <= 10,000`, filters allowed raster extensions, rejects `Zip Slip`/symlinks/`__MACOSX/`/`._*`, sorts via `NaturalFilenameComparator`.
2. `decodeArchiveEntry(generationID:fileHandle:descriptorData:passwordData:maxPixelCount:maxOutputBytes:reply:)`
   - Reply: `(IOSurface?, Data?, NSNumber?)` (`IOSurface.self` registered via `NSSecureCoding` allowlist).
   - Validates `localHeaderOffset` → `0x04034b50` LFH signature → skips `LFH.fileNameLength + LFH.extraFieldLength` (`Z1`) → decrypts if encrypted (`ZipCrypto` or WinZip `AES` `AE-2` Encrypt-then-Authenticate `C1`, password `<= 1024` UTF-8 bytes `A2`) → streams raw DEFLATE in `64 KB` chunks checking `totalOutputBytes <= min(100 MB, max(compressedBytes * 100, 1 MB))` (`C2`, `C3`) → `MagicByteSniffer` → `ImageIO` → `64`-byte aligned `IOSurface`.
3. `decodeArchiveThumbnail(generationID:fileHandle:descriptorData:passwordData:maxPixelSize:maxOutputBytes:reply:)`
   - Same isolated pipeline with `maxPixelSize: 160 px`, routed over `ThumbnailCoordinator`'s separate connection.

## 2. Password Hygiene Contract (`FR-010`, `A2`)

- Stored strictly in `MacViewerModel.activeArchivePassword: Data?` (cleared immediately on `openSingleFile`, `openFolder`, `openArchive`, or cancel).
- Never logged, never persisted to `settings.json`, capped at `1024` UTF-8 bytes.
- Temporary derived key buffers inside `DecoderService.xpc` are zeroed in `defer`.

## 3. Trash Boundary Contract (`FR-007`, `Z3`)

- When `session.accessMode` is `.archive`: menu item `Move to Trash` is `.disabled(true)` and `MacViewerModel.requestMoveToTrash()` returns immediately.
