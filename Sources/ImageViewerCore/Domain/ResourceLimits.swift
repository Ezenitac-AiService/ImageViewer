import Foundation

/// Mandatory resource and security caps (Constitution v4.1.0).
public struct ResourceLimits: Codable, Equatable, Sendable {
    public static let minPixelCount: Int64 = 10_000_000
    public static let defaultPixelCount: Int64 = 150_000_000
    public static let maxAllowedPixelCount: Int64 = 1_000_000_000
    public static let defaultMaxCompressedBytes: Int64 = 536_870_912 // 512 MB
    public static let defaultMaxAnimationStreamBytes: Int64 = 536_870_912 // 512 MB
    public static let minDecodedCacheEntries: Int = 1
    public static let maxAllowedDecodedCacheEntries: Int = 8
    public static let defaultMaxSettingsBytes: Int = 65_536 // 64 KB
    public static let defaultMinFrameDelay: Double = 0.1

    public let maxPixelCount: Int64
    public let maxCompressedFileBytes: Int64
    public let maxAnimationStreamBytes: Int64
    public let maxDecodedCacheEntries: Int
    public let maxSettingsFileBytes: Int
    public let defaultMinFrameDelaySeconds: Double

    public static let `default` = ResourceLimits()

    public init(
        maxPixelCount: Int64 = ResourceLimits.defaultPixelCount,
        maxCompressedFileBytes: Int64 = ResourceLimits.defaultMaxCompressedBytes,
        maxAnimationStreamBytes: Int64 = ResourceLimits.defaultMaxAnimationStreamBytes,
        maxDecodedCacheEntries: Int = ResourceLimits.maxAllowedDecodedCacheEntries,
        maxSettingsFileBytes: Int = ResourceLimits.defaultMaxSettingsBytes,
        defaultMinFrameDelaySeconds: Double = ResourceLimits.defaultMinFrameDelay
    ) {
        self.maxPixelCount = min(max(maxPixelCount, Self.minPixelCount), Self.maxAllowedPixelCount)
        self.maxCompressedFileBytes = max(1, maxCompressedFileBytes)
        self.maxAnimationStreamBytes = max(1, maxAnimationStreamBytes)
        self.maxDecodedCacheEntries = min(max(maxDecodedCacheEntries, Self.minDecodedCacheEntries), Self.maxAllowedDecodedCacheEntries)
        self.maxSettingsFileBytes = max(1, min(maxSettingsFileBytes, Self.defaultMaxSettingsBytes))
        self.defaultMinFrameDelaySeconds = defaultMinFrameDelaySeconds.isFinite && defaultMinFrameDelaySeconds > 0
            ? defaultMinFrameDelaySeconds
            : Self.defaultMinFrameDelay
    }
}

/// Overflow-safe checked arithmetic helpers (CWE-190).
public enum OverflowMath {
    public static func pixelCount(width: Int, height: Int) throws -> Int64 {
        guard width >= 0, height >= 0 else {
            throw ViewerError.arithmeticOverflow
        }
        let w = Int64(width)
        let h = Int64(height)
        let (product, overflow) = w.multipliedReportingOverflow(by: h)
        if overflow || product < 0 {
            throw ViewerError.arithmeticOverflow
        }
        return product
    }

    public static func rgbaByteCount(width: Int, height: Int) throws -> Int64 {
        let pixels = try pixelCount(width: width, height: height)
        let (bytes, overflow) = pixels.multipliedReportingOverflow(by: 4)
        if overflow || bytes < 0 {
            throw ViewerError.arithmeticOverflow
        }
        return bytes
    }

    public static func validatePixelCount(width: Int, height: Int, limit: Int64) throws {
        let pixels = try pixelCount(width: width, height: height)
        if pixels > limit {
            throw ViewerError.pixelLimitExceeded
        }
    }
}
