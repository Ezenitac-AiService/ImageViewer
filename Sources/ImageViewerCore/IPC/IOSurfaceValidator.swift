import Foundation
import IOSurface

/// Zero-Trust kernel-property validator for untrusted `IOSurface` objects received
/// from the isolated decoder helper (`FR-003`, `data-model.md` §5, `S1`).
public enum IOSurfaceValidator {
    public static let allowlistedOSTypes: Set<OSType> = Set(SurfacePixelFormat.allCases.map(\.osType))

    /// Cross-checks kernel-reported `IOSurface` properties against declared metadata and
    /// `ResourceLimits` before constructing any `MTLTexture`.
    public static func validate(
        surface: IOSurfaceRef,
        expectedWidth: Int,
        expectedHeight: Int,
        declaredFormat: SurfacePixelFormat,
        colorSpace: ColorSpacePayload,
        limits: ResourceLimits
    ) throws {
        guard expectedWidth > 0, expectedHeight > 0 else {
            throw ViewerError.decodeFailed
        }

        let actualWidth = IOSurfaceGetWidth(surface)
        let actualHeight = IOSurfaceGetHeight(surface)
        guard actualWidth == expectedWidth, actualHeight == expectedHeight else {
            throw ViewerError.decodeFailed
        }

        try OverflowMath.validatePixelCount(
            width: actualWidth,
            height: actualHeight,
            limit: limits.maxPixelCount
        )

        let allocSize = Int64(IOSurfaceGetAllocSize(surface))
        guard allocSize > 0, allocSize <= limits.maxAnimationStreamBytes else {
            throw ViewerError.pixelLimitExceeded
        }

        let actualFormat = IOSurfaceGetPixelFormat(surface)
        guard allowlistedOSTypes.contains(actualFormat), actualFormat == declaredFormat.osType else {
            throw ViewerError.unsupportedFormat
        }

        guard colorSpace.isWithinBounds else {
            throw ViewerError.decodeFailed
        }
    }
}
