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
    /// Inspects the VP9 uncompressed header of a keyframe to recover profile and bit depth
    /// when `CodecPrivate` is absent (`022` PR 3, `Failure 3`).
    public static func parseVP9HeaderProfileAndBitDepth(_ packet: Data) -> (profile: UInt8, bitDepth: UInt8)? {
        let bytes = [UInt8](packet)
        guard bytes.count >= 5 else { return nil }
        var bitOffset = 0
        func readBit() -> UInt8? {
            let byteIndex = bitOffset / 8
            guard byteIndex < bytes.count else { return nil }
            let shift = 7 - (bitOffset % 8)
            bitOffset += 1
            return (bytes[byteIndex] >> shift) & 1
        }
        func readBits(_ count: Int) -> UInt32? {
            var value: UInt32 = 0
            for _ in 0..<count {
                guard let bit = readBit() else { return nil }
                value = (value << 1) | UInt32(bit)
            }
            return value
        }

        // frame_marker must be 0b10
        guard readBits(2) == 2,
              let profileLow = readBit(),
              let profileHigh = readBit() else {
            return nil
        }
        let profile = (profileHigh << 1) | profileLow
        if profile == 3 {
            guard readBit() == 0 else { return nil } // reserved_zero
        }
        guard let showExistingFrame = readBit(), showExistingFrame == 0 else { return nil }
        guard let frameType = readBit(), frameType == 0 else { return nil } // keyframe only
        guard readBit() != nil else { return nil } // show_frame
        guard readBit() != nil else { return nil } // error_resilient_mode
        // VP9 keyframe sync code: 0x49 0x83 0x42
        guard readBits(8) == 0x49, readBits(8) == 0x83, readBits(8) == 0x42 else {
            return nil
        }
        if profile >= 2 {
            guard let tenOrTwelveBit = readBit() else { return nil }
            // VP9 spec §6.2.2: ten_or_twelve_bit == 0 -> 10-bit, == 1 -> 12-bit.
            return (profile, tenOrTwelveBit == 0 ? 10 : 12)
        }
        return (profile, 8)
    }

    /// Determines whether hardware decoding should allocate an HDR-capable pixel buffer (`kCVPixelFormatType_64RGBAHalf`),
    /// checking EBML `Colour` metadata (`isHDR`, `bitsPerChannel > 8`) and falling back to the VP9 keyframe header
    /// when `Colour`/`BitsPerChannel` is absent (`022` Phase 9, `T045`).
    public static func shouldUseHDRPixelFormat(colorInfo: WebMColorInfo, firstKeyframePayload: Data?) -> Bool {
        if colorInfo.isHDR || (colorInfo.bitsPerChannel ?? 8) > 8 {
            return true
        }
        if let bitDepth = firstKeyframePayload.flatMap(parseVP9HeaderProfileAndBitDepth)?.bitDepth, bitDepth > 8 {
            return true
        }
        return false
    }

    public static func makeFormatDescription(
        codec: WebMVideoCodec,
        width: Int,
        height: Int,
        codecPrivate: Data?,
        colorInfo: WebMColorInfo,
        firstKeyframePayload: Data? = nil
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
                // Synthesize vpcC v1 box from VP9 keyframe header / EBML Colour metadata (`022` PR 3, `Failure 3`).
                let headerInfo = firstKeyframePayload.flatMap(parseVP9HeaderProfileAndBitDepth)
                let detectedBits: UInt8 = {
                    if let headerBits = headerInfo?.bitDepth { return headerBits }
                    if let ebmlBits = colorInfo.bitsPerChannel, (8...12).contains(ebmlBits) {
                        return UInt8(ebmlBits)
                    }
                    return colorInfo.isHDR ? 10 : 8
                }()
                let profile: UInt8 = headerInfo?.profile ?? (detectedBits > 8 ? 2 : 0)
                let primaries = UInt8(clamping: colorInfo.primaries ?? (colorInfo.isHDR ? 9 : 1))
                let transfer = UInt8(clamping: colorInfo.transferCharacteristics ?? (colorInfo.isHDR ? 16 : 1))
                let matrix = UInt8(clamping: colorInfo.matrixCoefficients ?? (colorInfo.isHDR ? 9 : 1))
                let fullRange: UInt8 = (colorInfo.range == 2) ? 1 : 0
                let chromaSubsampling: UInt8 = 1 // 4:2:0 vertical
                let bitChromaRange: UInt8 = (detectedBits << 4) | (chromaSubsampling << 1) | fullRange
                atomData = Data([0x01, 0x00, 0x00, 0x00, profile, 0x0A, bitChromaRange, primaries, transfer, matrix, 0x00, 0x00])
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
        isHDR: Bool = false,
        outputPixelFormat: OSType? = nil
    ) throws -> VTDecompressionSession {
        let resolvedFormat = outputPixelFormat ?? (isHDR ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA)
        let spec: [CFString: Any] = [
            kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: true,
        ]
        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: resolvedFormat,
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
        let isHDR = shouldUseHDRPixelFormat(colorInfo: metadata.colorInfo, firstKeyframePayload: keyframePacket.payload)
        let formatDesc = try makeFormatDescription(
            codec: metadata.codec,
            width: metadata.pixelWidth,
            height: metadata.pixelHeight,
            codecPrivate: metadata.codecPrivate,
            colorInfo: metadata.colorInfo,
            firstKeyframePayload: keyframePacket.payload
        )
        let session = try makeHardwareSession(formatDescription: formatDesc, isHDR: isHDR)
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
