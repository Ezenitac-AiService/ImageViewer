import CoreGraphics
import CoreVideo
import Foundation
import IOSurface
import ImageIO
import ImageViewerCore

/// Sandboxed XPC service implementation decoding untrusted image data strictly from an
/// open read-only `FileHandle` into a bounded `IOSurface` (`FR-001`, `FR-002`, `FR-005`, `FR-006`).
public final class IsolatedImageDecoder: NSObject, ImageViewerDecoderXPCProtocol, @unchecked Sendable {
    public override init() {
        super.init()
    }

    public func inspectMetadata(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxPixelCount: Int64,
        maxCompressedBytes: Int64,
        reply: @escaping (Data?, NSNumber?) -> Void
    ) {
        autoreleasepool {
            do {
                let data = try readBoundedData(from: fileHandle, maxBytes: maxCompressedBytes)
                let format = try MagicByteSniffer.detect(leadingBytes: data.prefix(64))
                let limits = ResourceLimits(maxPixelCount: maxPixelCount, maxCompressedFileBytes: maxCompressedBytes)
                let envelope = try inspectEnvelope(
                    data: data,
                    format: format,
                    generationID: generationID,
                    frameIndex: 0,
                    limits: limits
                )
                let encoded = try JSONEncoder().encode(envelope)
                reply(encoded, nil)
            } catch let err as ViewerError {
                reply(nil, NSNumber(value: err.rawValue))
            } catch {
                reply(nil, NSNumber(value: ViewerError.decodeFailed.rawValue))
            }
        }
    }

    public func decodeFrame(
        generationID: UInt64,
        fileHandle: FileHandle,
        frameIndex: Int,
        maxPixelCount: Int64,
        maxCompressedBytes: Int64,
        maxOutputBytes: Int64,
        reply: @escaping (IOSurface?, Data?, NSNumber?) -> Void
    ) {
        autoreleasepool {
            do {
                let safeFrameIndex = max(0, frameIndex)
                let data = try readBoundedData(from: fileHandle, maxBytes: maxCompressedBytes)
                let format = try MagicByteSniffer.detect(leadingBytes: data.prefix(64))
                let limits = ResourceLimits(
                    maxPixelCount: maxPixelCount,
                    maxCompressedFileBytes: maxCompressedBytes,
                    maxAnimationStreamBytes: maxOutputBytes
                )
                let (cgImage, envelope) = try decodeCGImageAndEnvelope(
                    data: data,
                    format: format,
                    generationID: generationID,
                    frameIndex: safeFrameIndex,
                    limits: limits
                )
                guard let surface = makeIOSurface(from: cgImage, envelope: envelope, maxBytes: limits.maxAnimationStreamBytes) else {
                    reply(nil, nil, NSNumber(value: ViewerError.decodeFailed.rawValue))
                    return
                }
                let encoded = try JSONEncoder().encode(envelope)
                reply(surface as IOSurface, encoded, nil)
            } catch let err as ViewerError {
                reply(nil, nil, NSNumber(value: err.rawValue))
            } catch {
                reply(nil, nil, NSNumber(value: ViewerError.decodeFailed.rawValue))
            }
        }
    }

    /// Dedicated small-thumbnail decoding (`maxPixelSize: 32...256`) inside the sandboxed helper
    /// (`010-thumbnail-strip`, `FR-006`). Uses `kCGImageSourceCreateThumbnailWithTransform: true`
    /// and intentionally skips `applyOrientation` to avoid double rotation (`S2`).
    public func decodeThumbnail(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxPixelSize: Int,
        maxCompressedBytes: Int64,
        maxOutputBytes: Int64,
        reply: @escaping (IOSurface?, Data?, NSNumber?) -> Void
    ) {
        autoreleasepool {
            do {
                let clampedSize = min(max(maxPixelSize, ThumbnailCacheKey.minPixelSize), ThumbnailCacheKey.maxPixelSizeAllowed)
                let data = try readBoundedData(from: fileHandle, maxBytes: maxCompressedBytes)
                let format = try MagicByteSniffer.detect(leadingBytes: data.prefix(64))
                let limits = ResourceLimits(
                    maxPixelCount: ResourceLimits.defaultPixelCount,
                    maxCompressedFileBytes: maxCompressedBytes,
                    maxAnimationStreamBytes: maxOutputBytes
                )
                let opts: [CFString: Any] = [
                    kCGImageSourceShouldCache: false,
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: clampedSize,
                ]
                guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any] else {
                    reply(nil, nil, NSNumber(value: ViewerError.decodeFailed.rawValue))
                    return
                }
                let sourceWidth = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
                let sourceHeight = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
                try OverflowMath.validatePixelCount(width: sourceWidth, height: sourceHeight, limit: limits.maxPixelCount)

                guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else {
                    reply(nil, nil, NSNumber(value: ViewerError.decodeFailed.rawValue))
                    return
                }
                let colorManaged = ImageIODecoder.ensureColorManaged(thumb)
                let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
                let effectiveCS: CGColorSpace = (colorManaged.colorSpace?.model == .rgb) ? colorManaged.colorSpace! : srgb
                let canonicalName = effectiveCS.name.map { $0 as String }
                let envelope = DecodedFrameMetadata(
                    generationID: generationID,
                    format: format,
                    pixelWidth: colorManaged.width,
                    pixelHeight: colorManaged.height,
                    frameCount: max(1, CGImageSourceGetCount(source)),
                    fileSizeBytes: Int64(data.count),
                    exifOrientation: .up,
                    frameDurationSeconds: 0.1,
                    colorSpace: ColorSpacePayload(canonicalName: canonicalName, iccProfileData: nil),
                    declaredPixelFormat: .bgra8
                )
                guard let surface = makeIOSurface(from: colorManaged, envelope: envelope, maxBytes: limits.maxAnimationStreamBytes) else {
                    reply(nil, nil, NSNumber(value: ViewerError.decodeFailed.rawValue))
                    return
                }
                let encoded = try JSONEncoder().encode(envelope)
                reply(surface as IOSurface, encoded, nil)
            } catch let err as ViewerError {
                reply(nil, nil, NSNumber(value: err.rawValue))
            } catch {
                reply(nil, nil, NSNumber(value: ViewerError.decodeFailed.rawValue))
            }
        }
    }

    public func indexArchive(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxEntries: Int,
        sortModeRaw: String,
        reply: @escaping (Data?, NSNumber?) -> Void
    ) {
        autoreleasepool {
            do {
                let mode = NaturalSortMode(rawValue: sortModeRaw) ?? .windowsCompatible
                let result = try ZipArchiveReader.indexArchive(
                    fileHandle: fileHandle,
                    maxEntries: maxEntries,
                    sortMode: mode
                )
                let encoded = try JSONEncoder().encode(result)
                reply(encoded, nil)
            } catch {
                reply(nil, NSNumber(value: Self.mapError(error).rawValue))
            }
        }
    }

    public func decodeArchiveEntry(
        generationID: UInt64,
        fileHandle: FileHandle,
        descriptorData: Data,
        passwordData: Data?,
        frameIndex: Int,
        maxPixelCount: Int64,
        maxOutputBytes: Int64,
        reply: @escaping (IOSurface?, Data?, NSNumber?) -> Void
    ) {
        autoreleasepool {
            do {
                let safeFrameIndex = max(0, frameIndex)
                guard let descriptor = try? JSONDecoder().decode(ArchiveEntryDescriptor.self, from: descriptorData) else {
                    reply(nil, nil, NSNumber(value: ViewerError.decodeFailed.rawValue))
                    return
                }
                let data = try ZipArchiveReader.extractEntryData(
                    fileHandle: fileHandle,
                    descriptor: descriptor,
                    passwordData: passwordData
                )
                let format = try MagicByteSniffer.detect(leadingBytes: data.prefix(64))
                let limits = ResourceLimits(
                    maxPixelCount: maxPixelCount,
                    maxCompressedFileBytes: max(Int64(data.count), 1),
                    maxAnimationStreamBytes: maxOutputBytes
                )
                let (cgImage, envelope) = try decodeCGImageAndEnvelope(
                    data: data,
                    format: format,
                    generationID: generationID,
                    frameIndex: safeFrameIndex,
                    limits: limits
                )
                guard let surface = makeIOSurface(from: cgImage, envelope: envelope, maxBytes: limits.maxAnimationStreamBytes) else {
                    reply(nil, nil, NSNumber(value: ViewerError.decodeFailed.rawValue))
                    return
                }
                let encoded = try JSONEncoder().encode(envelope)
                reply(surface as IOSurface, encoded, nil)
            } catch {
                reply(nil, nil, NSNumber(value: Self.mapError(error).rawValue))
            }
        }
    }

    public func decodeArchiveThumbnail(
        generationID: UInt64,
        fileHandle: FileHandle,
        descriptorData: Data,
        passwordData: Data?,
        maxPixelSize: Int,
        maxOutputBytes: Int64,
        reply: @escaping (IOSurface?, Data?, NSNumber?) -> Void
    ) {
        autoreleasepool {
            do {
                guard let descriptor = try? JSONDecoder().decode(ArchiveEntryDescriptor.self, from: descriptorData) else {
                    reply(nil, nil, NSNumber(value: ViewerError.decodeFailed.rawValue))
                    return
                }
                let clampedSize = min(max(maxPixelSize, ThumbnailCacheKey.minPixelSize), ThumbnailCacheKey.maxPixelSizeAllowed)
                let data = try ZipArchiveReader.extractEntryData(
                    fileHandle: fileHandle,
                    descriptor: descriptor,
                    passwordData: passwordData
                )
                let format = try MagicByteSniffer.detect(leadingBytes: data.prefix(64))
                let limits = ResourceLimits(
                    maxPixelCount: ResourceLimits.defaultPixelCount,
                    maxCompressedFileBytes: max(Int64(data.count), 1),
                    maxAnimationStreamBytes: maxOutputBytes
                )
                let opts: [CFString: Any] = [
                    kCGImageSourceShouldCache: false,
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: clampedSize,
                ]
                guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                      let props = CGImageSourceCopyPropertiesAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any] else {
                    reply(nil, nil, NSNumber(value: ViewerError.decodeFailed.rawValue))
                    return
                }
                let sourceWidth = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
                let sourceHeight = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
                try OverflowMath.validatePixelCount(width: sourceWidth, height: sourceHeight, limit: limits.maxPixelCount)

                guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else {
                    reply(nil, nil, NSNumber(value: ViewerError.decodeFailed.rawValue))
                    return
                }
                let colorManaged = ImageIODecoder.ensureColorManaged(thumb)
                let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
                let effectiveCS: CGColorSpace = (colorManaged.colorSpace?.model == .rgb) ? colorManaged.colorSpace! : srgb
                let canonicalName = effectiveCS.name.map { $0 as String }
                let envelope = DecodedFrameMetadata(
                    generationID: generationID,
                    format: format,
                    pixelWidth: colorManaged.width,
                    pixelHeight: colorManaged.height,
                    frameCount: max(1, CGImageSourceGetCount(source)),
                    fileSizeBytes: Int64(data.count),
                    exifOrientation: .up,
                    frameDurationSeconds: 0.1,
                    colorSpace: ColorSpacePayload(canonicalName: canonicalName, iccProfileData: nil),
                    declaredPixelFormat: .bgra8
                )
                guard let surface = makeIOSurface(from: colorManaged, envelope: envelope, maxBytes: limits.maxAnimationStreamBytes) else {
                    reply(nil, nil, NSNumber(value: ViewerError.decodeFailed.rawValue))
                    return
                }
                let encoded = try JSONEncoder().encode(envelope)
                reply(surface as IOSurface, encoded, nil)
            } catch {
                reply(nil, nil, NSNumber(value: Self.mapError(error).rawValue))
            }
        }
    }

    // MARK: Recognition (`019` contract C7)

    private let recognitions = RunningRecognitions()

    /// Ends what is still running. Called when the connection is closed: nobody waits for the result any more.
    func cancelRecognitions() { recognitions.cancelAll() }

    /// Cancels all recognitions on this connection and replies only after every running task has returned
    /// (`027` R7, T025).
    public func endRecognitions(reply: @escaping () -> Void) {
        let answer = EndRecognitionsAnswer(reply: reply)
        recognitions.cancelAllAndWait {
            answer.reply()
        }
    }

    public func recognizeText(
        generationID: UInt64,
        fileHandle: FileHandle,
        frameIndex: Int,
        descriptorData: Data?,
        passwordData: Data?,
        maxPixelCount: Int64,
        maxCompressedBytes: Int64,
        reply: @escaping (Data?, NSNumber?) -> Void
    ) {
        recognize(fileHandle, frameIndex, descriptorData, passwordData, ResourceLimits(maxPixelCount: maxPixelCount, maxCompressedFileBytes: maxCompressedBytes),
                  maxReply: RecognitionReply.maxBytes, reply) { image in
            try RecognitionReply(generationID: generationID, text: await ImageRecognizer().text(in: image)).encoded()
        }
    }

    public func readQRCodes(
        generationID: UInt64,
        fileHandle: FileHandle,
        frameIndex: Int,
        descriptorData: Data?,
        passwordData: Data?,
        maxPixelCount: Int64,
        maxCompressedBytes: Int64,
        reply: @escaping (Data?, NSNumber?) -> Void
    ) {
        recognize(fileHandle, frameIndex, descriptorData, passwordData, ResourceLimits(maxPixelCount: maxPixelCount, maxCompressedFileBytes: maxCompressedBytes),
                  maxReply: RecognizedCodesReply.maxBytes, reply) { image in
            let found = try await ImageRecognizer().codes(in: image)
            return try RecognizedCodesReply(generationID: generationID, codes: found.codes, unreadableCount: found.unreadable).encoded()
        }
    }

    private func recognize(_ fileHandle: FileHandle, _ frameIndex: Int, _ descriptorData: Data?, _ passwordData: Data?, _ limits: ResourceLimits,
                           maxReply: Int, _ reply: @escaping (Data?, NSNumber?) -> Void, _ read: @escaping @Sendable (CGImage) async throws -> Data) {
        let answer = RecognitionAnswer(reply: reply)
        do {
            let image = try autoreleasepool {
                try recognizedPicture(fileHandle: fileHandle, frameIndex: frameIndex, descriptorData: descriptorData, passwordData: passwordData, limits: limits)
            }
            recognitions.start {
                do {
                    let data = try await read(image.value)
                    guard data.count <= maxReply else { throw ViewerError.fileTooLarge }
                    answer.reply(data, nil)
                } catch {
                    answer.reply(nil, NSNumber(value: (error as? ViewerError ?? .decodeFailed).rawValue))
                }
            }
        } catch {
            reply(nil, NSNumber(value: Self.mapError(error).rawValue))
        }
    }

    /// The picture as it is displayed: decoded again from the file with the same limits, colors, and orientation.
    private func recognizedPicture(fileHandle: FileHandle, frameIndex: Int, descriptorData: Data?, passwordData: Data?,
                                   limits: ResourceLimits) throws -> UncheckedImage {
        let data: Data
        if let descriptorData {
            guard let descriptor = try? JSONDecoder().decode(ArchiveEntryDescriptor.self, from: descriptorData) else { throw ViewerError.decodeFailed }
            data = try ZipArchiveReader.extractEntryData(fileHandle: fileHandle, descriptor: descriptor, passwordData: passwordData)
        } else {
            data = try readBoundedData(from: fileHandle, maxBytes: limits.maxCompressedFileBytes)
        }
        let format = try MagicByteSniffer.detect(leadingBytes: data.prefix(64))
        return UncheckedImage(value: try decodeCGImageAndEnvelope(data: data, format: format, generationID: 0, frameIndex: max(0, frameIndex), limits: limits).0)
    }

    static func mapError(_ error: any Error) -> ViewerError {
        if let viewerError = error as? ViewerError {
            return viewerError
        }
        if let archiveError = error as? ArchiveError {
            return mapArchiveError(archiveError)
        }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            return .fileReadFailed
        }
        return .decodeFailed
    }

    private static func mapArchiveError(_ error: ArchiveError) -> ViewerError {
        switch error {
        case .zipBombExceeded, .tooManyEntries:
            return .pixelLimitExceeded
        default:
            return .decodeFailed
        }
    }

    private func readBoundedData(from handle: FileHandle, maxBytes: Int64) throws -> Data {
        let cap = max(1, min(maxBytes, ResourceLimits.defaultMaxCompressedBytes))
        do {
            try handle.seek(toOffset: 0)
            guard let chunk = try handle.read(upToCount: Int(cap) + 1) else {
                throw ViewerError.decodeFailed
            }
            if Int64(chunk.count) > cap {
                throw ViewerError.fileTooLarge
            }
            return chunk
        } catch let err as ViewerError {
            throw err
        } catch {
            throw ViewerError.fileReadFailed
        }
    }

    private func inspectEnvelope(
        data: Data,
        format: ImageFormat,
        generationID: UInt64,
        frameIndex: Int,
        limits: ResourceLimits
    ) throws -> DecodedFrameMetadata {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, opts as CFDictionary) else {
            throw ViewerError.decodeFailed
        }
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, frameIndex, opts as CFDictionary) as? [CFString: Any] else {
            throw ViewerError.decodeFailed
        }
        let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        try OverflowMath.validatePixelCount(width: width, height: height, limit: limits.maxPixelCount)

        let rawOrientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue
        let orientation = ExifOrientation.from(rawTag: rawOrientation)
        let frameCount = max(1, CGImageSourceGetCount(source))
        let bpc = (props[kCGImagePropertyDepth] as? NSNumber)?.intValue ?? 8
        let colorModel = (props[kCGImagePropertyColorModel] as? String) ?? ""
        let isWide = (props[kCGImagePropertyProfileName] as? String)?.localizedCaseInsensitiveContains("P3") == true
            || colorModel.localizedCaseInsensitiveContains("P3")
        let surfaceFormat = SurfacePixelFormat.recommended(
            isWideGamut: isWide,
            bitsPerComponent: bpc,
            width: width,
            height: height,
            maxBytes: limits.maxAnimationStreamBytes
        )
        let rawDuration = Self.extractFrameDelay(from: props)
        let duration = AnimationTiming.normalizedDuration(rawDuration, fallback: limits.defaultMinFrameDelaySeconds)
        let profileName = props[kCGImagePropertyProfileName] as? String

        return DecodedFrameMetadata(
            generationID: generationID,
            format: format,
            pixelWidth: width,
            pixelHeight: height,
            frameCount: frameCount,
            fileSizeBytes: Int64(data.count),
            exifOrientation: orientation,
            frameDurationSeconds: duration,
            colorSpace: ColorSpacePayload(canonicalName: profileName, iccProfileData: nil),
            declaredPixelFormat: surfaceFormat,
            captureDate: ExifCaptureDate.parse((props[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal]),
            camera: CameraMetadata.parse(
                tiff: props[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
                exif: props[kCGImagePropertyExifDictionary] as? [CFString: Any]
            )
        )
    }

    private func decodeCGImageAndEnvelope(
        data: Data,
        format: ImageFormat,
        generationID: UInt64,
        frameIndex: Int,
        limits: ResourceLimits
    ) throws -> (CGImage, DecodedFrameMetadata) {
        let baseEnvelope = try inspectEnvelope(
            data: data,
            format: format,
            generationID: generationID,
            frameIndex: frameIndex,
            limits: limits
        )
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, opts as CFDictionary),
              let rawImage = CGImageSourceCreateImageAtIndex(source, frameIndex, opts as CFDictionary) else {
            throw ViewerError.decodeFailed
        }
        let colorManaged = ImageIODecoder.ensureColorManaged(rawImage)
        let oriented = ImageIODecoder.applyOrientation(colorManaged, orientation: baseEnvelope.exifOrientation) ?? colorManaged

        // Compute one effective RGB color space for BOTH the IOSurface pixels and the reply envelope (`G1`, `G2`, `T028`).
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let effectiveCS: CGColorSpace = (oriented.colorSpace?.model == .rgb) ? oriented.colorSpace! : srgb
        let canonicalName = effectiveCS.name.map { $0 as String }
        var iccData: Data? = nil
        if let rawICC = effectiveCS.copyICCData() as Data?, rawICC.count <= ColorSpacePayload.maxICCBytes {
            iccData = rawICC
        }
        let isWide = effectiveCS.isWideGamutRGB
        let surfaceFormat = SurfacePixelFormat.recommended(
            isWideGamut: isWide,
            bitsPerComponent: oriented.bitsPerComponent,
            width: oriented.width,
            height: oriented.height,
            maxBytes: limits.maxAnimationStreamBytes
        )
        let finalEnvelope = DecodedFrameMetadata(
            generationID: generationID,
            format: baseEnvelope.format,
            pixelWidth: oriented.width,
            pixelHeight: oriented.height,
            frameCount: baseEnvelope.frameCount,
            fileSizeBytes: baseEnvelope.fileSizeBytes,
            exifOrientation: baseEnvelope.exifOrientation,
            frameDurationSeconds: baseEnvelope.frameDurationSeconds,
            colorSpace: ColorSpacePayload(canonicalName: canonicalName, iccProfileData: iccData),
            declaredPixelFormat: surfaceFormat,
            captureDate: baseEnvelope.captureDate,
            camera: baseEnvelope.camera
        )
        return (oriented, finalEnvelope)
    }

    private static func extractFrameDelay(from props: [CFString: Any]) -> Double? {
        let formatDicts: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
            (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSDelayTime),
        ]
        for (dictKey, unclampedKey, delayKey) in formatDicts {
            if let dict = props[dictKey] as? [CFString: Any] {
                if let unclamped = (dict[unclampedKey] as? NSNumber)?.doubleValue, unclamped > 0 {
                    return unclamped
                }
                if let clamped = (dict[delayKey] as? NSNumber)?.doubleValue, clamped > 0 {
                    return clamped
                }
            }
        }
        return nil
    }

    private func makeIOSurface(
        from image: CGImage,
        envelope: DecodedFrameMetadata,
        maxBytes: Int64
    ) -> IOSurfaceRef? {
        let width = image.width
        let height = image.height
        let bpp = Int(envelope.declaredPixelFormat.bytesPerPixel)
        let (rawBytesPerRow, rowOverflow) = width.multipliedReportingOverflow(by: bpp)
        guard !rowOverflow, rawBytesPerRow > 0 else { return nil }
        // Align row stride to 64 bytes for Apple Silicon Metal IOSurface textures (`_mtlValidateStrideTextureParameters`).
        let strideAlignment = 64
        let remainder = rawBytesPerRow % strideAlignment
        let bytesPerRow = (remainder == 0) ? rawBytesPerRow : (rawBytesPerRow + (strideAlignment - remainder))
        let (allocBytes, allocOverflow) = Int64(bytesPerRow).multipliedReportingOverflow(by: Int64(height))
        guard !allocOverflow, allocBytes > 0, allocBytes <= maxBytes else { return nil }

        let props: [CFString: Any] = [
            kIOSurfaceWidth: width,
            kIOSurfaceHeight: height,
            kIOSurfaceBytesPerElement: bpp,
            kIOSurfaceBytesPerRow: bytesPerRow,
            kIOSurfacePixelFormat: envelope.declaredPixelFormat.osType,
        ]
        guard let surface = IOSurfaceCreate(props as CFDictionary) else { return nil }

        IOSurfaceLock(surface, [], nil)
        defer { IOSurfaceUnlock(surface, [], nil) }

        let baseAddress = IOSurfaceGetBaseAddress(surface)
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let targetCS: CGColorSpace = (image.colorSpace?.model == .rgb) ? image.colorSpace! : srgb
        let bpc = (envelope.declaredPixelFormat == .rgba16Half) ? 16 : 8
        let bitmapInfo: UInt32
        if envelope.declaredPixelFormat == .rgba16Half {
            bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
                | CGBitmapInfo.floatComponents.rawValue
                | CGBitmapInfo.byteOrder16Little.rawValue
        } else {
            bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue
        }
        guard let ctx = CGContext(
            data: baseAddress,
            width: width,
            height: height,
            bitsPerComponent: bpc,
            bytesPerRow: IOSurfaceGetBytesPerRow(surface),
            space: targetCS,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return surface
    }
}

/// `CGImage` never changes after it was made.
private struct UncheckedImage: @unchecked Sendable { let value: CGImage }

/// The reply block of an XPC call may be called from any thread, once.
private struct RecognitionAnswer: @unchecked Sendable { let reply: (Data?, NSNumber?) -> Void }

/// The reply block of `endRecognitions` may be called from any thread, once.
private struct EndRecognitionsAnswer: @unchecked Sendable { let reply: () -> Void }

/// The recognitions of one connection.
private final class RunningRecognitions: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [UUID: Task<Void, Never>] = [:]

    func start(_ work: @escaping @Sendable () async -> Void) {
        let id = UUID()
        lock.withLock {
            tasks[id] = Task.detached(priority: .userInitiated) { [weak self] in
                await work()
                self?.end(id)
            }
        }
    }

    private func end(_ id: UUID) { lock.withLock { tasks[id] = nil } }

    func cancelAll() { lock.withLock { for task in tasks.values { task.cancel() } } }

    func cancelAllAndWait(completion: @escaping @Sendable () -> Void) {
        let running = lock.withLock {
            let values = Array(tasks.values)
            for task in values { task.cancel() }
            return values
        }
        guard !running.isEmpty else {
            completion()
            return
        }
        Task.detached(priority: .userInitiated) {
            for task in running {
                await task.value
            }
            completion()
        }
    }
}
