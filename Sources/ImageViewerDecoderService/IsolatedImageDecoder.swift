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
        decodeFrame(
            generationID: generationID,
            fileHandle: fileHandle,
            frameIndex: frameIndex,
            maxPixelCount: maxPixelCount,
            maxCompressedBytes: maxCompressedBytes,
            maxOutputBytes: maxOutputBytes,
            decodeToHDR: true,
            reply: reply
        )
    }

    public func decodeFrame(
        generationID: UInt64,
        fileHandle: FileHandle,
        frameIndex: Int,
        maxPixelCount: Int64,
        maxCompressedBytes: Int64,
        maxOutputBytes: Int64,
        decodeToHDR: Bool,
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
                    limits: limits,
                    decodeToHDR: decodeToHDR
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
                    kCGImageSourceDecodeRequest: kCGImageSourceDecodeToSDR,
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
                let thumbIsWide = colorManaged.colorSpace.map {
                    $0.model != .rgb || $0.isWideGamutRGB || CGColorSpaceUsesExtendedRange($0) || CGColorSpaceUsesITUR_2100TF($0)
                } ?? false
                let canonicalName = Self.canonicalSurfaceColorSpaceName(for: .bgra8, isWideGamut: thumbIsWide)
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
        decodeArchiveEntry(
            generationID: generationID,
            fileHandle: fileHandle,
            descriptorData: descriptorData,
            passwordData: passwordData,
            frameIndex: frameIndex,
            maxPixelCount: maxPixelCount,
            maxOutputBytes: maxOutputBytes,
            decodeToHDR: true,
            reply: reply
        )
    }

    public func decodeArchiveEntry(
        generationID: UInt64,
        fileHandle: FileHandle,
        descriptorData: Data,
        passwordData: Data?,
        frameIndex: Int,
        maxPixelCount: Int64,
        maxOutputBytes: Int64,
        decodeToHDR: Bool,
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
                    limits: limits,
                    decodeToHDR: decodeToHDR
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
                    kCGImageSourceDecodeRequest: kCGImageSourceDecodeToSDR,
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
                let thumbIsWide = colorManaged.colorSpace.map {
                    $0.model != .rgb || $0.isWideGamutRGB || CGColorSpaceUsesExtendedRange($0) || CGColorSpaceUsesITUR_2100TF($0)
                } ?? false
                let canonicalName = Self.canonicalSurfaceColorSpaceName(for: .bgra8, isWideGamut: thumbIsWide)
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
        guard width > 0, height > 0 else {
            throw ViewerError.decodeFailed
        }
        try OverflowMath.validatePixelCount(width: width, height: height, limit: limits.maxPixelCount)

        let rawOrientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue
        let orientation = ExifOrientation.from(rawTag: rawOrientation)
        let frameCount = max(1, CGImageSourceGetCount(source))
        let bpc = (props[kCGImagePropertyDepth] as? NSNumber)?.intValue ?? 8
        let colorProfile = Self.inspectColorProfile(source: source, frameIndex: frameIndex, format: format, props: props, decodedImage: nil, sourceData: data)
        guard let surfaceFormat = SurfacePixelFormat.recommended(
            isWideGamut: colorProfile.isWideGamut,
            isHDR: colorProfile.dynamicRange.isHDR,
            bitsPerComponent: bpc,
            width: width,
            height: height,
            maxBytes: limits.maxAnimationStreamBytes
        ) else {
            throw ViewerError.pixelLimitExceeded
        }
        let canonicalName = Self.canonicalSurfaceColorSpaceName(for: surfaceFormat, isWideGamut: colorProfile.isWideGamut)
        let rawDuration = Self.extractFrameDelay(from: props)
        let duration = AnimationTiming.normalizedDuration(rawDuration, fallback: limits.defaultMinFrameDelaySeconds)

        return DecodedFrameMetadata(
            generationID: generationID,
            format: format,
            pixelWidth: width,
            pixelHeight: height,
            frameCount: frameCount,
            fileSizeBytes: Int64(data.count),
            exifOrientation: orientation,
            frameDurationSeconds: duration,
            colorSpace: ColorSpacePayload(canonicalName: canonicalName, iccProfileData: nil),
            declaredPixelFormat: surfaceFormat,
            captureDate: ExifCaptureDate.parse((props[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal]),
            camera: CameraMetadata.parse(
                tiff: props[kCGImagePropertyTIFFDictionary] as? [CFString: Any],
                exif: props[kCGImagePropertyExifDictionary] as? [CFString: Any]
            ),
            colorProfile: colorProfile
        )
    }

    private func decodeCGImageAndEnvelope(
        data: Data,
        format: ImageFormat,
        generationID: UInt64,
        frameIndex: Int,
        limits: ResourceLimits,
        decodeToHDR: Bool = true
    ) throws -> (CGImage, DecodedFrameMetadata) {
        let baseEnvelope = try inspectEnvelope(
            data: data,
            format: format,
            generationID: generationID,
            frameIndex: frameIndex,
            limits: limits
        )
        let decodeOpts: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
            kCGImageSourceDecodeRequest: decodeToHDR ? kCGImageSourceDecodeToHDR : kCGImageSourceDecodeToSDR,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let rawImage = CGImageSourceCreateImageAtIndex(source, frameIndex, decodeOpts as CFDictionary) else {
            throw ViewerError.decodeFailed
        }
        let props = (CGImageSourceCopyPropertiesAtIndex(source, frameIndex, [kCGImageSourceShouldCache: false] as CFDictionary) as? [CFString: Any]) ?? [:]
        let colorManaged = ImageIODecoder.ensureColorManaged(rawImage)
        let oriented = ImageIODecoder.applyOrientation(colorManaged, orientation: baseEnvelope.exifOrientation) ?? colorManaged

        let resolvedProfile = Self.inspectColorProfile(
            source: source,
            frameIndex: frameIndex,
            format: format,
            props: props,
            decodedImage: colorManaged,
            sourceData: data
        )
        // Preserve `.hdrGainMap` classification even when re-decoded to SDR so HDR toggle knows to re-decode.
        let finalDynamicRange: DynamicRangeKind = (baseEnvelope.colorProfile?.dynamicRange == .hdrGainMap)
            ? .hdrGainMap
            : resolvedProfile.dynamicRange
        let finalHeadroom: Double? = resolvedProfile.contentHeadroom ?? baseEnvelope.colorProfile?.contentHeadroom
        let finalProfile = ColorProfileMetadata(
            displayName: resolvedProfile.displayName,
            origin: resolvedProfile.origin,
            dynamicRange: finalDynamicRange,
            bitsPerComponent: max(resolvedProfile.bitsPerComponent, baseEnvelope.colorProfile?.bitsPerComponent ?? colorManaged.bitsPerComponent),
            isWideGamut: resolvedProfile.isWideGamut || finalDynamicRange.isWideGamut,
            contentHeadroom: finalHeadroom
        )

        guard oriented.width > 0, oriented.height > 0 else {
            throw ViewerError.decodeFailed
        }
        let sourceBPC = max(finalProfile.bitsPerComponent, oriented.bitsPerComponent)
        guard let surfaceFormat = SurfacePixelFormat.recommended(
            isWideGamut: finalProfile.isWideGamut,
            isHDR: finalProfile.dynamicRange.isHDR,
            bitsPerComponent: sourceBPC,
            width: oriented.width,
            height: oriented.height,
            maxBytes: limits.maxAnimationStreamBytes
        ) else {
            throw ViewerError.pixelLimitExceeded
        }
        // Canonical named surface (`extendedLinearDisplayP3`, `displayP3`, or `sRGB`) with `iccProfileData = nil` (`M6`).
        let canonicalName = Self.canonicalSurfaceColorSpaceName(for: surfaceFormat, isWideGamut: finalProfile.isWideGamut)
        let finalEnvelope = DecodedFrameMetadata(
            generationID: generationID,
            format: baseEnvelope.format,
            pixelWidth: oriented.width,
            pixelHeight: oriented.height,
            frameCount: baseEnvelope.frameCount,
            fileSizeBytes: baseEnvelope.fileSizeBytes,
            exifOrientation: baseEnvelope.exifOrientation,
            frameDurationSeconds: baseEnvelope.frameDurationSeconds,
            colorSpace: ColorSpacePayload(canonicalName: canonicalName, iccProfileData: nil),
            declaredPixelFormat: surfaceFormat,
            captureDate: baseEnvelope.captureDate,
            camera: baseEnvelope.camera,
            colorProfile: finalProfile
        )
        return (oriented, finalEnvelope)
    }

    static func canonicalSurfaceColorSpaceName(for format: SurfacePixelFormat, isWideGamut: Bool) -> String {
        switch format {
        case .rgba16Half:
            return CGColorSpace.extendedLinearDisplayP3 as String
        case .bgra8, .rgb10a2Packed:
            return (isWideGamut ? CGColorSpace.displayP3 : CGColorSpace.sRGB) as String
        }
    }

    private static func hasGainMapAuxiliaryData(source: CGImageSource, frameIndex: Int) -> Bool {
        if CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, frameIndex, kCGImageAuxiliaryDataTypeHDRGainMap) != nil {
            return true
        }
        if CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, frameIndex, kCGImageAuxiliaryDataTypeISOGainMap) != nil {
            return true
        }
        return false
    }

    static func inspectColorProfile(
        source: CGImageSource,
        frameIndex: Int,
        format: ImageFormat,
        props: [CFString: Any],
        decodedImage: CGImage?,
        sourceData: Data
    ) -> ColorProfileMetadata {
        let bpc = max(
            1,
            min(32, (props[kCGImagePropertyDepth] as? NSNumber)?.intValue ?? decodedImage?.bitsPerComponent ?? 8)
        )
        let hasGainMap = hasGainMapAuxiliaryData(source: source, frameIndex: frameIndex)
        let isLinearHDRFormat = (format == .exr || format == .hdr)
        let profileNameProp = (props[kCGImagePropertyProfileName] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let colorModelProp = (props[kCGImagePropertyColorModel] as? String) ?? ""
        let rawHeadroom: Double? = decodedImage.flatMap {
            let h = Double($0.contentHeadroom)
            return (h.isFinite && h > 1.0) ? h : nil
        }

        if let cs = decodedImage?.colorSpace {
            // Check ICC byte cap & validity before trusting profile (`FR-008`, `SC-005`).
            if let rawICC = cs.copyICCData() as Data? {
                if rawICC.count > ColorSpacePayload.maxICCBytes || CGColorSpace(iccData: rawICC as CFData) == nil {
                    return ColorProfileMetadata(
                        displayName: "sRGB",
                        origin: .invalidFallbackSRGB,
                        dynamicRange: .sdrStandard,
                        bitsPerComponent: bpc,
                        isWideGamut: false,
                        contentHeadroom: nil
                    )
                }
            }

            let isHDRCS = CGColorSpaceUsesITUR_2100TF(cs) || CGColorSpaceUsesExtendedRange(cs)
            let isHDR = hasGainMap || isLinearHDRFormat || isHDRCS || (rawHeadroom != nil)
            let deviceRGBName = CGColorSpaceCreateDeviceRGB().name

            // Non-RGB color models (`CMYK`, `Grayscale`, `Lab`) convert into wide-gamut Display P3 (`FR-005`).
            if cs.model != .rgb {
                let modelFallback: String
                switch cs.model {
                case .cmyk: modelFallback = "CMYK"
                case .monochrome: modelFallback = "Grayscale"
                case .lab: modelFallback = "Lab"
                default: modelFallback = "Display P3"
                }
                let rawName = profileNameProp ?? (cs.name as String?) ?? modelFallback
                let dynamicRange: DynamicRangeKind = hasGainMap ? .hdrGainMap : (isLinearHDRFormat ? .hdrLinearOrTransfer : .sdrWideGamut)
                return ColorProfileMetadata(
                    displayName: ColorProfileMetadata.sanitizeDisplayName(rawName, fallback: modelFallback),
                    origin: .convertedFromNonRGB,
                    dynamicRange: dynamicRange,
                    bitsPerComponent: bpc,
                    isWideGamut: true,
                    contentHeadroom: rawHeadroom
                )
            }

            // Untagged / DeviceRGB with no ICC falls back safely to sRGB (`FR-002`).
            if (cs.name == nil || cs.name == deviceRGBName) && cs.copyICCData() == nil && !isHDR {
                return ColorProfileMetadata(
                    displayName: "sRGB",
                    origin: .untaggedFallbackSRGB,
                    dynamicRange: .sdrStandard,
                    bitsPerComponent: bpc,
                    isWideGamut: false,
                    contentHeadroom: nil
                )
            }

            let isWide = isHDR || cs.isWideGamutRGB
            let dynamicRange: DynamicRangeKind
            if hasGainMap {
                dynamicRange = .hdrGainMap
            } else if isLinearHDRFormat || isHDRCS || (rawHeadroom != nil) {
                dynamicRange = .hdrLinearOrTransfer
            } else if isWide {
                dynamicRange = .sdrWideGamut
            } else {
                dynamicRange = .sdrStandard
            }

            let rawName = friendlyColorSpaceName(cs: cs, profileNameProp: profileNameProp)
            let origin: ColorProfileOrigin
            if (cs.name == CGColorSpace.sRGB) && (profileNameProp == nil || profileNameProp?.isEmpty == true) && !hasGainMap && !isLinearHDRFormat {
                origin = .untaggedFallbackSRGB
            } else {
                origin = .embedded
            }
            return ColorProfileMetadata(
                displayName: rawName,
                origin: origin,
                dynamicRange: dynamicRange,
                bitsPerComponent: bpc,
                isWideGamut: isWide,
                contentHeadroom: rawHeadroom
            )
        }

        // Metadata-only path (`inspectEnvelope`, `decodedImage == nil`).
        let isNonRGB = colorModelProp.localizedCaseInsensitiveContains("CMYK")
            || colorModelProp.localizedCaseInsensitiveContains("Gray")
            || colorModelProp.localizedCaseInsensitiveContains("Lab")
        let lowerProfile = (profileNameProp ?? "").lowercased()
        let isWideByName = lowerProfile.contains("p3")
            || lowerProfile.contains("adobe")
            || lowerProfile.contains("prophoto")
            || lowerProfile.contains("romm")
            || lowerProfile.contains("2020")
            || lowerProfile.contains("2100")
            || isNonRGB
        let isHDR = hasGainMap || isLinearHDRFormat || lowerProfile.contains("pq") || lowerProfile.contains("hlg")
        let dynamicRange: DynamicRangeKind
        if hasGainMap {
            dynamicRange = .hdrGainMap
        } else if isLinearHDRFormat || lowerProfile.contains("pq") || lowerProfile.contains("hlg") {
            dynamicRange = .hdrLinearOrTransfer
        } else if isWideByName {
            dynamicRange = .sdrWideGamut
        } else {
            dynamicRange = .sdrStandard
        }

        if isNonRGB {
            let modelFallback = colorModelProp.localizedCaseInsensitiveContains("CMYK") ? "CMYK"
                : colorModelProp.localizedCaseInsensitiveContains("Gray") ? "Grayscale" : "Lab"
            return ColorProfileMetadata(
                displayName: ColorProfileMetadata.sanitizeDisplayName(profileNameProp ?? modelFallback, fallback: modelFallback),
                origin: .convertedFromNonRGB,
                dynamicRange: dynamicRange,
                bitsPerComponent: bpc,
                isWideGamut: true,
                contentHeadroom: nil
            )
        }

        if (profileNameProp == nil || profileNameProp?.isEmpty == true) && !isHDR {
            return ColorProfileMetadata(
                displayName: "sRGB",
                origin: .untaggedFallbackSRGB,
                dynamicRange: .sdrStandard,
                bitsPerComponent: bpc,
                isWideGamut: false,
                contentHeadroom: nil
            )
        }

        return ColorProfileMetadata(
            displayName: ColorProfileMetadata.sanitizeDisplayName(profileNameProp ?? (isWideByName ? "Display P3" : "sRGB")),
            origin: .embedded,
            dynamicRange: dynamicRange,
            bitsPerComponent: bpc,
            isWideGamut: isWideByName || isHDR,
            contentHeadroom: nil
        )
    }

    private static func friendlyColorSpaceName(cs: CGColorSpace, profileNameProp: String?) -> String {
        if let prop = profileNameProp, !prop.isEmpty {
            return ColorProfileMetadata.sanitizeDisplayName(prop)
        }
        guard let name = cs.name else {
            return cs.isWideGamutRGB ? "Custom Wide Gamut" : "Custom ICC"
        }
        switch name {
        case CGColorSpace.sRGB: return "sRGB"
        case CGColorSpace.linearSRGB: return "Linear sRGB"
        case CGColorSpace.extendedLinearSRGB: return "Extended Linear sRGB"
        case CGColorSpace.displayP3: return "Display P3"
        case CGColorSpace.displayP3_PQ: return "Display P3 PQ"
        case CGColorSpace.displayP3_HLG: return "Display P3 HLG"
        case CGColorSpace.extendedLinearDisplayP3: return "Extended Linear Display P3"
        case CGColorSpace.adobeRGB1998: return "Adobe RGB (1998)"
        case CGColorSpace.rommrgb: return "ProPhoto RGB"
        case CGColorSpace.itur_2020: return "Rec. 2020"
        case CGColorSpace.itur_2100_PQ: return "Rec. 2100 PQ"
        case CGColorSpace.itur_2100_HLG: return "Rec. 2100 HLG"
        default:
            return ColorProfileMetadata.sanitizeDisplayName(name as String)
        }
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
        let targetCS: CGColorSpace
        if let name = envelope.colorSpace.canonicalName, let named = CGColorSpace(name: name as CFString) {
            targetCS = named
        } else {
            targetCS = (image.colorSpace?.model == .rgb) ? image.colorSpace! : srgb
        }
        if envelope.declaredPixelFormat == .rgb10a2Packed {
            return nil
        }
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

    // MARK: - WebM Container Inspection & Cluster Demuxing (022, C1, FR-008)

    public func inspectWebM(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxFileSizeBytes: Int64,
        maxElements: Int64,
        reply: @escaping (Data?, NSNumber?) -> Void
    ) {
        _ = generationID
        autoreleasepool {
            do {
                let clampedFile = min(UInt64(max(0, maxFileSizeBytes)), WebMParserLimits.maxFileSizeBytes)
                let clampedElems = min(max(1, Int(clamping: maxElements)), WebMParserLimits.maxElementsPerCall)
                let metadata = try WebMContainerParser.inspect(
                    fileHandle: fileHandle,
                    maxFileSizeBytes: clampedFile,
                    maxElements: clampedElems
                )
                let encoded = try JSONEncoder().encode(metadata)
                reply(encoded, nil)
            } catch let err as ViewerError {
                reply(nil, NSNumber(value: err.rawValue))
            } catch {
                reply(nil, NSNumber(value: ViewerError.decodeFailed.rawValue))
            }
        }
    }

    public func readWebMClusterPackets(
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
    ) {
        _ = generationID
        autoreleasepool {
            do {
                let clampedCluster = min(max(1, Int(clamping: maxClusterBytes)), WebMParserLimits.maxClusterBufferBytes)
                let clampedFrame = min(max(1, Int(clamping: maxFrameBytes)), WebMParserLimits.maxFrameBytes)
                let clampedElems = min(max(1, Int(clamping: maxElements)), WebMParserLimits.maxElementsPerCall)
                let packets = try WebMContainerParser.readClusterPackets(
                    fileHandle: fileHandle,
                    clusterOffset: clusterOffset,
                    videoTrackNumber: videoTrackNumber,
                    alphaMode: alphaMode,
                    timecodeScaleNanoseconds: timecodeScaleNanoseconds,
                    maxClusterBytes: clampedCluster,
                    maxFrameBytes: clampedFrame,
                    maxElements: clampedElems
                )
                let encoded = try packets.encodeBinary()
                reply(encoded, nil)
            } catch let err as ViewerError {
                reply(nil, NSNumber(value: err.rawValue))
            } catch {
                reply(nil, NSNumber(value: ViewerError.decodeFailed.rawValue))
            }
        }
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
