import CoreVideo
import Foundation

/// Dynamic-range classification of an image (`029-wide-color-gamut-pipeline`).
/// Keeps dynamic-range intent separate from pixel-buffer storage precision (`FR-001`, `FR-003`).
public enum DynamicRangeKind: String, Codable, Equatable, Sendable {
    case sdrStandard
    case sdrWideGamut
    case hdrGainMap
    case hdrLinearOrTransfer

    public var isHDR: Bool {
        switch self {
        case .sdrStandard, .sdrWideGamut: return false
        case .hdrGainMap, .hdrLinearOrTransfer: return true
        }
    }

    public var isWideGamut: Bool {
        switch self {
        case .sdrStandard: return false
        case .sdrWideGamut, .hdrGainMap, .hdrLinearOrTransfer: return true
        }
    }
}

/// Tracks whether the effective color profile came from the image or a fail-closed fallback (`029`).
public enum ColorProfileOrigin: String, Codable, Equatable, Sendable {
    case embedded
    case untaggedFallbackSRGB
    case invalidFallbackSRGB
    case convertedFromNonRGB
}

/// Bounded, sanitized color metadata produced inside `DecoderService.xpc` (`029`, `FR-008`, `FR-009`).
/// Custom `init(from:)` enforces all bounds/sanitization so hostile XPC payloads cannot bypass them.
public struct ColorProfileMetadata: Codable, Equatable, Sendable {
    public static let maxDisplayNameScalars = 128

    public let displayName: String
    public let origin: ColorProfileOrigin
    public let dynamicRange: DynamicRangeKind
    public let bitsPerComponent: Int
    public let isWideGamut: Bool
    public let contentHeadroom: Double?

    public init(
        displayName: String,
        origin: ColorProfileOrigin,
        dynamicRange: DynamicRangeKind,
        bitsPerComponent: Int,
        isWideGamut: Bool? = nil,
        contentHeadroom: Double? = nil
    ) {
        self.displayName = Self.sanitizeDisplayName(displayName)
        self.origin = origin
        self.dynamicRange = dynamicRange
        self.bitsPerComponent = max(1, min(32, bitsPerComponent))
        self.isWideGamut = isWideGamut ?? dynamicRange.isWideGamut
        if let headroom = contentHeadroom, headroom.isFinite, headroom > 1.0 {
            self.contentHeadroom = min(headroom, 64.0)
        } else {
            self.contentHeadroom = nil
        }
    }

    private enum CodingKeys: String, CodingKey {
        case displayName
        case origin
        case dynamicRange
        case bitsPerComponent
        case isWideGamut
        case contentHeadroom
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawName = try container.decode(String.self, forKey: .displayName)
        let origin = try container.decode(ColorProfileOrigin.self, forKey: .origin)
        let dynamicRange = try container.decode(DynamicRangeKind.self, forKey: .dynamicRange)
        let rawBPC = try container.decode(Int.self, forKey: .bitsPerComponent)
        let isWide = try container.decode(Bool.self, forKey: .isWideGamut)
        let rawHeadroom = try container.decodeIfPresent(Double.self, forKey: .contentHeadroom)
        self.init(
            displayName: rawName,
            origin: origin,
            dynamicRange: dynamicRange,
            bitsPerComponent: rawBPC,
            isWideGamut: isWide,
            contentHeadroom: rawHeadroom
        )
    }

    public static func sanitizeDisplayName(_ raw: String, fallback: String = "sRGB") -> String {
        let cleaned = LogRedactor.sanitize(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return fallback }
        if cleaned.unicodeScalars.count <= maxDisplayNameScalars {
            return cleaned
        }
        return String(String.UnicodeScalarView(cleaned.unicodeScalars.prefix(maxDisplayNameScalars)))
    }
}

/// Bounded color-space metadata transferred alongside an `IOSurface` (`FR-006`, `X3`).
public struct ColorSpacePayload: Codable, Equatable, Sendable {
    public static let maxICCBytes: Int = 1_048_576 // 1 MB

    public let canonicalName: String?
    public let iccProfileData: Data?

    public init(canonicalName: String?, iccProfileData: Data?) {
        self.canonicalName = canonicalName
        if let icc = iccProfileData, icc.count <= Self.maxICCBytes {
            self.iccProfileData = icc
        } else {
            self.iccProfileData = iccProfileData
        }
    }

    public var isWithinBounds: Bool {
        (iccProfileData?.count ?? 0) <= Self.maxICCBytes
    }
}

/// Allowlisted `IOSurface` pixel formats matching Metal texture layouts (`data-model.md` §3, `M1`).
public enum SurfacePixelFormat: UInt32, Codable, CaseIterable, Sendable {
    /// 8-bit BGRA (`4 B/px`) → `MTLPixelFormat.bgra8Unorm_srgb`.
    case bgra8 = 0x4247_5241 // kCVPixelFormatType_32BGRA ('BGRA')
    /// Packed 10-bit wide-gamut (`4 B/px`) → `MTLPixelFormat.bgr10a2Unorm`.
    case rgb10a2Packed = 0x7733_3072 // kCVPixelFormatType_30RGBLEPackedWideGamut ('w30r')
    /// 16-bit half-float RGBA (`8 B/px`) → `MTLPixelFormat.rgba16Float` (only when `<= 512 MB`).
    case rgba16Half = 0x5247_6841 // kCVPixelFormatType_64RGBAHalf ('RGhA')

    public var bytesPerPixel: Int64 {
        switch self {
        case .bgra8, .rgb10a2Packed: return 4
        case .rgba16Half: return 8
        }
    }

    public var osType: OSType {
        switch self {
        case .bgra8: return kCVPixelFormatType_32BGRA
        case .rgb10a2Packed: return kCVPixelFormatType_30RGBLEPackedWideGamut
        case .rgba16Half: return kCVPixelFormatType_64RGBAHalf
        }
    }

    /// Selects adaptive precision honoring `M1` (`<= 512 MB` allocation ceiling) with 64-byte stride alignment.
    /// Falls back from `.rgba16Half` (`8 B/px`) to `.bgra8` (`4 B/px`) preserving wide-gamut `Display P3`,
    /// and returns `nil` when even `4 B/px` exceeds `maxBytes` (`029` `FR-004`, Q3 Option A).
    public static func recommended(
        isWideGamut: Bool,
        isHDR: Bool = false,
        bitsPerComponent: Int,
        width: Int,
        height: Int,
        maxBytes: Int64
    ) -> SurfacePixelFormat? {
        guard width > 0, height > 0, maxBytes > 0 else { return nil }
        func alignedAllocBytes(bytesPerPixel: Int64) -> Int64? {
            let (rawRow, rowOverflow) = Int64(width).multipliedReportingOverflow(by: bytesPerPixel)
            guard !rowOverflow, rawRow > 0 else { return nil }
            let strideAlignment: Int64 = 64
            let rem = rawRow % strideAlignment
            let (stride, addOverflow) = (rem == 0) ? (rawRow, false) : rawRow.addingReportingOverflow(strideAlignment - rem)
            guard !addOverflow, stride > 0 else { return nil }
            let (total, totalOverflow) = stride.multipliedReportingOverflow(by: Int64(height))
            guard !totalOverflow, total > 0 else { return nil }
            return total
        }

        if isWideGamut || isHDR || bitsPerComponent >= 10 {
            if let halfBytes = alignedAllocBytes(bytesPerPixel: 8), halfBytes <= maxBytes {
                return .rgba16Half
            }
        }
        if let bgraBytes = alignedAllocBytes(bytesPerPixel: 4), bgraBytes <= maxBytes {
            return .bgra8
        }
        return nil
    }
}

/// Compact JSON metadata envelope returned over XPC alongside an optional `IOSurface`.
public struct DecodedFrameMetadata: Codable, Equatable, Sendable {
    public let generationID: UInt64
    public let format: ImageFormat
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let frameCount: Int
    public let fileSizeBytes: Int64
    public let exifOrientation: ExifOrientation
    public let frameDurationSeconds: Double
    public let colorSpace: ColorSpacePayload
    public let declaredPixelFormat: SurfacePixelFormat
    /// EXIF `DateTimeOriginal` (`017`, R7). Optional: old payloads decode as `nil` (contract C6).
    public let captureDate: Date?
    /// EXIF camera fields (`018` T072). Optional: old payloads decode as `nil`.
    public let camera: CameraMetadata?
    /// Validated color profile & dynamic-range metadata (`029`). Optional: old payloads decode as `nil`.
    public let colorProfile: ColorProfileMetadata?

    public init(
        generationID: UInt64,
        format: ImageFormat,
        pixelWidth: Int,
        pixelHeight: Int,
        frameCount: Int,
        fileSizeBytes: Int64,
        exifOrientation: ExifOrientation,
        frameDurationSeconds: Double,
        colorSpace: ColorSpacePayload,
        declaredPixelFormat: SurfacePixelFormat,
        captureDate: Date? = nil,
        camera: CameraMetadata? = nil,
        colorProfile: ColorProfileMetadata? = nil
    ) {
        self.generationID = generationID
        self.format = format
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.fileSizeBytes = fileSizeBytes
        self.frameCount = frameCount
        self.exifOrientation = exifOrientation
        self.frameDurationSeconds = frameDurationSeconds
        self.colorSpace = colorSpace
        self.declaredPixelFormat = declaredPixelFormat
        self.captureDate = captureDate
        self.camera = camera
        self.colorProfile = colorProfile
    }

    public var imageMetadata: ImageMetadata {
        ImageMetadata(
            format: format,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            frameCount: max(1, frameCount),
            fileSizeBytes: max(0, fileSizeBytes),
            exifOrientation: exifOrientation
        )
    }
}

/// Tracks isolated helper health and prevents automatic retry loops on the same failing file.
public enum HelperHealthState: Equatable, Sendable {
    case idle
    case decoding(generationID: UInt64)
    case failed(error: ViewerError, failedFileKey: String)
    case recovering
}

/// Non-PII operational metrics across the isolated decoder boundary.
public struct DecoderBoundaryMetrics: Equatable, Sendable {
    public var roundTripMilliseconds: Double
    public var surfaceAllocBytes: Int64
    public var crashRecoveryCount: Int
    public var timeoutCount: Int
    public var staleResponseDroppedCount: Int

    public init(
        roundTripMilliseconds: Double = 0,
        surfaceAllocBytes: Int64 = 0,
        crashRecoveryCount: Int = 0,
        timeoutCount: Int = 0,
        staleResponseDroppedCount: Int = 0
    ) {
        self.roundTripMilliseconds = roundTripMilliseconds
        self.surfaceAllocBytes = surfaceAllocBytes
        self.crashRecoveryCount = crashRecoveryCount
        self.timeoutCount = timeoutCount
        self.staleResponseDroppedCount = staleResponseDroppedCount
    }
}
