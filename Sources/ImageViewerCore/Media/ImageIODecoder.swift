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
/// `kCGImageSourceShouldCache: false`, overflow-safe pixel cap, `autoreleasepool`,
/// wide-gamut color-profile preservation (`sRGB` for untagged images), and full
/// 8-case EXIF orientation correction (`UX-A1`, `UX-C1`).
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
        let rawOrientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue
        let orientation = ExifOrientation.from(rawTag: rawOrientation)

        return ImageMetadata(
            format: format,
            pixelWidth: width,
            pixelHeight: height,
            frameCount: frameCount,
            fileSizeBytes: size,
            exifOrientation: orientation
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
            guard let image = Self.decodeCGImage(url: url, index: index, maxPixelSize: maxPixelSize, orientation: metadata.exifOrientation) else {
                throw ViewerError.decodeFailed
            }
            let estimatedBytes = try OverflowMath.rgbaByteCount(width: image.width, height: image.height)
            let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
            let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary)
            let rawDuration = source.flatMap { extractFrameDuration(source: $0, index: index, format: metadata.format) }
            let duration = AnimationTiming.normalizedDuration(rawDuration, fallback: limits.defaultMinFrameDelaySeconds)

            return DecodedImageFrame(
                generation: 0,
                frameIndex: index,
                frameCount: metadata.frameCount,
                durationSeconds: duration,
                pixelWidth: image.width,
                pixelHeight: image.height,
                estimatedBytes: estimatedBytes,
                orientationApplied: true
            )
        }
    }

    /// Single shared decoding path applying color management, EXIF orientation (1...8),
    /// and high-quality downsampling when `maxPixelSize` is supplied (`UX-A1`, `UX-C1`).
    public static func decodeCGImage(
        url: URL,
        index: Int = 0,
        maxPixelSize: Int? = nil,
        orientation: ExifOrientation = .up
    ) -> CGImage? {
        autoreleasepool {
            let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
                return nil
            }
            let raw: CGImage?
            if let maxPixelSize, maxPixelSize > 0 {
                let thumbOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                    kCGImageSourceShouldCache: false,
                ]
                raw = CGImageSourceCreateThumbnailAtIndex(source, index, thumbOptions as CFDictionary)
            } else {
                raw = CGImageSourceCreateImageAtIndex(source, index, sourceOptions as CFDictionary)
            }
            guard let decoded = raw else { return nil }
            let colorManaged = ensureColorManaged(decoded)
            if maxPixelSize != nil {
                return colorManaged
            }
            return applyOrientation(colorManaged, orientation: orientation) ?? colorManaged
        }
    }

    /// Preserves embedded ICC color spaces (e.g., Display P3, AdobeRGB) untouched and assigns
    /// explicit `CGColorSpace.sRGB` only to untagged / generic DeviceRGB images (`FR-013`).
    public static func ensureColorManaged(_ image: CGImage) -> CGImage {
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else {
            return image
        }
        guard let existing = image.colorSpace else {
            return image.copy(colorSpace: srgb) ?? image
        }
        // DeviceRGB reports `nil` or `kCGColorSpaceDeviceRGB` and causes P3 oversaturation if left untagged.
        let deviceRGBName = CGColorSpaceCreateDeviceRGB().name
        if (existing.name == nil || existing.name == deviceRGBName) && existing.model == .rgb {
            return image.copy(colorSpace: srgb) ?? image
        }
        return image
    }

    /// Applies all 8 EXIF orientations including mirrored (2, 4, 5, 7) and dimension swaps (5...8).
    public static func applyOrientation(_ image: CGImage, orientation: ExifOrientation) -> CGImage? {
        guard orientation != .up else { return image }
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        var targetWidth = width
        var targetHeight = height
        var transform = CGAffineTransform.identity

        switch orientation {
        case .up:
            return image
        case .upMirrored:
            transform = transform.translatedBy(x: width, y: 0).scaledBy(x: -1, y: 1)
        case .down:
            transform = transform.translatedBy(x: width, y: height).rotated(by: .pi)
        case .downMirrored:
            transform = transform.translatedBy(x: 0, y: height).scaledBy(x: 1, y: -1)
        case .leftMirrored:
            targetWidth = height
            targetHeight = width
            transform = transform.translatedBy(x: height, y: width).scaledBy(x: -1, y: 1).rotated(by: 3 * .pi / 2)
        case .right:
            targetWidth = height
            targetHeight = width
            transform = transform.translatedBy(x: 0, y: width).rotated(by: -.pi / 2)  // a quarter turn to the right
        case .rightMirrored:
            targetWidth = height
            targetHeight = width
            transform = transform.scaledBy(x: 1, y: -1).rotated(by: -.pi / 2)
        case .left:
            targetWidth = height
            targetHeight = width
            transform = transform.translatedBy(x: height, y: 0).rotated(by: .pi / 2)  // a quarter turn to the left
        }

        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: max(1, Int(targetWidth)),
            height: max(1, Int(targetHeight)),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.concatenate(transform)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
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
