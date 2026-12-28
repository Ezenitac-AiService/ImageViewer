import Foundation
import IOSurface
import ImageViewerCore

/// Narrow transport abstraction enabling deterministic fault-injection testing of
/// `IsolatedDecoderClient` without mocking owned domain logic (`Constitution IV`).
public protocol DecoderXPCTransport: AnyObject, Sendable {
    func inspectMetadata(
        generationID: UInt64,
        fileHandle: FileHandle,
        limits: ResourceLimits
    ) async throws -> DecodedFrameMetadata

    func decodeFrame(
        generationID: UInt64,
        fileHandle: FileHandle,
        frameIndex: Int,
        limits: ResourceLimits
    ) async throws -> IsolatedDecodedFrame

    func decodeThumbnail(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxPixelSize: Int,
        limits: ResourceLimits
    ) async throws -> IsolatedDecodedFrame

    func indexArchive(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxEntries: Int,
        sortMode: NaturalSortMode
    ) async throws -> ArchiveIndexResult

    func decodeArchiveEntry(
        generationID: UInt64,
        fileHandle: FileHandle,
        descriptor: ArchiveEntryDescriptor,
        passwordData: Data?,
        frameIndex: Int,
        limits: ResourceLimits
    ) async throws -> IsolatedDecodedFrame

    func decodeArchiveThumbnail(
        generationID: UInt64,
        fileHandle: FileHandle,
        descriptor: ArchiveEntryDescriptor,
        passwordData: Data?,
        maxPixelSize: Int,
        limits: ResourceLimits
    ) async throws -> IsolatedDecodedFrame

    func recognizeText(
        generationID: UInt64,
        fileHandle: FileHandle,
        source: RecognitionSource,
        limits: ResourceLimits
    ) async throws -> RecognitionReply

    func readCodes(
        generationID: UInt64,
        fileHandle: FileHandle,
        source: RecognitionSource,
        limits: ResourceLimits
    ) async throws -> RecognizedCodesReply

    /// Closes the connection. The next request opens a new one.
    func invalidate() async

    /// Closes the connection for good: a request that has not started yet opens none (`019` T172).
    func end() async
}

extension DecoderXPCTransport {
    public func end() async { await invalidate() }

    /// A transport that only decodes.
    public func recognizeText(generationID: UInt64, fileHandle: FileHandle, source: RecognitionSource, limits: ResourceLimits) async throws -> RecognitionReply {
        throw ViewerError.helperUnavailable
    }
    public func readCodes(generationID: UInt64, fileHandle: FileHandle, source: RecognitionSource, limits: ResourceLimits) async throws -> RecognizedCodesReply {
        throw ViewerError.helperUnavailable
    }
}

/// Validated frame payload returned across the isolated decoder boundary.
public struct IsolatedDecodedFrame: @unchecked Sendable {
    public let surface: IOSurfaceRef
    public let metadata: DecodedFrameMetadata
    /// The file as it was when this frame was read, to recognize text only in the picture that is seen (`019` C7).
    public internal(set) var file: FileSnapshot?
    /// Which frame of an animated image this is.
    public internal(set) var frameIndex = 0

    public init(surface: IOSurfaceRef, metadata: DecodedFrameMetadata) {
        self.surface = surface
        self.metadata = metadata
    }
}

/// Live `NSXPCConnection`-backed transport to the embedded `DecoderService.xpc` helper.
public final class LiveNSXPCTransport: DecoderXPCTransport, @unchecked Sendable {
    public static let serviceName = "com.ezenitac.imageviewer.DecoderService"
    public static let maxArchiveIndexBytes = 32 * 1_024 * 1_024

    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private var hasEnded = false

    public init() {}

    var isConnected: Bool { lock.withLock { connection != nil } }

    /// `nil` once the transport has ended.
    fileprivate func activeConnection(onInvalidate: @escaping @Sendable () -> Void) -> NSXPCConnection? {
        lock.lock()
        defer { lock.unlock() }
        guard !hasEnded else { return nil }
        if let existing = connection {
            return existing
        }
        let conn = NSXPCConnection(serviceName: Self.serviceName)
        conn.remoteObjectInterface = DecoderXPCInterface.make()
        conn.invalidationHandler = { [weak self] in
            self?.clearConnection()
            onInvalidate()
        }
        conn.interruptionHandler = { [weak self] in
            self?.clearConnection()
            onInvalidate()
        }
        conn.resume()
        connection = conn
        return conn
    }

    private func clearConnection() {
        lock.lock()
        connection = nil
        lock.unlock()
    }

    private func takeConnection() -> NSXPCConnection? {
        lock.lock()
        defer { lock.unlock() }
        let current = connection
        connection = nil
        return current
    }

    public func invalidate() async {
        takeConnection()?.invalidate()
    }

    public func end() async {
        lock.withLock { hasEnded = true }
        takeConnection()?.invalidate()
    }

    public func inspectMetadata(
        generationID: UInt64,
        fileHandle: FileHandle,
        limits: ResourceLimits
    ) async throws -> DecodedFrameMetadata {
        try await withCheckedThrowingContinuation { continuation in
            let conn = activeConnection {}
            let guardBox = ReplyGuard()
            guard let proxy = conn?.remoteObjectProxyWithErrorHandler({ _ in
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.helperCrashed)
            }) as? ImageViewerDecoderXPCProtocol else {
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.helperUnavailable)
                return
            }

            proxy.inspectMetadata(
                generationID: generationID,
                fileHandle: fileHandle,
                maxPixelCount: limits.maxPixelCount,
                maxCompressedBytes: limits.maxCompressedFileBytes
            ) { data, errorCode in
                guard guardBox.tryFinish() else { return }
                if let code = errorCode?.intValue, let err = ViewerError(rawValue: code) {
                    continuation.resume(throwing: err)
                    return
                }
                guard let data, data.count <= ColorSpacePayload.maxICCBytes + 16_384,
                      let decoded = try? JSONDecoder().decode(DecodedFrameMetadata.self, from: data),
                      decoded.generationID == generationID else {
                    continuation.resume(throwing: ViewerError.decodeFailed)
                    return
                }
                continuation.resume(returning: decoded)
            }
        }
    }

    public func decodeFrame(
        generationID: UInt64,
        fileHandle: FileHandle,
        frameIndex: Int,
        limits: ResourceLimits
    ) async throws -> IsolatedDecodedFrame {
        try await withCheckedThrowingContinuation { continuation in
            let conn = activeConnection {}
            let guardBox = ReplyGuard()
            guard let proxy = conn?.remoteObjectProxyWithErrorHandler({ _ in
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.helperCrashed)
            }) as? ImageViewerDecoderXPCProtocol else {
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.helperUnavailable)
                return
            }

            proxy.decodeFrame(
                generationID: generationID,
                fileHandle: fileHandle,
                frameIndex: frameIndex,
                maxPixelCount: limits.maxPixelCount,
                maxCompressedBytes: limits.maxCompressedFileBytes,
                maxOutputBytes: limits.maxAnimationStreamBytes
            ) { surface, data, errorCode in
                guard guardBox.tryFinish() else { return }
                if let code = errorCode?.intValue, let err = ViewerError(rawValue: code) {
                    continuation.resume(throwing: err)
                    return
                }
                guard let surface,
                      let data, data.count <= ColorSpacePayload.maxICCBytes + 16_384,
                      let decoded = try? JSONDecoder().decode(DecodedFrameMetadata.self, from: data),
                      decoded.generationID == generationID else {
                    continuation.resume(throwing: ViewerError.decodeFailed)
                    return
                }
                do {
                    try IOSurfaceValidator.validate(
                        surface: surface as IOSurfaceRef,
                        expectedWidth: decoded.pixelWidth,
                        expectedHeight: decoded.pixelHeight,
                        declaredFormat: decoded.declaredPixelFormat,
                        colorSpace: decoded.colorSpace,
                        limits: limits
                    )
                    continuation.resume(returning: IsolatedDecodedFrame(surface: surface as IOSurfaceRef, metadata: decoded))
                } catch let err as ViewerError {
                    continuation.resume(throwing: err)
                } catch {
                    continuation.resume(throwing: ViewerError.decodeFailed)
                }
            }
        }
    }

    public func decodeThumbnail(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxPixelSize: Int,
        limits: ResourceLimits
    ) async throws -> IsolatedDecodedFrame {
        try await withCheckedThrowingContinuation { continuation in
            let conn = activeConnection {}
            let guardBox = ReplyGuard()
            guard let proxy = conn?.remoteObjectProxyWithErrorHandler({ _ in
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.helperCrashed)
            }) as? ImageViewerDecoderXPCProtocol else {
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.helperUnavailable)
                return
            }

            proxy.decodeThumbnail(
                generationID: generationID,
                fileHandle: fileHandle,
                maxPixelSize: maxPixelSize,
                maxCompressedBytes: limits.maxCompressedFileBytes,
                maxOutputBytes: limits.maxAnimationStreamBytes
            ) { surface, data, errorCode in
                guard guardBox.tryFinish() else { return }
                if let code = errorCode?.intValue, let err = ViewerError(rawValue: code) {
                    continuation.resume(throwing: err)
                    return
                }
                guard let surface,
                      let data, data.count <= ColorSpacePayload.maxICCBytes + 16_384,
                      let decoded = try? JSONDecoder().decode(DecodedFrameMetadata.self, from: data),
                      decoded.generationID == generationID else {
                    continuation.resume(throwing: ViewerError.decodeFailed)
                    return
                }
                do {
                    try IOSurfaceValidator.validate(
                        surface: surface as IOSurfaceRef,
                        expectedWidth: decoded.pixelWidth,
                        expectedHeight: decoded.pixelHeight,
                        declaredFormat: decoded.declaredPixelFormat,
                        colorSpace: decoded.colorSpace,
                        limits: limits
                    )
                    continuation.resume(returning: IsolatedDecodedFrame(surface: surface as IOSurfaceRef, metadata: decoded))
                } catch let err as ViewerError {
                    continuation.resume(throwing: err)
                } catch {
                    continuation.resume(throwing: ViewerError.decodeFailed)
                }
            }
        }
    }

    public func indexArchive(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxEntries: Int,
        sortMode: NaturalSortMode
    ) async throws -> ArchiveIndexResult {
        try await withCheckedThrowingContinuation { continuation in
            let conn = activeConnection {}
            let guardBox = ReplyGuard()
            guard let proxy = conn?.remoteObjectProxyWithErrorHandler({ _ in
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.helperCrashed)
            }) as? ImageViewerDecoderXPCProtocol else {
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.helperUnavailable)
                return
            }

            proxy.indexArchive(
                generationID: generationID,
                fileHandle: fileHandle,
                maxEntries: maxEntries,
                sortModeRaw: sortMode.rawValue
            ) { data, errorCode in
                guard guardBox.tryFinish() else { return }
                if let code = errorCode?.intValue, let err = ViewerError(rawValue: code) {
                    continuation.resume(throwing: err)
                    return
                }
                guard let data, data.count <= Self.maxArchiveIndexBytes,
                      let decoded = try? JSONDecoder().decode(ArchiveIndexResult.self, from: data) else {
                    continuation.resume(throwing: ViewerError.helperCrashed)
                    return
                }
                continuation.resume(returning: decoded)
            }
        }
    }

    public func decodeArchiveEntry(
        generationID: UInt64,
        fileHandle: FileHandle,
        descriptor: ArchiveEntryDescriptor,
        passwordData: Data?,
        frameIndex: Int,
        limits: ResourceLimits
    ) async throws -> IsolatedDecodedFrame {
        let descriptorData = try JSONEncoder().encode(descriptor)
        return try await withCheckedThrowingContinuation { continuation in
            let conn = activeConnection {}
            let guardBox = ReplyGuard()
            guard let proxy = conn?.remoteObjectProxyWithErrorHandler({ _ in
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.helperCrashed)
            }) as? ImageViewerDecoderXPCProtocol else {
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.helperUnavailable)
                return
            }

            proxy.decodeArchiveEntry(
                generationID: generationID,
                fileHandle: fileHandle,
                descriptorData: descriptorData,
                passwordData: passwordData,
                frameIndex: frameIndex,
                maxPixelCount: limits.maxPixelCount,
                maxOutputBytes: limits.maxAnimationStreamBytes
            ) { surface, data, errorCode in
                guard guardBox.tryFinish() else { return }
                if let code = errorCode?.intValue, let err = ViewerError(rawValue: code) {
                    continuation.resume(throwing: err)
                    return
                }
                guard let surface,
                      let data, data.count <= ColorSpacePayload.maxICCBytes + 16_384,
                      let decoded = try? JSONDecoder().decode(DecodedFrameMetadata.self, from: data),
                      decoded.generationID == generationID else {
                    continuation.resume(throwing: ViewerError.helperCrashed)
                    return
                }
                do {
                    try IOSurfaceValidator.validate(
                        surface: surface as IOSurfaceRef,
                        expectedWidth: decoded.pixelWidth,
                        expectedHeight: decoded.pixelHeight,
                        declaredFormat: decoded.declaredPixelFormat,
                        colorSpace: decoded.colorSpace,
                        limits: limits
                    )
                    continuation.resume(returning: IsolatedDecodedFrame(surface: surface as IOSurfaceRef, metadata: decoded))
                } catch {
                    continuation.resume(throwing: ViewerError.helperCrashed)
                }
            }
        }
    }

    public func decodeArchiveThumbnail(
        generationID: UInt64,
        fileHandle: FileHandle,
        descriptor: ArchiveEntryDescriptor,
        passwordData: Data?,
        maxPixelSize: Int,
        limits: ResourceLimits
    ) async throws -> IsolatedDecodedFrame {
        let descriptorData = try JSONEncoder().encode(descriptor)
        return try await withCheckedThrowingContinuation { continuation in
            let conn = activeConnection {}
            let guardBox = ReplyGuard()
            guard let proxy = conn?.remoteObjectProxyWithErrorHandler({ _ in
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.helperCrashed)
            }) as? ImageViewerDecoderXPCProtocol else {
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.helperUnavailable)
                return
            }

            proxy.decodeArchiveThumbnail(
                generationID: generationID,
                fileHandle: fileHandle,
                descriptorData: descriptorData,
                passwordData: passwordData,
                maxPixelSize: maxPixelSize,
                maxOutputBytes: limits.maxAnimationStreamBytes
            ) { surface, data, errorCode in
                guard guardBox.tryFinish() else { return }
                if let code = errorCode?.intValue, let err = ViewerError(rawValue: code) {
                    continuation.resume(throwing: err)
                    return
                }
                guard let surface,
                      let data, data.count <= ColorSpacePayload.maxICCBytes + 16_384,
                      let decoded = try? JSONDecoder().decode(DecodedFrameMetadata.self, from: data),
                      decoded.generationID == generationID else {
                    continuation.resume(throwing: ViewerError.helperCrashed)
                    return
                }
                do {
                    try IOSurfaceValidator.validate(
                        surface: surface as IOSurfaceRef,
                        expectedWidth: decoded.pixelWidth,
                        expectedHeight: decoded.pixelHeight,
                        declaredFormat: decoded.declaredPixelFormat,
                        colorSpace: decoded.colorSpace,
                        limits: limits
                    )
                    continuation.resume(returning: IsolatedDecodedFrame(surface: surface as IOSurfaceRef, metadata: decoded))
                } catch {
                    continuation.resume(throwing: ViewerError.helperCrashed)
                }
            }
        }
    }
}

extension LiveNSXPCTransport {
    public func recognizeText(generationID: UInt64, fileHandle: FileHandle, source: RecognitionSource, limits: ResourceLimits) async throws -> RecognitionReply {
        try await recognize(source, RecognitionReply.init(data:)) { proxy, frameIndex, descriptorData, passwordData, reply in
            proxy.recognizeText(
                generationID: generationID, fileHandle: fileHandle, frameIndex: frameIndex, descriptorData: descriptorData,
                passwordData: passwordData, maxPixelCount: limits.maxPixelCount, maxCompressedBytes: limits.maxCompressedFileBytes, reply: reply
            )
        }
    }

    public func readCodes(generationID: UInt64, fileHandle: FileHandle, source: RecognitionSource, limits: ResourceLimits) async throws -> RecognizedCodesReply {
        try await recognize(source, RecognizedCodesReply.init(data:)) { proxy, frameIndex, descriptorData, passwordData, reply in
            proxy.readQRCodes(
                generationID: generationID, fileHandle: fileHandle, frameIndex: frameIndex, descriptorData: descriptorData,
                passwordData: passwordData, maxPixelCount: limits.maxPixelCount, maxCompressedBytes: limits.maxCompressedFileBytes, reply: reply
            )
        }
    }

    private typealias RecognitionCall = (any ImageViewerDecoderXPCProtocol, Int, Data?, Data?, @escaping (Data?, NSNumber?) -> Void) -> Void

    /// `check` refuses a reply that breaks a rule.
    private func recognize<Reply: Sendable>(_ source: RecognitionSource, _ check: @escaping @Sendable (Data) -> Reply?, _ call: RecognitionCall) async throws -> Reply {
        var (frameIndex, descriptorData, passwordData): (Int, Data?, Data?) = (0, nil, nil)
        switch source {
        case .frame(let index): frameIndex = index
        case .archiveEntry(let descriptor, let password, let index):
            (frameIndex, descriptorData, passwordData) = (index, try JSONEncoder().encode(descriptor), password)
        }
        return try await withCheckedThrowingContinuation { continuation in
            let conn = activeConnection {}
            let guardBox = ReplyGuard()
            guard let proxy = conn?.remoteObjectProxyWithErrorHandler({ _ in
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.helperCrashed)
            }) as? ImageViewerDecoderXPCProtocol else {
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.helperUnavailable)
                return
            }
            call(proxy, frameIndex, descriptorData, passwordData) { data, errorCode in
                guard guardBox.tryFinish() else { return }
                if let code = errorCode?.intValue {
                    continuation.resume(throwing: ViewerError(rawValue: code) ?? .decodeFailed)
                } else if let reply = data.flatMap(check) {
                    continuation.resume(returning: reply)
                } else {
                    continuation.resume(throwing: ViewerError.decodeFailed)
                }
            }
        }
    }
}

private final class ReplyGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false

    func tryFinish() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if finished { return false }
        finished = true
        return true
    }
}

/// Manages reusable XPC decoder lifecycle, `15 s` per-request timeout, `0` automatic retries
/// on the same failing file, immediate invalidation on crash/timeout/malformed response, and
/// fresh respawn on the next image selection (`FR-004`, `FR-007`).
public actor IsolatedDecoderClient {
    public let timeoutDuration: Duration
    /// Longer than for decoding: the first recognition after installing prepares the system for about 16 s
    /// (`019` R12).
    public let recognitionTimeout: Duration
    private let transportFactory: @Sendable () -> DecoderXPCTransport
    private var activeTransport: DecoderXPCTransport?
    /// Full identity of the file behind `.failed`. Compared, never printed: `failedFileKey` carries only
    /// the sanitized name, which files in different folders can share.
    private var lastFailedFile: URL?
    public private(set) var healthState: HelperHealthState = .idle
    public private(set) var metrics = DecoderBoundaryMetrics()

    public init(
        timeoutDuration: Duration = .seconds(15),
        recognitionTimeout: Duration = .seconds(60),
        transportFactory: @escaping @Sendable () -> DecoderXPCTransport = { LiveNSXPCTransport() }
    ) {
        self.timeoutDuration = timeoutDuration
        self.recognitionTimeout = recognitionTimeout
        self.transportFactory = transportFactory
    }

    public func decodeFrame(
        url: URL,
        generationID: UInt64,
        frameIndex: Int = 0,
        limits: ResourceLimits = .default,
        opensByUser: Bool = false
    ) async throws -> IsolatedDecodedFrame {
        let file = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(url.path), isDirectory: false)

        // Zero automatic retries on the same crashing/timed-out file (`FR-004`).
        // A timed-out file may be read anew when the user opens it explicitly.
        if case .failed(let previousError, _) = healthState, lastFailedFile == file {
            if !(opensByUser && previousError == .helperTimedOut) {
                throw previousError
            }
        }

        let handle = try OrdinaryFile.open(url)
        defer { try? handle.close() }
        let read = FileSnapshot(of: handle)

        let transport = getOrSpawnTransport()
        healthState = .decoding(generationID: generationID)
        let clock = ContinuousClock()
        let start = clock.now

        do {
            var frame = try await withTimeout(timeoutDuration) {
                try await transport.decodeFrame(
                    generationID: generationID,
                    fileHandle: handle,
                    frameIndex: frameIndex,
                    limits: limits
                )
            }
            guard frame.metadata.generationID == generationID else {
                metrics.staleResponseDroppedCount += 1
                throw ViewerError.decodeFailed
            }
            try IOSurfaceValidator.validate(
                surface: frame.surface,
                expectedWidth: frame.metadata.pixelWidth,
                expectedHeight: frame.metadata.pixelHeight,
                declaredFormat: frame.metadata.declaredPixelFormat,
                colorSpace: frame.metadata.colorSpace,
                limits: limits
            )
            let elapsed = start.duration(to: clock.now)
            metrics.roundTripMilliseconds = Double(elapsed.components.seconds) * 1000.0
                + Double(elapsed.components.attoseconds) / 1e15
            metrics.surfaceAllocBytes = Int64(IOSurfaceGetAllocSize(frame.surface))
            healthState = .idle
            lastFailedFile = nil
            frame.file = read
            frame.frameIndex = frameIndex
            return frame
        } catch let err as ViewerError {
            await handleFault(error: err, file: file, transport: transport)
            throw err
        } catch is CancellationError {
            healthState = .idle
            throw CancellationError()
        } catch {
            await handleFault(error: .helperCrashed, file: file, transport: transport)
            throw ViewerError.helperCrashed
        }
    }

    /// Metadata only (no pixels): used for the EXIF capture date sort (`017`, R7, contract C6).
    public func inspectMetadata(url: URL, generationID: UInt64, limits: ResourceLimits = .default) async throws -> DecodedFrameMetadata {
        let handle = try OrdinaryFile.open(url)
        defer { try? handle.close() }

        let transport = getOrSpawnTransport()
        do {
            return try await withTimeout(timeoutDuration) {
                try await transport.inspectMetadata(generationID: generationID, fileHandle: handle, limits: limits)
            }
        } catch let err as ViewerError {
            if err == .helperCrashed || err == .helperTimedOut {
                await drop(transport)
            }
            throw err
        } catch is CancellationError {
            // The caller gave up; the helper is healthy and other requests still share it.
            throw CancellationError()
        } catch {
            await drop(transport)
            throw ViewerError.helperCrashed
        }
    }

    public func decodeThumbnail(
        url: URL,
        generationID: UInt64,
        maxPixelSize: Int = ThumbnailCacheKey.defaultPixelSize,
        limits: ResourceLimits = .default
    ) async throws -> IsolatedDecodedFrame {
        let handle = try OrdinaryFile.open(url)
        defer { try? handle.close() }

        let transport = getOrSpawnTransport()
        do {
            return try await withTimeout(timeoutDuration) {
                try await transport.decodeThumbnail(
                    generationID: generationID,
                    fileHandle: handle,
                    maxPixelSize: maxPixelSize,
                    limits: limits
                )
            }
        } catch let err as ViewerError {
            if err == .helperCrashed || err == .helperTimedOut {
                await drop(transport)
            }
            throw err
        } catch is CancellationError {
            // The caller gave up; the helper is healthy and other requests still share it.
            throw CancellationError()
        } catch {
            await drop(transport)
            throw ViewerError.helperCrashed
        }
    }

    public func indexArchive(
        url: URL,
        generationID: UInt64,
        maxEntries: Int = ZipArchiveReader.maxAllowedEntries,
        sortMode: NaturalSortMode = .windowsCompatible
    ) async throws -> ArchiveIndexResult {
        let handle = try OrdinaryFile.open(url)
        defer { try? handle.close() }

        let transport = getOrSpawnTransport()
        do {
            return try await withTimeout(timeoutDuration) {
                try await transport.indexArchive(
                    generationID: generationID,
                    fileHandle: handle,
                    maxEntries: maxEntries,
                    sortMode: sortMode
                )
            }
        } catch let err as ViewerError {
            if err == .helperCrashed || err == .helperTimedOut {
                await drop(transport)
            }
            throw err
        } catch is CancellationError {
            // The caller gave up; the helper is healthy and other requests still share it.
            throw CancellationError()
        } catch {
            await drop(transport)
            throw ViewerError.helperCrashed
        }
    }

    public func decodeArchiveEntry(
        url: URL,
        generationID: UInt64,
        descriptor: ArchiveEntryDescriptor,
        passwordData: Data?,
        frameIndex: Int = 0,
        limits: ResourceLimits = .default
    ) async throws -> IsolatedDecodedFrame {
        let handle = try OrdinaryFile.open(url)
        defer { try? handle.close() }
        let read = FileSnapshot(of: handle)

        let transport = getOrSpawnTransport()
        do {
            var frame = try await withTimeout(timeoutDuration) {
                try await transport.decodeArchiveEntry(
                    generationID: generationID,
                    fileHandle: handle,
                    descriptor: descriptor,
                    passwordData: passwordData,
                    frameIndex: frameIndex,
                    limits: limits
                )
            }
            guard frame.metadata.generationID == generationID else {
                throw ViewerError.helperCrashed
            }
            do {
                try IOSurfaceValidator.validate(
                    surface: frame.surface,
                    expectedWidth: frame.metadata.pixelWidth,
                    expectedHeight: frame.metadata.pixelHeight,
                    declaredFormat: frame.metadata.declaredPixelFormat,
                    colorSpace: frame.metadata.colorSpace,
                    limits: limits
                )
            } catch {
                throw ViewerError.helperCrashed
            }
            frame.file = read
            frame.frameIndex = frameIndex
            return frame
        } catch let err as ViewerError {
            if err == .helperCrashed || err == .helperTimedOut {
                await drop(transport)
            }
            throw err
        } catch is CancellationError {
            // The caller gave up; the helper is healthy and other requests still share it.
            throw CancellationError()
        } catch {
            await drop(transport)
            throw ViewerError.helperCrashed
        }
    }

    public func decodeArchiveThumbnail(
        url: URL,
        generationID: UInt64,
        descriptor: ArchiveEntryDescriptor,
        passwordData: Data?,
        maxPixelSize: Int = ThumbnailCacheKey.defaultPixelSize,
        limits: ResourceLimits = .default
    ) async throws -> IsolatedDecodedFrame {
        let handle = try OrdinaryFile.open(url)
        defer { try? handle.close() }

        let transport = getOrSpawnTransport()
        do {
            let frame = try await withTimeout(timeoutDuration) {
                try await transport.decodeArchiveThumbnail(
                    generationID: generationID,
                    fileHandle: handle,
                    descriptor: descriptor,
                    passwordData: passwordData,
                    maxPixelSize: maxPixelSize,
                    limits: limits
                )
            }
            guard frame.metadata.generationID == generationID else {
                throw ViewerError.helperCrashed
            }
            return frame
        } catch let err as ViewerError {
            if err == .helperCrashed || err == .helperTimedOut {
                await drop(transport)
            }
            throw err
        } catch is CancellationError {
            // The caller gave up; the helper is healthy and other requests still share it.
            throw CancellationError()
        } catch {
            await drop(transport)
            throw ViewerError.helperCrashed
        }
    }

    /// Reads the text of the picture that is displayed (`019` contract C7). It uses a connection of its own, which a
    /// cancel, a timeout, or the end closes, so decoding is never disturbed. There is no automatic second try.
    /// - Parameter shown: The file as it was when the picture was decoded for display.
    public func recognizeText(url: URL, shown: FileSnapshot, generationID: UInt64, source: RecognitionSource,
                              limits: ResourceLimits = .default) async throws -> RecognizedText {
        let reply = try await recognize(url, shown) { try await $0.recognizeText(generationID: generationID, fileHandle: $1, source: source, limits: limits) }
        guard reply.generationID == generationID, reply.text.isValid else { throw RecognitionError.failed }
        return reply.text
    }

    /// The QR codes of a displayed picture, under the same rules.
    public func readCodes(url: URL, shown: FileSnapshot, generationID: UInt64, source: RecognitionSource,
                          limits: ResourceLimits = .default) async throws -> RecognizedCodesReply {
        let reply = try await recognize(url, shown) { try await $0.readCodes(generationID: generationID, fileHandle: $1, source: source, limits: limits) }
        guard reply.generationID == generationID, reply.isValid else { throw RecognitionError.failed }
        return reply
    }

    private func recognize<Reply: Sendable>(_ url: URL, _ shown: FileSnapshot, _ read: @escaping @Sendable (any DecoderXPCTransport, FileHandle) async throws -> Reply) async throws -> Reply {
        let handle: FileHandle
        do {
            handle = try OrdinaryFile.open(url)
        } catch ViewerError.fileReadFailed {
            guard FileSnapshot(of: url) == shown else { throw RecognitionError.imageChanged }
            throw RecognitionError.failed
        } catch {
            throw RecognitionError.imageChanged
        }
        defer { try? handle.close() }
        guard FileSnapshot(of: handle) == shown else { throw RecognitionError.imageChanged }

        let transport = transportFactory()
        let result: Result<Reply, any Error>
        do {
            result = .success(try await withTaskCancellationHandler {
                try await withTimeout(recognitionTimeout) {
                    try await read(transport, handle)
                }
            } onCancel: {
                // A live call does not react to cancellation. It ends when its connection is closed.
                Task { await transport.end() }
            })
        } catch {
            result = .failure(error)
        }
        await transport.end()
        try Task.checkCancellation()
        switch result {
        case .success(let reply):
            // The open file and the one that is at its place now: an editor may have replaced it.
            guard FileSnapshot(of: handle) == shown, FileSnapshot(of: url) == shown else { throw RecognitionError.imageChanged }
            return reply
        case .failure(let error):
            throw error as? ViewerError == .helperTimedOut ? RecognitionError.timedOut : RecognitionError.failed
        }
    }

    public func invalidate() async {
        if let current = activeTransport {
            activeTransport = nil
            await current.invalidate()
        }
        healthState = .recovering
    }

    private func getOrSpawnTransport() -> DecoderXPCTransport {
        if let existing = activeTransport {
            return existing
        }
        let spawned = transportFactory()
        activeTransport = spawned
        return spawned
    }

    /// Ends a transport that failed. A request that fails late must not give up a newer one that has taken its place (`019` T172).
    private func drop(_ transport: DecoderXPCTransport) async {
        if activeTransport === transport { activeTransport = nil }
        await transport.invalidate()
    }

    private func handleFault(
        error: ViewerError,
        file: URL,
        transport: DecoderXPCTransport
    ) async {
        if error == .helperTimedOut {
            metrics.timeoutCount += 1
        }
        if error == .helperCrashed || error == .helperTimedOut {
            metrics.crashRecoveryCount += 1
            await drop(transport)
        }
        if error == .fileReadFailed {
            if lastFailedFile == file {
                lastFailedFile = nil
                healthState = .idle
            } else if case .decoding = healthState {
                healthState = .idle
            }
            return
        }
        lastFailedFile = file
        healthState = .failed(error: error, failedFileKey: LogRedactor.sanitize(file.lastPathComponent))
    }

    /// Runs `operation`, but throws `.helperTimedOut` once `duration` has passed, even if the operation
    /// is still pending. A live XPC call ignores cancellation and ends only when its transport is
    /// invalidated, which the caller does after this throws. A task group would wait for that call
    /// first and never return.
    ///
    /// Cancelling the caller does not end the wait early: the request keeps its file handle until the
    /// helper replies or the timeout passes, and the shared transport is left alone.
    private func withTimeout<T: Sendable>(
        _ duration: Duration,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let work = Task { try await operation() }
        let timedOut = ViewerError.helperTimedOut
        do {
            let result = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
                    let guardBox = ReplyGuard()
                    let timer = Task {
                        try await Task.sleep(for: duration)
                        guard guardBox.tryFinish() else { return }
                        work.cancel()
                        continuation.resume(throwing: timedOut)
                    }
                    Task {
                        let result = await work.result
                        timer.cancel()
                        guard guardBox.tryFinish() else { return }
                        continuation.resume(with: result)
                    }
                }
            } onCancel: {
                work.cancel()
            }
            try Task.checkCancellation()
            return result
        } catch {
            // A reply that arrives after the caller gave up says nothing about the file or the helper.
            if Task.isCancelled, error as? ViewerError != timedOut { throw CancellationError() }
            throw error
        }
    }
}
