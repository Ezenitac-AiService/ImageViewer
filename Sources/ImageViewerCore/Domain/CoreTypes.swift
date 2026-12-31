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
    case jxl = "public.jpeg-xl"
    case exr = "com.ilm.openexr-image"
    case psd = "com.adobe.photoshop-image"
    case dds = "com.microsoft.dds"
    case hdr = "public.radiance"
}

/// Active display color/EDR capability snapshot (`029`, reusable by `022-webm-hardware-playback`).
public struct DisplayCapabilitySnapshot: Equatable, Sendable {
    public let screenID: UInt32?
    public let maxEDRHeadroom: Double
    public let supportsHDR: Bool
    public let colorSpaceName: String?

    public init(
        screenID: UInt32? = nil,
        maxEDRHeadroom: Double = 1.0,
        colorSpaceName: String? = nil
    ) {
        self.screenID = screenID
        let clampedEDR = maxEDRHeadroom.isFinite ? max(1.0, maxEDRHeadroom) : 1.0
        self.maxEDRHeadroom = clampedEDR
        self.supportsHDR = clampedEDR > 1.0
        self.colorSpaceName = colorSpaceName.map { LogRedactor.sanitize($0) }
    }

    public static let sdrDefault = DisplayCapabilitySnapshot(screenID: nil, maxEDRHeadroom: 1.0, colorSpaceName: nil)
}

/// Pure HDR / Extended Dynamic Range (EDR) activation policy (`014` H1, `029` FR-001/FR-003).
public enum HDRDisplayPolicy {
    public static func shouldEnableEDR(
        userEnabled: Bool,
        screenMaxEDR: Double,
        isFloatSurface: Bool,
        dynamicRange: DynamicRangeKind
    ) -> Bool {
        userEnabled && screenMaxEDR.isFinite && screenMaxEDR > 1.0 && isFloatSurface && dynamicRange.isHDR
    }
}

/// Capability delivery tier per Constitution v4.1.0.
public enum CapabilityTier: String, Codable, Sendable {
    case core
    case extended
    case unavailable
}

/// Safe domain error set mapping to localized ko/en strings and redacted logs.
public enum ViewerError: Int, Error, Codable, Equatable, Sendable {
    case unsupportedFormat = 1
    case spoofedOrScriptablePayload = 2
    case fileTooLarge = 3
    case pixelLimitExceeded = 4
    case arithmeticOverflow = 5
    case symlinkRejected = 6
    case pathEscapeRejected = 7
    case decodeFailed = 8
    case sandboxAccessDenied = 9
    case bookmarkInvalidated = 10
    case settingsCorruptedOrOversized = 11
    case helperCrashed = 12
    case helperTimedOut = 13
    case helperUnavailable = 14
    case fileReadFailed = 15
    case unsupportedCodec = 16
}

/// Supported UI locale preferences.
public enum AppLocale: String, CaseIterable, Codable, Sendable {
    case system
    case ko
    case en
}

/// EXIF orientation tags (1...8) with safe `.up` fallback for malformed values.
public enum ExifOrientation: Int, CaseIterable, Codable, Sendable {
    case up = 1
    case upMirrored = 2
    case down = 3
    case downMirrored = 4
    case leftMirrored = 5
    case right = 6
    case rightMirrored = 7
    case left = 8

    public static func from(rawTag: Int?) -> ExifOrientation {
        guard let rawTag, let orientation = ExifOrientation(rawValue: rawTag) else {
            return .up
        }
        return orientation
    }
}

/// Viewport fitting modes.
public enum FitMode: String, Codable, Sendable {
    case fitToWindow
    case actualSize
    case manual
}

/// Validated metadata returned before full-resolution image decoding.
public struct ImageMetadata: Equatable, Sendable {
    public let format: ImageFormat
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let frameCount: Int
    public let fileSizeBytes: Int64
    public let exifOrientation: ExifOrientation

    public init(
        format: ImageFormat,
        pixelWidth: Int,
        pixelHeight: Int,
        frameCount: Int,
        fileSizeBytes: Int64,
        exifOrientation: ExifOrientation = .up
    ) {
        self.format = format
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.frameCount = frameCount
        self.fileSizeBytes = fileSizeBytes
        self.exifOrientation = exifOrientation
    }
}
