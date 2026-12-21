import Foundation

/// Read-only metadata descriptor for a single image entry inside a `.zip` / `.cbz` archive
/// (`012-archive-viewer`, `data-model.md` §2).
public struct ArchiveEntryDescriptor: Codable, Identifiable, Equatable, Sendable {
    public let id: String                 // sanitized NFC relative path
    public let displayName: String        // sanitized basename only for UI/logs
    public let localHeaderOffset: UInt64
    public let compressedSize: UInt64
    public let uncompressedSize: UInt64
    public let compressionMethod: UInt16  // 0 = STORE, 8 = DEFLATE, 99 = WinZip AES
    public let generalPurposeFlags: UInt16
    public let crc32: UInt32
    public let aesStrength: UInt8?        // 1 = 128, 2 = 192, 3 = 256
    public let aesActualMethod: UInt16?   // 0 or 8 when compressionMethod == 99
    public let aesVersion: UInt16?        // 1 = AE-1, 2 = AE-2
    public let isEncrypted: Bool

    public init(
        id: String,
        displayName: String,
        localHeaderOffset: UInt64,
        compressedSize: UInt64,
        uncompressedSize: UInt64,
        compressionMethod: UInt16,
        generalPurposeFlags: UInt16,
        crc32: UInt32,
        aesStrength: UInt8? = nil,
        aesActualMethod: UInt16? = nil,
        aesVersion: UInt16? = nil,
        isEncrypted: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.localHeaderOffset = localHeaderOffset
        self.compressedSize = compressedSize
        self.uncompressedSize = uncompressedSize
        self.compressionMethod = compressionMethod
        self.generalPurposeFlags = generalPurposeFlags
        self.crc32 = crc32
        self.aesStrength = aesStrength
        self.aesActualMethod = aesActualMethod
        self.aesVersion = aesVersion
        self.isEncrypted = isEncrypted
    }
}

/// Safe index payload returned by `DecoderService.xpc` (`data-model.md` §3).
public struct ArchiveIndexResult: Codable, Equatable, Sendable {
    public let entries: [ArchiveEntryDescriptor]
    public let hasEncryptedEntries: Bool

    public init(entries: [ArchiveEntryDescriptor], hasEncryptedEntries: Bool) {
        self.entries = entries
        self.hasEncryptedEntries = hasEncryptedEntries
    }
}

/// Categorized safe archive errors mapped to localized `ko`/`en` diagnostics (`data-model.md` §4).
public enum ArchiveError: Error, Equatable, Sendable {
    case corruptArchive
    case passwordRequired
    case wrongPassword
    case unsupportedEncryption
    case unsupportedCompression
    case zipBombExceeded
    case tooManyEntries
    case emptyArchive
    case entryReadFailed
}
