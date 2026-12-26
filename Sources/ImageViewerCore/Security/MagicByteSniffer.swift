import Foundation

/// Validates leading binary signatures prior to `ImageIO` parsing.
/// Explicitly rejects disguised scriptable and document payloads (SVG, MVG, PDF, EPS, PS, HTML).
public enum MagicByteSniffer {
    public static let sniffLength = 64

    public static func detect(url: URL) throws -> ImageFormat {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: sniffLength) ?? Data()
        return try detect(leadingBytes: data)
    }

    public static func detect(leadingBytes data: Data) throws -> ImageFormat {
        guard !data.isEmpty else {
            throw ViewerError.unsupportedFormat
        }
        let bytes = [UInt8](data)

        // Check scriptable/document payloads first (fail closed).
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

        // JPEG: FF D8 FF
        if bytes.count >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF {
            return .jpeg
        }
        // PNG / APNG: 89 50 4E 47 0D 0A 1A 0A
        if bytes.count >= 8 && Array(bytes[0..<8]) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] {
            return .png
        }
        // GIF: GIF87a / GIF89a
        if bytes.count >= 6 {
            let header = String(bytes: bytes[0..<6], encoding: .ascii)
            if header == "GIF87a" || header == "GIF89a" {
                return .gif
            }
        }
        // BMP: BM
        if bytes.count >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D {
            return .bmp
        }
        // TIFF: II*\0 or MM\0*
        if bytes.count >= 4 {
            let tiffHeader = Array(bytes[0..<4])
            if tiffHeader == [0x49, 0x49, 0x2A, 0x00] || tiffHeader == [0x4D, 0x4D, 0x00, 0x2A] {
                return .tiff
            }
        }
        // ICO: 00 00 01 00
        if bytes.count >= 4 && Array(bytes[0..<4]) == [0x00, 0x00, 0x01, 0x00] {
            return .ico
        }
        // WebP: RIFF<size>WEBP<VP8 |VP8L|VP8X> (RFC 9649, `021` FR-005).
        if bytes.count >= 12
            && String(bytes: bytes[0..<4], encoding: .ascii) == "RIFF"
            && String(bytes: bytes[8..<12], encoding: .ascii) == "WEBP"
        {
            guard bytes.count >= 16,
                  let chunk = String(bytes: bytes[12..<16], encoding: .ascii),
                  chunk == "VP8 " || chunk == "VP8L" || chunk == "VP8X" else {
                throw ViewerError.unsupportedFormat
            }
            return .webp
        }
        // ISO BMFF (HEIC / HEICS / AVIF): ....ftyp<brand>
        if bytes.count >= 12 && String(bytes: bytes[4..<8], encoding: .ascii) == "ftyp" {
            let brand = String(bytes: bytes[8..<12], encoding: .ascii) ?? ""
            switch brand {
            case "avif", "avis":
                return .avif
            case "msf1", "hevc", "hevx", "heis":
                return .heics
            case "heic", "heix", "mif1":
                return .heic
            default:
                break
            }
        }
        // JPEG XL container: 00 00 00 0C 4A 58 4C 20 0D 0A 87 0A
        if bytes.count >= 12 && Array(bytes[0..<12]) == [0x00, 0x00, 0x00, 0x0C, 0x4A, 0x58, 0x4C, 0x20, 0x0D, 0x0A, 0x87, 0x0A] {
            return .jxl
        }
        // JPEG XL codestream: FF 0A (`H2`: checked strictly AFTER scriptable/document rejection)
        if bytes.count >= 2 && bytes[0] == 0xFF && bytes[1] == 0x0A {
            return .jxl
        }
        // OpenEXR: 76 2F 31 01
        if bytes.count >= 4 && Array(bytes[0..<4]) == [0x76, 0x2F, 0x31, 0x01] {
            return .exr
        }
        // Adobe Photoshop PSD: 8BPS
        if bytes.count >= 4 && String(bytes: bytes[0..<4], encoding: .ascii) == "8BPS" {
            return .psd
        }
        // DirectDraw Surface DDS: "DDS "
        if bytes.count >= 4 && String(bytes: bytes[0..<4], encoding: .ascii) == "DDS " {
            return .dds
        }
        // Radiance HDR: case-sensitive "#?RADIANCE" or "#?RGBE" (`H3`)
        if bytes.count >= 6 {
            let asciiPrefix = String(bytes: bytes.prefix(10), encoding: .ascii) ?? ""
            if asciiPrefix.hasPrefix("#?RADIANCE") || asciiPrefix.hasPrefix("#?RGBE") {
                return .hdr
            }
        }

        throw ViewerError.unsupportedFormat
    }
}
