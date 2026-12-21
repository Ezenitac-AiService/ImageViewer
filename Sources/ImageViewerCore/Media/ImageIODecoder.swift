import CoreGraphics
import Foundation
import ImageIO

/// Frame duration normalization helpers handling `ImageIO` animated WebP/GIF quirks.
public enum AnimationTiming {
    public static let minimumFrameDelaySeconds: Double = 0.01

    public static func normalizedDuration(_ rawSeconds: Double?, fallback: Double = ResourceLimits.defaultMinFrameDelay) -> Double {
        guard let rawSeconds, rawSeconds.isFinite, rawSeconds > 0 else {
            return fallback
        }
        return max(rawSeconds, minimumFrameDelaySeconds)
    }
}

/// Hardened `ImageIO` decoder enforcing magic-byte sniffing, compressed byte cap,
/// `kCGImageSourceShouldCache: false`, overflow-safe pixel cap, and `autoreleasepool`.
public struct ImageIODecoder: ImageDecoding {
    public init() {}

    public func inspectMetadata(url: URL, limits: ResourceLimits = .default) throws -> ImageMetadata {
        let size = try fileSizeBytes(url: url)
        guard size <= limits.maxCompressedFileBytes else {
            throw ViewerError.fileTooLarge
        }
        let format = try MagicByteSniffer.detect(url: url)

        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            throw ViewerError.decodeFailed
        }
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, sourceOptions as CFDictionary) as? [CFString: Any],
              let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else {
            throw ViewerError.decodeFailed
        }

        try OverflowMath.validatePixelCount(width: width, height: height, limit: limits.maxPixelCount)
        let frameCount = max(1, CGImageSourceGetCount(source))

        return ImageMetadata(
            format: format,
            pixelWidth: width,
            pixelHeight: height,
            frameCount: frameCount,
            fileSizeBytes: size
        )
    }

    public func decodeFrame(
        url: URL,
        index: Int = 0,
        maxPixelSize: Int? = nil,
        limits: ResourceLimits = .default
    ) throws -> DecodedImageFrame {
        let metadata = try inspectMetadata(url: url, limits: limits)
        return try autoreleasepool {
            let sourceOptions: [CFString: Any] = [
                kCGImageSourceShouldCache: false,
            ]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
                throw ViewerError.decodeFailed
            }
            let safeIndex = max(0, min(index, metadata.frameCount - 1))

            let cgImage: CGImage?
            if let maxPixelSize, maxPixelSize > 0 {
                let thumbOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                    kCGImageSourceShouldCache: false,
                ]
                cgImage = CGImageSourceCreateThumbnailAtIndex(source, safeIndex, thumbOptions as CFDictionary)
            } else {
                cgImage = CGImageSourceCreateImageAtIndex(source, safeIndex, sourceOptions as CFDictionary)
            }

            guard let image = cgImage else {
                throw ViewerError.decodeFailed
            }
            let estimatedBytes = try OverflowMath.rgbaByteCount(width: image.width, height: image.height)
            let rawDuration = extractFrameDuration(source: source, index: safeIndex, format: metadata.format)
            let duration = AnimationTiming.normalizedDuration(rawDuration, fallback: limits.defaultMinFrameDelaySeconds)

            return DecodedImageFrame(
                generation: 0,
                frameIndex: safeIndex,
                frameCount: metadata.frameCount,
                durationSeconds: duration,
                pixelWidth: image.width,
                pixelHeight: image.height,
                estimatedBytes: estimatedBytes,
                orientationApplied: maxPixelSize != nil
            )
        }
    }

    private func fileSizeBytes(url: URL) throws -> Int64 {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let num = attrs[.size] as? NSNumber else {
            throw ViewerError.decodeFailed
        }
        let value = num.int64Value
        guard value >= 0 else {
            throw ViewerError.arithmeticOverflow
        }
        return value
    }

    private func extractFrameDuration(source: CGImageSource, index: Int, format: ImageFormat) -> Double? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return nil
        }
        switch format {
        case .gif:
            let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            return (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (gif?[kCGImagePropertyGIFDelayTime] as? Double)
        case .png:
            let png = props[kCGImagePropertyPNGDictionary] as? [CFString: Any]
            return (png?[kCGImagePropertyAPNGUnclampedDelayTime] as? Double)
                ?? (png?[kCGImagePropertyAPNGDelayTime] as? Double)
        case .webp:
            let webp = props[kCGImagePropertyWebPDictionary] as? [CFString: Any]
            return (webp?[kCGImagePropertyWebPUnclampedDelayTime] as? Double)
                ?? (webp?[kCGImagePropertyWebPDelayTime] as? Double)
        case .heics:
            let heics = props[kCGImagePropertyHEICSDictionary] as? [CFString: Any]
            return (heics?[kCGImagePropertyHEICSUnclampedDelayTime] as? Double)
                ?? (heics?[kCGImagePropertyHEICSDelayTime] as? Double)
        default:
            return nil
        }
    }
}
