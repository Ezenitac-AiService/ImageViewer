# Data Model: Read-Only Archive Viewer (`012-archive-viewer`)

## 1. `NaturalSortMode` (`ImageViewerCore/Domain/NaturalFilenameComparator.swift`)

```swift
public enum NaturalSortMode: String, Codable, CaseIterable, Equatable, Sendable {
    case windowsCompatible // default
    case finderStandard
}
```
- Persisted in `AppSettings.naturalSortMode` (`schemaVersion = 1`; legacy JSON / unknown string defaults to `.windowsCompatible`).

## 2. `ArchiveEntryDescriptor` (`ImageViewerCore/Domain/ArchiveModels.swift`)

```swift
public struct ArchiveEntryDescriptor: Codable, Identifiable, Equatable, Sendable {
    public let id: String                 // sanitized NFC relative path (e.g. "vol1/001.jpg")
    public let displayName: String        // sanitized basename only for UI/logs
    public let localHeaderOffset: UInt64
    public let compressedSize: UInt64
    public let uncompressedSize: UInt64
    public let compressionMethod: UInt16  // 0 = STORE, 8 = DEFLATE, 99 = WinZip AES
    public let generalPurposeFlags: UInt16
    public let crc32: UInt32
    public let aesStrength: UInt8?        // 1=128, 2=192, 3=256 (nil if non-AES)
    public let aesActualMethod: UInt16?   // 0 or 8 when method == 99
    public let aesVersion: UInt16?        // 1 = AE-1, 2 = AE-2
    public let isEncrypted: Bool
}
```
- Hard limit: `<= 10,000` returned entries per archive.
- `Zip Slip` (`..`, leading `/`, `\`), symlinks (Unix mode `0o120000`), `__MACOSX/`, and `._*` skipped during indexing.

## 3. `ArchiveIndexResult` (`ImageViewerCore/Domain/ArchiveModels.swift`)

```swift
public struct ArchiveIndexResult: Codable, Equatable, Sendable {
    public let entries: [ArchiveEntryDescriptor]
    public let hasEncryptedEntries: Bool
}
```

## 4. `ArchiveError` (`ImageViewerCore/Domain/ArchiveModels.swift`)

- `.corruptArchive`, `.passwordRequired`, `.wrongPassword`, `.unsupportedEncryption`, `.zipBombExceeded`, `.tooManyEntries`, `.emptyArchive`, `.entryReadFailed`.

## 5. `AccessMode` Extension (`ImageViewerCore/Session/ViewerSession.swift`)

```swift
public enum AccessMode: Equatable, Sendable {
    case singleFile(url: URL)
    case folder(rootURL: URL, bookmarkState: BookmarkState)
    case archive(archiveURL: URL, entryCount: Int)
}
```
- `canNavigateSiblings` returns `true` for `.archive` when `entries.count > 1`.
- Trash deletion (`011` `FR-007`) is disabled when `accessMode` is `.archive`.

## 6. `ImageEntry` Extension

- Optional `archiveDescriptor: ArchiveEntryDescriptor?` (default `nil` for folder/single-file entries).
