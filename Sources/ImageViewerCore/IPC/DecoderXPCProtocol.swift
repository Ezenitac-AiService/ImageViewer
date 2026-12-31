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
        decodeToHDR: Bool,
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

    func indexArchive(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxEntries: Int,
        sortModeRaw: String,
        reply: @escaping (Data?, NSNumber?) -> Void
    )

    func decodeArchiveEntry(
        generationID: UInt64,
        fileHandle: FileHandle,
        descriptorData: Data,
        passwordData: Data?,
        frameIndex: Int,
        maxPixelCount: Int64,
        maxOutputBytes: Int64,
        decodeToHDR: Bool,
        reply: @escaping (IOSurface?, Data?, NSNumber?) -> Void
    )

    func decodeArchiveThumbnail(
        generationID: UInt64,
        fileHandle: FileHandle,
        descriptorData: Data,
        passwordData: Data?,
        maxPixelSize: Int,
        maxOutputBytes: Int64,
        reply: @escaping (IOSurface?, Data?, NSNumber?) -> Void
    )

    /// Reads the text of a frame, or of an archive entry when `descriptorData` is given (`019` contract C7). The
    /// input is the open file, as for every other call. The reply is a `RecognitionReply`.
    func recognizeText(
        generationID: UInt64,
        fileHandle: FileHandle,
        frameIndex: Int,
        descriptorData: Data?,
        passwordData: Data?,
        maxPixelCount: Int64,
        maxCompressedBytes: Int64,
        reply: @escaping (Data?, NSNumber?) -> Void
    )

    /// Reads the QR codes of the same picture. The reply is a `RecognizedCodesReply`.
    func readQRCodes(
        generationID: UInt64,
        fileHandle: FileHandle,
        frameIndex: Int,
        descriptorData: Data?,
        passwordData: Data?,
        maxPixelCount: Int64,
        maxCompressedBytes: Int64,
        reply: @escaping (Data?, NSNumber?) -> Void
    )

    /// Ends all recognitions running on this connection and replies only after they have returned
    /// (`027` R7, T025). Messages on one XPC connection are serial, so the reply proves the reading stopped.
    func endRecognitions(reply: @escaping () -> Void)

    /// Validates an untrusted WebM container and returns bounded JSON-encoded `WebMContainerMetadata` (`022`, `C1`).
    func inspectWebM(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxFileSizeBytes: Int64,
        maxElements: Int64,
        reply: @escaping (Data?, NSNumber?) -> Void
    )

    /// Extracts one bounded WebM Cluster into compact binary-framed `WebMClusterPackets` (`022`, `C1`).
    func readWebMClusterPackets(
        generationID: UInt64,
        fileHandle: FileHandle,
        clusterOffset: UInt64,
        videoTrackNumber: UInt64,
        alphaMode: Bool,
        timecodeScaleNanoseconds: UInt64,
        maxClusterBytes: Int64,
        maxFrameBytes: Int64,
        maxElements: Int64,
        reply: @escaping (Data?, NSNumber?) -> Void
    )
}

/// Single shared `NSXPCInterface` factory ensuring client and helper register identical
/// `NSSecureCoding` allowlists (`T026`, `010-thumbnail-strip` `S3`, `012-archive-viewer`).
public enum DecoderXPCInterface {
    public static func make() -> NSXPCInterface {
        let interface = NSXPCInterface(with: ImageViewerDecoderXPCProtocol.self)
        if let allowedSurfaceClasses = NSSet(object: IOSurface.self) as? Set<AnyHashable> {
            interface.setClasses(
                allowedSurfaceClasses,
                for: #selector(ImageViewerDecoderXPCProtocol.decodeFrame(generationID:fileHandle:frameIndex:maxPixelCount:maxCompressedBytes:maxOutputBytes:decodeToHDR:reply:)),
                argumentIndex: 0,
                ofReply: true
            )
            interface.setClasses(
                allowedSurfaceClasses,
                for: #selector(ImageViewerDecoderXPCProtocol.decodeThumbnail(generationID:fileHandle:maxPixelSize:maxCompressedBytes:maxOutputBytes:reply:)),
                argumentIndex: 0,
                ofReply: true
            )
            interface.setClasses(
                allowedSurfaceClasses,
                for: #selector(ImageViewerDecoderXPCProtocol.decodeArchiveEntry(generationID:fileHandle:descriptorData:passwordData:frameIndex:maxPixelCount:maxOutputBytes:decodeToHDR:reply:)),
                argumentIndex: 0,
                ofReply: true
            )
            interface.setClasses(
                allowedSurfaceClasses,
                for: #selector(ImageViewerDecoderXPCProtocol.decodeArchiveThumbnail(generationID:fileHandle:descriptorData:passwordData:maxPixelSize:maxOutputBytes:reply:)),
                argumentIndex: 0,
                ofReply: true
            )
        }
        return interface
    }
}
