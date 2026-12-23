import Foundation
import ImageIO

/// EXIF camera fields for Show Info (`018` T072, FR-017, contract C9).
///
/// Parsed inside `DecoderService.xpc` from untrusted metadata. Text is stripped of control and
/// format characters and bounded; numbers outside a plausible range become `nil`. The app applies
/// the same rules again when it decodes the reply.
public struct CameraMetadata: Codable, Equatable, Sendable {
    public static let maxTextLength = 64

    public let make: String?
    public let model: String?
    public let lens: String?
    public let exposureSeconds: Double?
    public let aperture: Double?
    public let iso: Int?

    public init(make: String?, model: String?, lens: String?, exposureSeconds: Double?, aperture: Double?, iso: Int?) {
        self.make = Self.text(make)
        self.model = Self.text(model)
        self.lens = Self.text(lens)
        self.exposureSeconds = Self.number(exposureSeconds, max: 86_400)
        self.aperture = Self.number(aperture, max: 1_000)
        self.iso = iso.flatMap { (1...10_000_000).contains($0) ? $0 : nil }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            make: try c.decodeIfPresent(String.self, forKey: .make),
            model: try c.decodeIfPresent(String.self, forKey: .model),
            lens: try c.decodeIfPresent(String.self, forKey: .lens),
            exposureSeconds: try c.decodeIfPresent(Double.self, forKey: .exposureSeconds),
            aperture: try c.decodeIfPresent(Double.self, forKey: .aperture),
            iso: try c.decodeIfPresent(Int.self, forKey: .iso)
        )
    }

    public var isEmpty: Bool {
        make == nil && model == nil && lens == nil && exposureSeconds == nil && aperture == nil && iso == nil
    }

    /// `nil` when the image has no usable camera field.
    public static func parse(tiff: [CFString: Any]?, exif: [CFString: Any]?) -> CameraMetadata? {
        let isoValue = exif?[kCGImagePropertyExifISOSpeedRatings]
        let camera = CameraMetadata(
            make: tiff?[kCGImagePropertyTIFFMake] as? String,
            model: tiff?[kCGImagePropertyTIFFModel] as? String,
            lens: exif?[kCGImagePropertyExifLensModel] as? String,
            exposureSeconds: (exif?[kCGImagePropertyExifExposureTime] as? NSNumber)?.doubleValue,
            aperture: (exif?[kCGImagePropertyExifFNumber] as? NSNumber)?.doubleValue,
            iso: ((isoValue as? [NSNumber])?.first ?? isoValue as? NSNumber)?.intValue
        )
        return camera.isEmpty ? nil : camera
    }

    private static func text(_ raw: String?) -> String? {
        guard let raw else { return nil }
        // Bound the work first: a hostile file can carry a very long string.
        let scalars = raw.unicodeScalars.prefix(maxTextLength * 4).filter {
            switch $0.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return false
            default: return true
            }
        }
        let cleaned = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : String(cleaned.prefix(maxTextLength))
    }

    private static func number(_ raw: Double?, max: Double) -> Double? {
        guard let raw, raw.isFinite, raw > 0, raw <= max else { return nil }
        return raw
    }
}
