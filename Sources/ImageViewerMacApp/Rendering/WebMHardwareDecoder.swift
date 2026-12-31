import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageViewerCore
import VideoToolbox
import os

extension WebMHardwareCapability {
    private static let registerOnce: Void = {
        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_AV1)
    }()

    /// Registers Apple supplemental VP9/AV1 decoders once and queries hardware support (`022`, `R1`).
    public static func current() -> WebMHardwareCapability {
        _ = registerOnce
        let vp9 = VTIsHardwareDecodeSupported(kCMVideoCodecType_VP9)
        let av1 = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
        return WebMHardwareCapability(vp9HardwareSupported: vp9, av1HardwareSupported: av1)
    }
}

/// Hardware-only `VideoToolbox` wrapper for WebM VP9/AV1 decoding and first-keyframe SDR thumbnails
/// (`022`, `FR-002`, `FR-010`, `FR-012`, `C3`). Never falls back to software decoding.
public enum WebMHardwareDecoder {
    public static func makeFormatDescription(
        codec: WebMVideoCodec,
        width: Int,
        height: Int,
        codecPrivate: Data?,
        colorInfo: WebMColorInfo
    ) throws -> CMVideoFormatDescription {
        let cmCodec: CMVideoCodecType
        let atomKey: String
        let atomData: Data

        switch codec {
        case .vp9:
            cmCodec = kCMVideoCodecType_VP9
            atomKey = "vpcC"
            if let codecPrivate, codecPrivate.count >= 12 {
                atomData = codecPrivate
            } else {
                // Default vpcC v1 box: profile 0, level 10, 8-bit 4:2:0.
                let primaries = UInt8(clamping: colorInfo.primaries ?? 1)
                let transfer = UInt8(clamping: colorInfo.transferCharacteristics ?? 1)
                let matrix = UInt8(clamping: colorInfo.matrixCoefficients ?? 1)
                let fullRange: UInt8 = (colorInfo.range == 2) ? 1 : 0
                let bitChromaRange: UInt8 = (8 << 4) | fullRange
                atomData = Data([0x01, 0x00, 0x00, 0x00, 0x00, 0x0A, bitChromaRange, primaries, transfer, matrix, 0x00, 0x00])
            }
        case .av1:
            cmCodec = kCMVideoCodecType_AV1
            atomKey = "av1C"
            if let codecPrivate, codecPrivate.count >= 4 {
                atomData = codecPrivate
            } else {
                atomData = Data([0x81, 0x00, 0x0C, 0x00])
            }
        case .vp8, .unknown:
            throw ViewerError.unsupportedCodec
        }

        guard width > 0, width <= WebMParserLimits.maxWidth,
              height > 0, height <= WebMParserLimits.maxHeight else {
            throw ViewerError.pixelLimitExceeded
        }
        let extensions: [CFString: Any] = [
            kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: [atomKey: atomData] as CFDictionary,
        ]
        var formatDesc: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: cmCodec,
            width: Int32(width),
            height: Int32(height),
            extensions: extensions as CFDictionary,
            formatDescriptionOut: &formatDesc
        )
        guard status == noErr, let formatDesc else {
            throw ViewerError.decodeFailed
        }
        return formatDesc
    }

    public static func makeHardwareSession(
        formatDescription: CMVideoFormatDescription,
        outputPixelFormat: OSType = kCVPixelFormatType_32BGRA
    ) throws -> VTDecompressionSession {
        let spec: [CFString: Any] = [
            kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: true,
        ]
        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: outputPixelFormat,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var session: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: formatDescription,
            decoderSpecification: spec as CFDictionary,
            imageBufferAttributes: attrs as CFDictionary,
            outputCallback: nil,
            decompressionSessionOut: &session
        )
        guard status == noErr, let session else {
            throw ViewerError.unsupportedCodec
        }
        return session
    }

    public static func decodeFrame(
        packet: Data,
        formatDescription: CMVideoFormatDescription,
        session: VTDecompressionSession,
        presentationTimeNanoseconds: UInt64
    ) throws -> CVPixelBuffer {
        guard !packet.isEmpty, packet.count <= WebMParserLimits.maxFrameBytes else {
            throw ViewerError.decodeFailed
        }
        let byteCount = packet.count
        var blockBuffer: CMBlockBuffer?
        let createStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard createStatus == kCMBlockBufferNoErr, let blockBuffer else {
            throw ViewerError.decodeFailed
        }
        let copyStatus = packet.withUnsafeBytes { rawBuf -> OSStatus in
            guard let base = rawBuf.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: byteCount
            )
        }
        guard copyStatus == kCMBlockBufferNoErr else {
            throw ViewerError.decodeFailed
        }

        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: CMTime(value: Int64(clamping: presentationTimeNanoseconds), timescale: 1_000_000_000),
            decodeTimeStamp: .invalid
        )
        var sampleSize = byteCount
        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr, let sampleBuffer else {
            throw ViewerError.decodeFailed
        }

        final class PixelBox: @unchecked Sendable {
            private let lock = NSLock()
            private var buffer: CVPixelBuffer?
            private var status: OSStatus = noErr

            func store(status: OSStatus, buffer: CVPixelBuffer?) {
                lock.withLock {
                    self.status = status
                    self.buffer = buffer
                }
            }

            func load() -> (buffer: CVPixelBuffer?, status: OSStatus) {
                lock.withLock { (buffer, status) }
            }
        }
        let box = PixelBox()
        let decodeStatus = VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sampleBuffer,
            flags: [],
            infoFlagsOut: nil
        ) { status, _, imageBuffer, _, _ in
            box.store(status: status, buffer: imageBuffer)
        }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
        let outcome = box.load()
        guard decodeStatus == noErr, outcome.status == noErr, let pixelBuffer = outcome.buffer else {
            throw ViewerError.decodeFailed
        }
        return pixelBuffer
    }

    /// Decodes the first decodable keyframe into a wide-gamut SDR `CGImage` (`Display P3` / `sRGB`),
    /// honoring `metadata.presentationAspectSize` (`DisplayWidth` / `DisplayHeight`, `FR-012`).
    public static func decodeThumbnail(
        metadata: WebMContainerMetadata,
        keyframePacket: WebMVideoFramePacket,
        maxPixelSize: Int,
        capability: WebMHardwareCapability = .current()
    ) throws -> CGImage {
        guard capability.supportsHardwareDecode(for: metadata.codec) else {
            throw ViewerError.unsupportedCodec
        }
        guard keyframePacket.isKeyframe else {
            throw ViewerError.decodeFailed
        }
        let formatDesc = try makeFormatDescription(
            codec: metadata.codec,
            width: metadata.pixelWidth,
            height: metadata.pixelHeight,
            codecPrivate: metadata.codecPrivate,
            colorInfo: metadata.colorInfo
        )
        let session = try makeHardwareSession(formatDescription: formatDesc)
        defer { VTDecompressionSessionInvalidate(session) }

        let pixelBuffer = try decodeFrame(
            packet: keyframePacket.payload,
            formatDescription: formatDesc,
            session: session,
            presentationTimeNanoseconds: keyframePacket.presentationTimeNanoseconds
        )
        let aspect = metadata.presentationAspectSize
        guard aspect.width > 0, aspect.height > 0 else {
            throw ViewerError.decodeFailed
        }
        let targetMax = CGFloat(max(32, min(maxPixelSize, 512)))
        let scale = min(targetMax / max(aspect.width, aspect.height), 1.0)
        let outW = max(1, Int((aspect.width * scale).rounded()))
        let outH = max(1, Int((aspect.height * scale).rounded()))

        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let sx = CGFloat(outW) / max(1, ciImage.extent.width)
        let sy = CGFloat(outH) / max(1, ciImage.extent.height)
        let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        let ciContext = CIContext(options: [.workingColorSpace: colorSpace])
        guard let cgImage = ciContext.createCGImage(scaled, from: CGRect(x: 0, y: 0, width: outW, height: outH), format: .BGRA8, colorSpace: colorSpace) else {
            throw ViewerError.decodeFailed
        }
        return cgImage
    }
}
