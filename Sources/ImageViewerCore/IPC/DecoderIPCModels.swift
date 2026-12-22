import CoreVideo
import Foundation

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

    /// Selects adaptive precision honoring `M1` (`<= 512 MB` allocation ceiling).
    public static func recommended(
        isWideGamut: Bool,
        bitsPerComponent: Int,
        width: Int,
        height: Int,
        maxBytes: Int64
    ) -> SurfacePixelFormat {
        let pixels = (try? OverflowMath.pixelCount(width: width, height: height)) ?? Int64.max
        if isWideGamut || bitsPerComponent >= 10 {
            let (halfBytes, overflow) = pixels.multipliedReportingOverflow(by: 8)
            if !overflow && halfBytes <= maxBytes {
                return .rgba16Half
            }
            return .rgb10a2Packed
        }
        return .bgra8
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
        camera: CameraMetadata? = nil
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
