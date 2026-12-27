import Foundation

/// Which picture of a file is read (`019` contract C7).
public enum RecognitionSource: Equatable, Sendable {
    /// A frame of an image file.
    case frame(Int)
    /// A frame of an image inside an archive (`021`).
    case archiveEntry(ArchiveEntryDescriptor, password: Data?, frameIndex: Int)
}

/// Why there is no result. The texts for the user are in the app, and none of these carries content of the image
/// (FR-020).
public enum RecognitionError: Error, Equatable, Sendable {
    /// The file is not the one that was displayed any more.
    case imageChanged
    case timedOut
    case failed
}

/// The size, device/inode identity, and modification time of a file, to notice that it is not the displayed one any more.
public struct FileSnapshot: Equatable, Sendable {
    public let size: Int64
    public let device: UInt64
    public let inode: UInt64
    private let seconds: Int
    private let nanoseconds: Int

    public init?(of handle: FileHandle) {
        var status = stat()
        guard fstat(handle.fileDescriptor, &status) == 0 else { return nil }
        self.init(status)
    }

    /// The file that is at this place now, without following a trailing symlink.
    public init?(of url: URL) {
        var status = stat()
        guard lstat(url.path, &status) == 0 else { return nil }
        self.init(status)
    }

    private init(_ status: stat) {
        size = Int64(status.st_size)
        device = UInt64(status.st_dev)
        inode = UInt64(status.st_ino)
        seconds = status.st_mtimespec.tv_sec
        nanoseconds = status.st_mtimespec.tv_nsec
    }
}

/// The reply of the helper to a text recognition. The app trusts none of it before `init(data:)` has checked it.
public struct RecognitionReply: Codable, Equatable, Sendable {
    /// More than the largest text that the limits of `RecognizedText` allow, with a box for each character.
    public static let maxBytes = 32 * 1_024 * 1_024

    public let generationID: UInt64
    public let text: RecognizedText

    public init(generationID: UInt64, text: RecognizedText) {
        self.generationID = generationID
        self.text = text
    }

    public func encoded() throws -> Data { try JSONEncoder().encode(self) }

    /// `nil` when the data is too large, broken, or against a rule of `RecognizedText`.
    public init?(data: Data) {
        guard data.count <= Self.maxBytes, let reply = try? JSONDecoder().decode(Self.self, from: data), reply.text.isValid else { return nil }
        self = reply
    }
}

/// The reply of the helper to reading QR codes. As for text, the app checks it as a whole.
public struct RecognizedCodesReply: Codable, Equatable, Sendable {
    public static let maxBytes = 4 * 1_024 * 1_024

    public let generationID: UInt64
    public let codes: [RecognizedCode]
    /// Codes that were found but whose content is not text. Nothing else is known about them.
    public let unreadableCount: Int

    public init(generationID: UInt64, codes: [RecognizedCode], unreadableCount: Int = 0) {
        self.generationID = generationID
        self.codes = codes
        self.unreadableCount = unreadableCount
    }

    public func encoded() throws -> Data { try JSONEncoder().encode(self) }

    /// At most `RecognizedCode.maxCodes` codes, the ones without text included.
    public var isValid: Bool {
        codes.count <= RecognizedCode.maxCodes && (0...(RecognizedCode.maxCodes - codes.count)).contains(unreadableCount) && codes.allSatisfy(\.isValid)
    }

    public init?(data: Data) {
        guard data.count <= Self.maxBytes, let reply = try? JSONDecoder().decode(Self.self, from: data), reply.isValid else { return nil }
        self = reply
    }
}
