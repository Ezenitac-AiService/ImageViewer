import Foundation
import IOSurface

/// Bounded local XPC protocol shared between `ImageViewerMacApp` and `DecoderService.xpc`
/// (`contracts/xpc-decoder-contracts.md` §1, `T026`).
/// Uses `IOSurface` directly (`supportsSecureCoding == true`, verified on macOS 27.3 arm64)
/// instead of raw `xpc_object_t` (`mach send right`).
@objc public protocol ImageViewerDecoderXPCProtocol: NSObjectProtocol {
    func inspectMetadata(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxPixelCount: Int64,
        maxCompressedBytes: Int64,
        reply: @escaping (Data?, NSNumber?) -> Void
    )

    func decodeFrame(
        generationID: UInt64,
        fileHandle: FileHandle,
        frameIndex: Int,
        maxPixelCount: Int64,
        maxCompressedBytes: Int64,
        maxOutputBytes: Int64,
        reply: @escaping (IOSurface?, Data?, NSNumber?) -> Void
    )

    func decodeThumbnail(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxPixelSize: Int,
        maxCompressedBytes: Int64,
        maxOutputBytes: Int64,
        reply: @escaping (IOSurface?, Data?, NSNumber?) -> Void
    )
}

/// Single shared `NSXPCInterface` factory ensuring client and helper register identical
/// `NSSecureCoding` allowlists (`T026`, `010-thumbnail-strip` `S3`).
public enum DecoderXPCInterface {
    public static func make() -> NSXPCInterface {
        let interface = NSXPCInterface(with: ImageViewerDecoderXPCProtocol.self)
        if let allowedSurfaceClasses = NSSet(object: IOSurface.self) as? Set<AnyHashable> {
            interface.setClasses(
                allowedSurfaceClasses,
                for: #selector(ImageViewerDecoderXPCProtocol.decodeFrame(generationID:fileHandle:frameIndex:maxPixelCount:maxCompressedBytes:maxOutputBytes:reply:)),
                argumentIndex: 0,
                ofReply: true
            )
            interface.setClasses(
                allowedSurfaceClasses,
                for: #selector(ImageViewerDecoderXPCProtocol.decodeThumbnail(generationID:fileHandle:maxPixelSize:maxCompressedBytes:maxOutputBytes:reply:)),
                argumentIndex: 0,
                ofReply: true
            )
        }
        return interface
    }
}
