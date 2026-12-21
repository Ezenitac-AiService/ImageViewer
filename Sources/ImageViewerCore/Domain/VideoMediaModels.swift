import Foundation

/// Distinguishes still/animated image entries from native video entries (`016-video-media`, `W3`).
public enum MediaKind: String, Codable, Equatable, Sendable {
    case image
    case video
}

/// Zero-dependency Apple native video container UTIs (`016`, `Q1: A`).
public enum VideoFormat: String, CaseIterable, Codable, Sendable {
    case mp4 = "public.mpeg-4"
    case mov = "com.apple.quicktime-movie"
    case m4v = "com.apple.m4v-video"
}

/// Validates leading ISO BMFF / QuickTime `ftyp` magic bytes strictly for video containers (`V3`).
/// Rejects disguised scriptable payloads first and excludes image-only `ftyp` brands (`heic`/`avif`).
public enum VideoMagicByteSniffer {
    public static let sniffLength = 64

    public static let allowedVideoBrands: Set<String> = [
        "isom", "iso2", "iso6", "mp41", "mp42", "mmp4", "avc1",
        "qt  ",
        "M4V ", "M4VH", "M4VP",
        "3gp4", "3gp5",
    ]

    public static func detect(url: URL) throws -> VideoFormat {
        guard url.isFileURL else {
            throw ViewerError.unsupportedFormat
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: sniffLength) ?? Data()
        return try detect(leadingBytes: data)
    }

    public static func detect(leadingBytes data: Data) throws -> VideoFormat {
        guard !data.isEmpty else {
            throw ViewerError.unsupportedFormat
        }
        let bytes = [UInt8](data)

        // Reject scriptable/document payloads first (fail closed).
        let textPrefix = String(bytes: bytes.prefix(64), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        if textPrefix.hasPrefix("<svg")
            || textPrefix.hasPrefix("<?xml")
            || textPrefix.hasPrefix("%pdf-")
            || textPrefix.hasPrefix("%!ps")
            || textPrefix.hasPrefix("<!doctype html")
            || textPrefix.hasPrefix("<html")
            || textPrefix.hasPrefix("push graphic-context")
            || textPrefix.contains("<svg")
        {
            throw ViewerError.spoofedOrScriptablePayload
        }

        // ISO BMFF / QuickTime: ....ftyp<brand>
        guard bytes.count >= 12,
              String(bytes: bytes[4..<8], encoding: .ascii) == "ftyp",
              let brand = String(bytes: bytes[8..<12], encoding: .ascii),
              allowedVideoBrands.contains(brand) else {
            throw ViewerError.unsupportedFormat
        }

        switch brand {
        case "qt  ":
            return .mov
        case "M4V ", "M4VH", "M4VP":
            return .m4v
        default:
            return .mp4
        }
    }
}
