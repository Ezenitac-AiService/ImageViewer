import CoreGraphics
import Foundation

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

/// Color and orientation of a picture that the isolated helper has decoded (`UX-A1`, `UX-C1`). Nothing here reads a
/// file: only `Sources/ImageViewerDecoderService` parses pictures (Constitution VII, `019` T193).
public enum ImageIODecoder {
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
}
