import Foundation

/// Bounds enforced on both sides of `FileReaderService.xpc` (`027` R3, `T059`).
public enum FileReaderLimits {
    /// Maximum encoded reply payload accepted from the reader service (16 MB covers 10,000 entries comfortably).
    public static let maxReplyBytes = 16 * 1_024 * 1_024
    /// Maximum leading bytes returned for video magic/header inspection.
    public static let maxLeadingBytes = 64 * 1_024
    /// Maximum entries returned in one folder listing (matches existing `DirectoryEnumerator` cap).
    public static let maxEntries = DirectoryEnumerator.defaultMaxEntries
    /// Maximum recursion depth for recursive folder listings.
    public static let maxRecursiveDepth = DirectoryEnumerator.defaultMaxRecursiveDepth
}

/// Safe, path-free error codes returned by `DiskReading` and `FileReaderService.xpc` (`027` R3, CWE-532).
public enum DiskReadingError: Int, Error, Codable, Equatable, Sendable, CustomDebugStringConvertible {
    case bookmarkUnresolvable = 1
    case pathEscapeRejected = 2
    case symlinkRejected = 3
    case unsupportedFormat = 4
    case notFound = 5
    case accessDenied = 6
    case readFailed = 7
    case invalidReply = 8
    case serviceUnavailable = 9

    public var debugDescription: String {
        switch self {
        case .bookmarkUnresolvable: return "bookmarkUnresolvable"
        case .pathEscapeRejected: return "pathEscapeRejected"
        case .symlinkRejected: return "symlinkRejected"
        case .unsupportedFormat: return "unsupportedFormat"
        case .notFound: return "notFound"
        case .accessDenied: return "accessDenied"
        case .readFailed: return "readFailed"
        case .invalidReply: return "invalidReply"
        case .serviceUnavailable: return "serviceUnavailable"
        }
    }
}

/// What kind of item a path points to (`027` `PlaceReading.kind`).
public enum DiskItemKind: String, Codable, Equatable, Sendable {
    case folder
    case archive
    case image
    case video
    case unsupported
}

/// Minimal state check result for a path (`027` `DiskReading.fileState`).
public enum DiskFileState: String, Codable, Equatable, Sendable {
    case available
    case notFound
    case unreadable
}

/// Serializable entry metadata returned over XPC without live `URL` security scopes.
public struct DiskReadingItem: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let kind: DiskItemKind
    public let fileSize: Int64
    public let modifiedAt: Date?
    public let tagRawValues: [String]
    public let archiveFormatRaw: String?

    public init(
        id: String,
        name: String,
        kind: DiskItemKind,
        fileSize: Int64,
        modifiedAt: Date?,
        tagRawValues: [String],
        archiveFormatRaw: String? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.fileSize = fileSize
        self.modifiedAt = modifiedAt
        self.tagRawValues = tagRawValues
        self.archiveFormatRaw = archiveFormatRaw
    }
}

/// Serializable reply for folder listing (`027` `PlaceReading`).
public struct DiskReadingListingReply: Codable, Equatable, Sendable {
    public let canonicalPath: String
    public let canonicalRoot: String
    public let isWritable: Bool
    public let entries: [DiskReadingItem]
    public let cards: [DiskReadingItem]

    public init(
        canonicalPath: String,
        canonicalRoot: String,
        isWritable: Bool,
        entries: [DiskReadingItem],
        cards: [DiskReadingItem]
    ) {
        self.canonicalPath = canonicalPath
        self.canonicalRoot = canonicalRoot
        self.isWritable = isWritable
        self.entries = entries
        self.cards = cards
    }
}

/// Serializable snapshot of an open file (`027` `OpenedFile.snapshot`).
public struct DiskFileSnapshot: Codable, Equatable, Sendable {
    public let size: Int64
    public let device: UInt64
    public let inode: UInt64
    public let modifiedSeconds: Int
    public let modifiedNanoseconds: Int

    public init(size: Int64, device: UInt64, inode: UInt64, modifiedSeconds: Int, modifiedNanoseconds: Int) {
        self.size = size
        self.device = device
        self.inode = inode
        self.modifiedSeconds = modifiedSeconds
        self.modifiedNanoseconds = modifiedNanoseconds
    }

    public init?(of handle: FileHandle) {
        var status = stat()
        guard fstat(handle.fileDescriptor, &status) == 0 else { return nil }
        self.init(status)
    }

    public init?(of url: URL) {
        var status = stat()
        guard lstat(url.path, &status) == 0 else { return nil }
        self.init(status)
    }

    private init(_ status: stat) {
        self.size = Int64(status.st_size)
        self.device = UInt64(status.st_dev)
        self.inode = UInt64(status.st_ino)
        self.modifiedSeconds = status.st_mtimespec.tv_sec
        self.modifiedNanoseconds = status.st_mtimespec.tv_nsec
    }
}

/// Validates and serializes XPC replies, rejecting oversized or malformed payloads fail-closed.
public enum FileReaderReplyCodec {
    public static func encode<T: Encodable>(_ value: T) throws(DiskReadingError) -> Data {
        guard let data = try? JSONEncoder().encode(value),
              data.count <= FileReaderLimits.maxReplyBytes else {
            throw .invalidReply
        }
        return data
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws(DiskReadingError) -> T {
        guard data.count <= FileReaderLimits.maxReplyBytes,
              let value = try? JSONDecoder().decode(type, from: data) else {
            throw .invalidReply
        }
        return value
    }
}

/// Read-only XPC protocol between `ImageViewerMacApp` and `FileReaderService.xpc` (`027` R3, T059).
/// Contains zero write, move, delete, image-parsing, or Vision operations.
@objc public protocol ImageViewerFileReaderXPCProtocol: NSObjectProtocol {
    func itemKind(
        bookmark: Data,
        targetPath: String,
        reply: @escaping (String?, String?, String?, NSNumber?) -> Void
    )

    func listFolder(
        bookmark: Data,
        targetPath: String,
        recursive: Bool,
        sortModeRaw: String,
        reply: @escaping (Data?, NSNumber?) -> Void
    )

    func openFile(
        bookmark: Data,
        targetPath: String,
        reply: @escaping (FileHandle?, Data?, NSNumber?, NSNumber?) -> Void
    )

    func releaseFileCopy(copyID: UInt64, reply: @escaping () -> Void)

    func fileState(
        bookmark: Data,
        targetPath: String,
        reply: @escaping (String?, NSNumber?) -> Void
    )

    func readLeadingBytes(
        bookmark: Data,
        targetPath: String,
        maxBytes: Int,
        reply: @escaping (Data?, NSNumber?) -> Void
    )

    func folderSize(
        bookmark: Data,
        targetPath: String,
        reply: @escaping (NSNumber?, NSNumber?) -> Void
    )

    func endAccess(accessID: UInt64, reply: @escaping () -> Void)
}
