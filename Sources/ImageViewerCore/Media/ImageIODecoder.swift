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
    /// Preserves embedded ICC color spaces (including unnamed custom ICC profiles) untouched
    /// and assigns explicit `CGColorSpace.sRGB` only to untagged / generic DeviceRGB images (`FR-013`, `029`).
    public static func ensureColorManaged(_ image: CGImage) -> CGImage {
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else {
            return image
        }
        guard let existing = image.colorSpace else {
            return image.copy(colorSpace: srgb) ?? image
        }
        // DeviceRGB reports `nil` or `kCGColorSpaceDeviceRGB` with no ICC payload and causes P3 oversaturation.
        // Valid custom ICC profiles (`CGColorSpace(iccData:)`) also report `name == nil`, so check `copyICCData()`.
        let deviceRGBName = CGColorSpaceCreateDeviceRGB().name
        if (existing.name == nil || existing.name == deviceRGBName),
           existing.model == .rgb,
           existing.copyICCData() == nil {
            return image.copy(colorSpace: srgb) ?? image
        }
        return image
    }

    /// Applies all 8 EXIF orientations including mirrored (2, 4, 5, 7) and dimension swaps (5...8).
    /// Preserves 16-bit half-float / wide-gamut / non-RGB precision without clamping HDR to 8-bit (`029` `R1`).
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

        let sourceCS = image.colorSpace
        let isNonRGB = (sourceCS?.model != .rgb)
        let isHDRorExtended = sourceCS.map { CGColorSpaceUsesExtendedRange($0) || CGColorSpaceUsesITUR_2100TF($0) } ?? false
        let isWideGamut = sourceCS?.isWideGamutRGB ?? false
        let useHalfFloat = isHDRorExtended || isNonRGB || isWideGamut || image.bitsPerComponent > 8

        let space: CGColorSpace
        let bpc: Int
        let bitmapInfo: UInt32
        if useHalfFloat, let extLinP3 = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) {
            space = extLinP3
            bpc = 16
            bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
                | CGBitmapInfo.floatComponents.rawValue
                | CGBitmapInfo.byteOrder16Little.rawValue
        } else {
            space = (sourceCS?.model == .rgb ? sourceCS : nil)
                ?? CGColorSpace(name: CGColorSpace.sRGB)
                ?? CGColorSpaceCreateDeviceRGB()
            bpc = 8
            bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        }

        guard let ctx = CGContext(
            data: nil,
            width: max(1, Int(targetWidth)),
            height: max(1, Int(targetHeight)),
            bitsPerComponent: bpc,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.concatenate(transform)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }
}
