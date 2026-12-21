import Foundation

/// Concrete leaf raster/sequence formats allowed by milestone 1 (`ImageIO` core).
/// Abstract UTIs (such as `public.image`) and scriptable/document formats are never included.
public enum ImageFormat: String, CaseIterable, Codable, Sendable {
    case jpeg = "public.jpeg"
    case png = "public.png"
    case gif = "com.compuserve.gif"
    case bmp = "com.microsoft.bmp"
    case tiff = "public.tiff"
    case webp = "org.webmproject.webp"
    case ico = "com.microsoft.ico"
    case heic = "public.heic"
    case heics = "public.heics"
    case avif = "public.avif"
}

/// Capability delivery tier per Constitution v4.1.0.
public enum CapabilityTier: String, Codable, Sendable {
    case core
    case extended
    case unavailable
}

/// Safe domain error set mapping to localized ko/en strings and redacted logs.
public enum ViewerError: Error, Equatable, Sendable {
    case unsupportedFormat
    case spoofedOrScriptablePayload
    case fileTooLarge
    case pixelLimitExceeded
    case arithmeticOverflow
    case symlinkRejected
    case pathEscapeRejected
    case decodeFailed
    case sandboxAccessDenied
    case bookmarkInvalidated
    case settingsCorruptedOrOversized
}

/// Supported UI locale preferences.
public enum AppLocale: String, CaseIterable, Codable, Sendable {
    case system
    case ko
    case en
}

/// Validated metadata returned before full-resolution image decoding.
public struct ImageMetadata: Equatable, Sendable {
    public let format: ImageFormat
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let frameCount: Int
    public let fileSizeBytes: Int64

    public init(format: ImageFormat, pixelWidth: Int, pixelHeight: Int, frameCount: Int, fileSizeBytes: Int64) {
        self.format = format
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.frameCount = frameCount
        self.fileSizeBytes = fileSizeBytes
    }
}

/// Metadata and pixel dimensions for a single decoded frame.
public struct DecodedImageFrame: Equatable, Sendable {
    public let generation: UInt64
    public let frameIndex: Int
    public let frameCount: Int
    public let durationSeconds: Double
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let estimatedBytes: Int64
    public let orientationApplied: Bool

    public init(
        generation: UInt64,
        frameIndex: Int,
        frameCount: Int,
        durationSeconds: Double,
        pixelWidth: Int,
        pixelHeight: Int,
        estimatedBytes: Int64,
        orientationApplied: Bool
    ) {
        self.generation = generation
        self.frameIndex = frameIndex
        self.frameCount = frameCount
        self.durationSeconds = durationSeconds
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.estimatedBytes = estimatedBytes
        self.orientationApplied = orientationApplied
    }
}
