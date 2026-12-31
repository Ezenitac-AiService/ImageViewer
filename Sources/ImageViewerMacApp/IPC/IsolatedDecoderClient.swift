import Foundation
import IOSurface
import ImageViewerCore
import Synchronization
import os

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

    func decodeFrame(
        generationID: UInt64,
        fileHandle: FileHandle,
        frameIndex: Int,
        limits: ResourceLimits,
        decodeToHDR: Bool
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

    func decodeArchiveEntry(
        generationID: UInt64,
        fileHandle: FileHandle,
        descriptor: ArchiveEntryDescriptor,
        passwordData: Data?,
        frameIndex: Int,
        limits: ResourceLimits,
        decodeToHDR: Bool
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

    func inspectWebM(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxFileSizeBytes: UInt64,
        maxElements: Int
    ) async throws -> WebMContainerMetadata

    func readWebMClusterPackets(
        generationID: UInt64,
        fileHandle: FileHandle,
        clusterOffset: UInt64,
        videoTrackNumber: UInt64,
        alphaMode: Bool,
        timecodeScaleNanoseconds: UInt64,
        maxClusterBytes: Int,
        maxFrameBytes: Int,
        maxElements: Int
    ) async throws -> WebMClusterPackets

    /// Requests the helper to cancel all recognitions running on this connection and reply only after they return
    /// (`027` R7, T025).
    func endRecognitions() async

    /// Closes the connection. The next request opens a new one.
    func invalidate() async

    /// Closes the connection for good: a request that has not started yet opens none (`019` T172).
    func end() async
}

extension DecoderXPCTransport {
    public func end() async { await invalidate() }
    public func endRecognitions() async {}

    public func decodeFrame(
        generationID: UInt64,
        fileHandle: FileHandle,
        frameIndex: Int,
        limits: ResourceLimits,
        decodeToHDR: Bool
    ) async throws -> IsolatedDecodedFrame {
        try await decodeFrame(generationID: generationID, fileHandle: fileHandle, frameIndex: frameIndex, limits: limits)
    }

    public func decodeArchiveEntry(
        generationID: UInt64,
        fileHandle: FileHandle,
        descriptor: ArchiveEntryDescriptor,
        passwordData: Data?,
        frameIndex: Int,
        limits: ResourceLimits,
        decodeToHDR: Bool
    ) async throws -> IsolatedDecodedFrame {
        try await decodeArchiveEntry(generationID: generationID, fileHandle: fileHandle, descriptor: descriptor, passwordData: passwordData, frameIndex: frameIndex, limits: limits)
    }

    /// A transport that only decodes.
    public func recognizeText(generationID: UInt64, fileHandle: FileHandle, source: RecognitionSource, limits: ResourceLimits) async throws -> RecognitionReply {
        throw ViewerError.helperUnavailable
    }
    public func readCodes(generationID: UInt64, fileHandle: FileHandle, source: RecognitionSource, limits: ResourceLimits) async throws -> RecognizedCodesReply {
        throw ViewerError.helperUnavailable
    }

    public func inspectWebM(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxFileSizeBytes: UInt64,
        maxElements: Int
    ) async throws -> WebMContainerMetadata {
        throw ViewerError.unsupportedFormat
    }

    public func readWebMClusterPackets(
        generationID: UInt64,
        fileHandle: FileHandle,
        clusterOffset: UInt64,
        videoTrackNumber: UInt64,
        alphaMode: Bool,
        timecodeScaleNanoseconds: UInt64,
        maxClusterBytes: Int,
        maxFrameBytes: Int,
        maxElements: Int
    ) async throws -> WebMClusterPackets {
        throw ViewerError.unsupportedFormat
    }
}

/// Validated frame payload returned across the isolated decoder boundary.
public struct IsolatedDecodedFrame: @unchecked Sendable {
    public let surface: IOSurfaceRef
    public let metadata: DecodedFrameMetadata
    /// The file as it was when this frame was read, to recognize text only in the picture that is seen (`019` C7).
    public internal(set) var file: FileSnapshot?
    /// Reader-provided snapshot captured when `PlaceReader` opened the file (`027` R7, T025).
    public internal(set) var diskSnapshot: DiskFileSnapshot?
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

    public func endRecognitions() async {
        guard let conn = lock.withLock({ connection }) else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let guardBox = ReplyGuard()
            guard let proxy = conn.remoteObjectProxyWithErrorHandler({ _ in
                guard guardBox.tryFinish() else { return }
                continuation.resume()
            }) as? ImageViewerDecoderXPCProtocol else {
                guard guardBox.tryFinish() else { return }
                continuation.resume()
                return
            }
            proxy.endRecognitions {
                guard guardBox.tryFinish() else { return }
                continuation.resume()
            }
        }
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
        try await decodeFrame(
            generationID: generationID,
            fileHandle: fileHandle,
            frameIndex: frameIndex,
            limits: limits,
            decodeToHDR: true
        )
    }

    public func decodeFrame(
        generationID: UInt64,
        fileHandle: FileHandle,
        frameIndex: Int,
        limits: ResourceLimits,
        decodeToHDR: Bool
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
                maxOutputBytes: limits.maxAnimationStreamBytes,
                decodeToHDR: decodeToHDR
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
        try await decodeArchiveEntry(
            generationID: generationID,
            fileHandle: fileHandle,
            descriptor: descriptor,
            passwordData: passwordData,
            frameIndex: frameIndex,
            limits: limits,
            decodeToHDR: true
        )
    }

    public func decodeArchiveEntry(
        generationID: UInt64,
        fileHandle: FileHandle,
        descriptor: ArchiveEntryDescriptor,
        passwordData: Data?,
        frameIndex: Int,
        limits: ResourceLimits,
        decodeToHDR: Bool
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
                maxOutputBytes: limits.maxAnimationStreamBytes,
                decodeToHDR: decodeToHDR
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
/// on the same failing file, connection rotation & keep-open-until-answer bounds (`027` R7, T024/T025),
/// and fresh respawn on the next image selection (`FR-004`, `FR-007`).
public actor IsolatedDecoderClient {
    public let timeoutDuration: Duration
    /// Longer than for decoding: the first recognition after installing prepares the system for about 16 s
    /// (`019` R12).
    public let recognitionTimeout: Duration
    /// Time after a connection turns to a request before it counts as standing (default `1 s`).
    public let standingDelay: Duration
    /// Optional app-wide `PlaceReader` for opening files off-actor and enforcing helper standing-file limits.
    public let placeReader: PlaceReader?
    /// Reading class used when opening files through `placeReader`.
    public let readingClass: PlaceReadingClass
    private let bookmarkProvider: (@Sendable (URL) -> Data?)?
    private let transportFactory: @Sendable () -> DecoderXPCTransport

    /// Process-wide unique ID generator so multiple clients sharing one `PlaceReader` never collide.
    private static let globalStandingID = Mutex<UInt64>(1)
    private static func nextStandingID() -> UInt64 {
        globalStandingID.withLock { id in
            defer { id &+= 1 }
            return id
        }
    }

    private struct OpenedInput: Sendable {
        let opened: OpenedFile?
        let rawHandle: FileHandle?
        let diskSnapshot: DiskFileSnapshot?
        let fileSnapshot: FileSnapshot?

        var handle: FileHandle { opened?.handle ?? rawHandle! }

        func release() {
            if let opened {
                opened.releaseReaderCopy()
            } else if let rawHandle {
                try? rawHandle.close()
            }
        }
    }

    private final class QueuedCall: @unchecked Sendable {
        let id: UInt64
        let standingID: UInt64
        let url: URL
        let canonicalFile: URL
        let isInteractive: Bool
        let isDecodeFrame: Bool
        let isInspectMetadata: Bool
        let allowsConcurrency: Bool
        let opensByUser: Bool
        let placeKey: String?
        let execute: @Sendable (DecoderXPCTransport, OpenedInput) async throws -> any Sendable
        let reopen: @Sendable () async throws -> OpenedInput

        var input: OpenedInput?
        var isAbandoned = false
        var wasCallerCancelled = false
        var isFinished = false
        var standingElapsed = false
        var standingTimer: Task<Void, Never>?
        var timeoutTimer: Task<Void, Never>?
        var startClock: ContinuousClock.Instant?
        var completion: ((Result<any Sendable, Error>) -> Void)?

        init(
            id: UInt64,
            standingID: UInt64,
            url: URL,
            canonicalFile: URL,
            isInteractive: Bool,
            isDecodeFrame: Bool,
            isInspectMetadata: Bool,
            allowsConcurrency: Bool,
            opensByUser: Bool,
            placeKey: String?,
            input: OpenedInput,
            execute: @escaping @Sendable (DecoderXPCTransport, OpenedInput) async throws -> any Sendable,
            reopen: @escaping @Sendable () async throws -> OpenedInput,
            completion: @escaping (Result<any Sendable, Error>) -> Void
        ) {
            self.id = id
            self.standingID = standingID
            self.url = url
            self.canonicalFile = canonicalFile
            self.isInteractive = isInteractive
            self.isDecodeFrame = isDecodeFrame
            self.isInspectMetadata = isInspectMetadata
            self.allowsConcurrency = allowsConcurrency
            self.opensByUser = opensByUser
            self.placeKey = placeKey
            self.input = input
            self.execute = execute
            self.reopen = reopen
            self.completion = completion
        }

        func finish(_ result: Result<any Sendable, Error>) {
            guard !isFinished else { return }
            isFinished = true
            let cb = completion
            completion = nil
            cb?(result)
        }

        func releaseInput() {
            let current = input
            input = nil
            current?.release()
        }
    }

    private final class ConnectionSlot: @unchecked Sendable {
        let id: UInt64
        let transport: DecoderXPCTransport
        var active: QueuedCall?
        /// Calls that may run concurrently on the same slot without blocking behind `active`:
        /// metadata-only `inspectMetadata` (`T110`) and `decodeThumbnail`.
        var activeConcurrentCalls: [UInt64: QueuedCall] = [:]
        var waiting: [QueuedCall] = []
        var retired = false
        var hasEndedForRotation = false
        var isInvalidated = false

        var hasActiveCalls: Bool { active != nil || !activeConcurrentCalls.isEmpty }

        init(id: UInt64, transport: DecoderXPCTransport) {
            self.id = id
            self.transport = transport
        }
    }

    private var nextSlotID: UInt64 = 1
    private var nextCallID: UInt64 = 1
    private var activeSlot: ConnectionSlot?
    private var retiringSlots: [ConnectionSlot] = []
    private var hasEndedSession = false

    /// Maps `FileSnapshot` values handed out on `IsolatedDecodedFrame.file` back to `DiskFileSnapshot`
    /// so `recognize` can compare snapshots using reader-provided `DiskFileSnapshot`s (`027` T025).
    private var recentSnapshots: [(FileSnapshot, DiskFileSnapshot)] = []

    /// Full identity of the file behind `.failed`. Compared, never printed: `failedFileKey` carries only
    /// the sanitized name, which files in different folders can share.
    private var lastFailedFile: URL?
    public private(set) var healthState: HelperHealthState = .idle
    public private(set) var metrics = DecoderBoundaryMetrics()

    public init(
        timeoutDuration: Duration = .seconds(15),
        recognitionTimeout: Duration = .seconds(60),
        standingDelay: Duration = .seconds(1),
        placeReader: PlaceReader? = nil,
        readingClass: PlaceReadingClass = .chosen,
        transportFactory: @escaping @Sendable () -> DecoderXPCTransport = { LiveNSXPCTransport() },
        bookmarkProvider: (@Sendable (URL) -> Data?)? = nil
    ) {
        self.timeoutDuration = timeoutDuration
        self.recognitionTimeout = recognitionTimeout
        self.standingDelay = standingDelay
        self.placeReader = placeReader
        self.readingClass = readingClass
        self.bookmarkProvider = bookmarkProvider
        self.transportFactory = transportFactory
    }

    // MARK: - Public decode operations

    public func decodeFrame(
        url: URL,
        generationID: UInt64,
        frameIndex: Int = 0,
        limits: ResourceLimits = .default,
        opensByUser: Bool = false,
        decodeToHDR: Bool = true
    ) async throws -> IsolatedDecodedFrame {
        let file = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(url.path), isDirectory: false)

        // Zero automatic retries on the same crashing/timed-out file (`FR-004`).
        // A timed-out file may be read anew when the user opens it explicitly.
        if case .failed(let previousError, _) = healthState, lastFailedFile == file {
            if !(opensByUser && previousError == .helperTimedOut) {
                throw previousError
            }
        }

        let clock = ContinuousClock()
        let start = clock.now

        let frame: IsolatedDecodedFrame = try await enqueueRequest(
            url: url,
            canonicalFile: file,
            isInteractive: true,
            isDecodeFrame: true,
            opensByUser: opensByUser
        ) { transport, input in
            var decoded = try await transport.decodeFrame(
                generationID: generationID,
                fileHandle: input.handle,
                frameIndex: frameIndex,
                limits: limits,
                decodeToHDR: decodeToHDR
            )
            guard decoded.metadata.generationID == generationID else {
                throw ViewerError.decodeFailed
            }
            try IOSurfaceValidator.validate(
                surface: decoded.surface,
                expectedWidth: decoded.metadata.pixelWidth,
                expectedHeight: decoded.metadata.pixelHeight,
                declaredFormat: decoded.metadata.declaredPixelFormat,
                colorSpace: decoded.metadata.colorSpace,
                limits: limits
            )
            decoded.file = input.fileSnapshot
            decoded.diskSnapshot = input.diskSnapshot
            decoded.frameIndex = frameIndex
            return decoded
        }

        if let f = frame.file, let d = frame.diskSnapshot {
            recordSnapshotPair(f, d)
        }
        let elapsed = start.duration(to: clock.now)
        metrics.roundTripMilliseconds = Double(elapsed.components.seconds) * 1000.0
            + Double(elapsed.components.attoseconds) / 1e15
        metrics.surfaceAllocBytes = Int64(IOSurfaceGetAllocSize(frame.surface))
        return frame
    }

    /// Slightly leads the standing timer on multi-hundred-millisecond delays so that
    /// rotation + reopening the next file + sending it still completes within `standingDelay` (`027` C5).
    private var effectiveStandingSleep: Duration {
        standingDelay >= .milliseconds(500) ? standingDelay - .milliseconds(80) : standingDelay
    }

    /// Metadata only (no pixels): used for the EXIF capture date sort (`017`, R7, contract C6).
    public func inspectMetadata(url: URL, generationID: UInt64, limits: ResourceLimits = .default) async throws -> DecodedFrameMetadata {
        let file = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(url.path), isDirectory: false)
        return try await enqueueRequest(
            url: url,
            canonicalFile: file,
            isInteractive: false,
            isDecodeFrame: false,
            isInspectMetadata: true,
            allowsConcurrency: true,
            opensByUser: false
        ) { transport, input in
            try await transport.inspectMetadata(generationID: generationID, fileHandle: input.handle, limits: limits)
        }
    }

    public func decodeThumbnail(
        url: URL,
        generationID: UInt64,
        maxPixelSize: Int = ThumbnailCacheKey.defaultPixelSize,
        limits: ResourceLimits = .default
    ) async throws -> IsolatedDecodedFrame {
        let file = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(url.path), isDirectory: false)
        return try await enqueueRequest(
            url: url,
            canonicalFile: file,
            isInteractive: false,
            isDecodeFrame: false,
            allowsConcurrency: true,
            opensByUser: false
        ) { transport, input in
            try await transport.decodeThumbnail(
                generationID: generationID,
                fileHandle: input.handle,
                maxPixelSize: maxPixelSize,
                limits: limits
            )
        }
    }

    public func indexArchive(
        url: URL,
        generationID: UInt64,
        maxEntries: Int = ZipArchiveReader.maxAllowedEntries,
        sortMode: NaturalSortMode = .windowsCompatible
    ) async throws -> ArchiveIndexResult {
        let file = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(url.path), isDirectory: false)
        return try await enqueueRequest(
            url: url,
            canonicalFile: file,
            isInteractive: true,
            isDecodeFrame: false,
            opensByUser: false
        ) { transport, input in
            try await transport.indexArchive(
                generationID: generationID,
                fileHandle: input.handle,
                maxEntries: maxEntries,
                sortMode: sortMode
            )
        }
    }

    public func decodeArchiveEntry(
        url: URL,
        generationID: UInt64,
        descriptor: ArchiveEntryDescriptor,
        passwordData: Data?,
        frameIndex: Int = 0,
        limits: ResourceLimits = .default,
        decodeToHDR: Bool = true
    ) async throws -> IsolatedDecodedFrame {
        let file = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(url.path), isDirectory: false)
        let frame: IsolatedDecodedFrame = try await enqueueRequest(
            url: url,
            canonicalFile: file,
            isInteractive: true,
            isDecodeFrame: false,
            opensByUser: false
        ) { transport, input in
            var decoded = try await transport.decodeArchiveEntry(
                generationID: generationID,
                fileHandle: input.handle,
                descriptor: descriptor,
                passwordData: passwordData,
                frameIndex: frameIndex,
                limits: limits,
                decodeToHDR: decodeToHDR
            )
            guard decoded.metadata.generationID == generationID else {
                throw ViewerError.helperCrashed
            }
            do {
                try IOSurfaceValidator.validate(
                    surface: decoded.surface,
                    expectedWidth: decoded.metadata.pixelWidth,
                    expectedHeight: decoded.metadata.pixelHeight,
                    declaredFormat: decoded.metadata.declaredPixelFormat,
                    colorSpace: decoded.metadata.colorSpace,
                    limits: limits
                )
            } catch {
                throw ViewerError.helperCrashed
            }
            decoded.file = input.fileSnapshot
            decoded.diskSnapshot = input.diskSnapshot
            decoded.frameIndex = frameIndex
            return decoded
        }
        if let f = frame.file, let d = frame.diskSnapshot {
            recordSnapshotPair(f, d)
        }
        return frame
    }

    public func decodeArchiveThumbnail(
        url: URL,
        generationID: UInt64,
        descriptor: ArchiveEntryDescriptor,
        passwordData: Data?,
        maxPixelSize: Int = ThumbnailCacheKey.defaultPixelSize,
        limits: ResourceLimits = .default
    ) async throws -> IsolatedDecodedFrame {
        let file = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(url.path), isDirectory: false)
        return try await enqueueRequest(
            url: url,
            canonicalFile: file,
            isInteractive: false,
            isDecodeFrame: false,
            opensByUser: false
        ) { transport, input in
            let frame = try await transport.decodeArchiveThumbnail(
                generationID: generationID,
                fileHandle: input.handle,
                descriptor: descriptor,
                passwordData: passwordData,
                maxPixelSize: maxPixelSize,
                limits: limits
            )
            guard frame.metadata.generationID == generationID else {
                throw ViewerError.helperCrashed
            }
            return frame
        }
    }

    // MARK: - Recognition (`019` contract C7, `027` R7 `endRecognitions`)

    /// Reads the text of the picture that is displayed (`019` contract C7). It uses a connection of its own.
    /// On cancel or timeout, `endRecognitions()` is sent on that connection, which stays open until the reading
    /// returns or the helper breaks (`027` R7, T025).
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

    private func recognize<Reply: Sendable>(
        _ url: URL,
        _ shown: FileSnapshot,
        _ read: @escaping @Sendable (any DecoderXPCTransport, FileHandle) async throws -> Reply
    ) async throws -> Reply {
        let opened: OpenedInput
        do {
            opened = try await openInputOffActor(url: url, checkReaderLimits: false)
        } catch ViewerError.fileReadFailed {
            let matches = await fileAtURLMatches(url: url, shown: shown)
            guard matches else { throw RecognitionError.imageChanged }
            throw RecognitionError.failed
        } catch {
            throw RecognitionError.imageChanged
        }

        let initialMatches = snapshotMatches(input: opened, shown: shown)
        guard initialMatches else {
            opened.release()
            throw RecognitionError.imageChanged
        }

        if let reader = placeReader, !reader.canSendToHelper(for: url) {
            opened.release()
            throw RecognitionError.failed
        }

        let standingID = Self.nextStandingID()
        let placeKey = placeReader?.helperPlaceKey(for: url)
        let reader = self.placeReader
        let transport = transportFactory()
        let standingDelay = self.standingDelay
        let recognitionTimeout = self.recognitionTimeout

        let abandoned = Mutex<Bool>(false)
        let standingElapsed = Mutex<Bool>(false)
        let finishedWork = Mutex<Bool>(false)
        let callerDone = Mutex<Bool>(false)
        let endSent = Mutex<Bool>(false)
        let closedTransport = Mutex<Bool>(false)

        let closeTransportIfReady: @Sendable () async -> Void = {
            let shouldClose = closedTransport.withLock { c -> Bool in
                if c { return false }
                guard finishedWork.withLock({ $0 }) && callerDone.withLock({ $0 }) else { return false }
                c = true
                return true
            }
            if shouldClose {
                reader?.clearHelperFileStanding(id: standingID, for: url)
                opened.release()
                await transport.end()
            }
        }

        let triggerEndRecognitions: @Sendable () -> Void = {
            let shouldSend = endSent.withLock { sent -> Bool in
                if sent { return false }
                sent = true
                return true
            }
            guard shouldSend else { return }
            Task.detached {
                await transport.endRecognitions()
            }
        }

        let standingTask = Task.detached {
            try? await Task.sleep(for: standingDelay)
            guard !Task.isCancelled else { return }
            guard !finishedWork.withLock({ $0 }) else { return }
            standingElapsed.withLock { $0 = true }
            reader?.markHelperFileGlobal(id: standingID, for: url, placeKey: placeKey)
            if abandoned.withLock({ $0 }) {
                reader?.markHelperFileAbandoned(id: standingID, for: url, placeKey: placeKey)
            }
        }

        let workTask = Task.detached { () -> Result<Reply, any Error> in
            do {
                let value = try await read(transport, opened.handle)
                return .success(value)
            } catch {
                return .failure(error)
            }
        }

        // Cleanup task that closes the transport once `workTask` finishes AND caller is done inspecting the snapshot.
        Task.detached {
            _ = await workTask.value
            finishedWork.withLock { $0 = true }
            standingTask.cancel()
            await closeTransportIfReady()
        }

        let guardBox = ReplyGuard()
        let continuationState = Mutex<(continuation: CheckedContinuation<Reply, Error>?, cancelledEarly: Bool)>((nil, false))
        let result: Result<Reply, any Error>
        do {
            let reply: Reply = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Reply, Error>) in
                    let shouldCancel = continuationState.withLock { s -> Bool in
                        if s.cancelledEarly { return true }
                        s.continuation = continuation
                        return false
                    }
                    if shouldCancel {
                        if guardBox.tryFinish() {
                            continuation.resume(throwing: CancellationError())
                        }
                        return
                    }
                    let timer = Task.detached {
                        try? await Task.sleep(for: recognitionTimeout)
                        guard !Task.isCancelled else { return }
                        guard guardBox.tryFinish() else { return }
                        abandoned.withLock { $0 = true }
                        if standingElapsed.withLock({ $0 }) {
                            reader?.markHelperFileAbandoned(id: standingID, for: url, placeKey: placeKey)
                        }
                        triggerEndRecognitions()
                        continuation.resume(throwing: ViewerError.helperTimedOut)
                    }
                    Task.detached {
                        let workResult = await workTask.value
                        timer.cancel()
                        guard guardBox.tryFinish() else { return }
                        continuation.resume(with: workResult)
                    }
                }
            } onCancel: {
                abandoned.withLock { $0 = true }
                if standingElapsed.withLock({ $0 }) {
                    reader?.markHelperFileAbandoned(id: standingID, for: url, placeKey: placeKey)
                }
                triggerEndRecognitions()
                let cont = continuationState.withLock { s -> CheckedContinuation<Reply, Error>? in
                    s.cancelledEarly = true
                    return s.continuation
                }
                if let cont, guardBox.tryFinish() {
                    cont.resume(throwing: CancellationError())
                }
            }
            try Task.checkCancellation()
            result = .success(reply)
        } catch {
            result = .failure(error)
        }

        if Task.isCancelled {
            callerDone.withLock { $0 = true }
            await closeTransportIfReady()
            throw CancellationError()
        }
        switch result {
        case .success(let reply):
            // Ensure the open file and current URL still match `shown` BEFORE closing `opened.handle`.
            let stillOpenMatches = snapshotMatches(input: opened, shown: shown)
            let stillURLMatches = await fileAtURLMatches(url: url, shown: shown)
            callerDone.withLock { $0 = true }
            await closeTransportIfReady()
            guard stillOpenMatches, stillURLMatches else { throw RecognitionError.imageChanged }
            return reply
        case .failure(let error):
            callerDone.withLock { $0 = true }
            await closeTransportIfReady()
            throw error as? ViewerError == .helperTimedOut ? RecognitionError.timedOut : RecognitionError.failed
        }
    }

    // MARK: - Session & invalidation

    /// Closes this client's connections except any connection that still has an unanswered request
    /// (which stays open solely to learn when the helper finishes and then closes) (`027` R7, T025).
    public func endSession() async {
        hasEndedSession = true
        let slotsToInvalidate: [ConnectionSlot]
        var abandonedWaiting: [QueuedCall] = []

        if let current = activeSlot {
            activeSlot = nil
            abandonedWaiting = current.waiting
            current.waiting.removeAll()
            current.retired = true
            if let active = current.active {
                active.isAbandoned = true
                if active.standingElapsed {
                    placeReader?.markHelperFileAbandoned(id: active.standingID, for: active.url, placeKey: active.placeKey)
                }
            }
            for concurrentCall in current.activeConcurrentCalls.values {
                concurrentCall.isAbandoned = true
                if concurrentCall.standingElapsed {
                    placeReader?.markHelperFileAbandoned(id: concurrentCall.standingID, for: concurrentCall.url, placeKey: concurrentCall.placeKey)
                }
            }
            if current.hasActiveCalls {
                retiringSlots.append(current)
                slotsToInvalidate = []
            } else {
                slotsToInvalidate = [current]
            }
        } else {
            slotsToInvalidate = []
        }

        var extraInvalidate: [ConnectionSlot] = []
        retiringSlots.removeAll { slot in
            if !slot.hasActiveCalls {
                extraInvalidate.append(slot)
                return true
            }
            return false
        }

        for call in abandonedWaiting {
            call.isAbandoned = true
            call.releaseInput()
            call.finish(.failure(CancellationError()))
        }
        for slot in slotsToInvalidate + extraInvalidate where !slot.isInvalidated {
            slot.isInvalidated = true
            await slot.transport.invalidate()
        }
    }

    public func invalidate() async {
        if let current = activeSlot {
            activeSlot = nil
            current.retired = true
            if !current.isInvalidated {
                current.isInvalidated = true
                await current.transport.invalidate()
            }
            let pending = current.waiting
            current.waiting.removeAll()
            for call in pending {
                call.releaseInput()
                call.finish(.failure(CancellationError()))
            }
        }
        healthState = .recovering
    }

    // MARK: - Scheduling, rotation & helper standing counts

    private func enqueueRequest<T: Sendable>(
        url: URL,
        canonicalFile: URL,
        isInteractive: Bool,
        isDecodeFrame: Bool,
        isInspectMetadata: Bool = false,
        allowsConcurrency: Bool = false,
        opensByUser: Bool,
        operation: @escaping @Sendable (DecoderXPCTransport, OpenedInput) async throws -> T
    ) async throws -> T {
        let input = try await openInputOffActor(url: url, checkReaderLimits: true)
        if Task.isCancelled {
            input.release()
            throw CancellationError()
        }
        if hasEndedSession {
            input.release()
            throw ViewerError.helperUnavailable
        }

        let callID = nextCallID
        nextCallID += 1
        let standingID = Self.nextStandingID()
        let placeKey = placeReader?.helperPlaceKey(for: url)
        let callBox = Mutex<QueuedCall?>(nil)

        let raw: any Sendable = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<any Sendable, Error>) in
                let call = QueuedCall(
                    id: callID,
                    standingID: standingID,
                    url: url,
                    canonicalFile: canonicalFile,
                    isInteractive: isInteractive,
                    isDecodeFrame: isDecodeFrame,
                    isInspectMetadata: isInspectMetadata,
                    allowsConcurrency: allowsConcurrency,
                    opensByUser: opensByUser,
                    placeKey: placeKey,
                    input: input,
                    execute: { transport, openedInput in
                        try await operation(transport, openedInput)
                    },
                    reopen: { [weak self] in
                        guard let self else { throw ViewerError.helperUnavailable }
                        return try await self.openInputOffActor(url: url, checkReaderLimits: true)
                    },
                    completion: { result in
                        continuation.resume(with: result)
                    }
                )
                callBox.withLock { $0 = call }
                self.schedule(call)
            }
        } onCancel: {
            if let call = callBox.withLock({ $0 }) {
                Task { await self.markCallerCancelled(callID: call.id) }
            }
        }

        return raw as! T
    }

    private func schedule(_ call: QueuedCall) {
        guard !hasEndedSession else {
            call.releaseInput()
            call.finish(.failure(ViewerError.helperUnavailable))
            return
        }
        if call.isAbandoned {
            call.releaseInput()
            call.finish(.failure(CancellationError()))
            return
        }

        if let slot = activeSlot {
            if call.allowsConcurrency {
                startConcurrentCall(call, on: slot)
                return
            }
            slot.waiting.append(call)
            if slot.active == nil {
                pump(slot)
            } else if let active = slot.active,
                      active.isAbandoned,
                      active.standingElapsed,
                      active.isInteractive,
                      !slot.retired,
                      canRotateForAbandonedStall() {
                rotateSlot(slot, spawnNew: true)
            }
            return
        }

        let slot = spawnSlot()
        activeSlot = slot
        if call.allowsConcurrency {
            startConcurrentCall(call, on: slot)
        } else {
            slot.waiting.append(call)
            pump(slot)
        }
    }

    private func startConcurrentCall(_ call: QueuedCall, on slot: ConnectionSlot) {
        guard !slot.retired, !slot.isInvalidated else { return }
        if call.isAbandoned {
            call.releaseInput()
            call.finish(.failure(CancellationError()))
            return
        }
        if let reader = placeReader, !reader.canSendToHelper(for: call.url) {
            call.releaseInput()
            call.finish(.failure(ViewerError.fileReadFailed))
            return
        }
        guard let input = call.input else {
            call.finish(.failure(ViewerError.fileReadFailed))
            return
        }

        slot.activeConcurrentCalls[call.id] = call
        call.startClock = ContinuousClock.now

        let standingSleep = self.effectiveStandingSleep
        let timeoutDuration = self.timeoutDuration
        let callID = call.id
        let slotID = slot.id

        call.standingTimer = Task { [weak self] in
            try? await Task.sleep(for: standingSleep)
            guard !Task.isCancelled else { return }
            await self?.onStandingDelayElapsed(callID: callID, slotID: slotID)
        }

        call.timeoutTimer = Task { [weak self] in
            try? await Task.sleep(for: timeoutDuration)
            guard !Task.isCancelled else { return }
            await self?.onRequestTimedOut(callID: callID, slotID: slotID)
        }

        let transport = slot.transport
        Task.detached { [weak self] in
            let result: Result<any Sendable, Error>
            do {
                result = .success(try await call.execute(transport, input))
            } catch {
                result = .failure(error)
            }
            await self?.onActiveCallFinished(callID: callID, slotID: slotID, result: result)
        }
    }

    private func spawnSlot() -> ConnectionSlot {
        let id = nextSlotID
        nextSlotID += 1
        return ConnectionSlot(id: id, transport: transportFactory())
    }

    private func canRotateForAbandonedStall() -> Bool {
        retiringSlots.allSatisfy { $0.hasEndedForRotation }
    }

    private func pump(_ slot: ConnectionSlot) {
        guard slot.active == nil, !slot.retired, !slot.isInvalidated else { return }

        while !slot.waiting.isEmpty {
            let call = slot.waiting.removeFirst()
            if call.isAbandoned {
                call.releaseInput()
                call.finish(.failure(CancellationError()))
                continue
            }
            if let reader = placeReader, !reader.canSendToHelper(for: call.url) {
                call.releaseInput()
                call.finish(.failure(ViewerError.fileReadFailed))
                continue
            }
            guard let input = call.input else {
                call.finish(.failure(ViewerError.fileReadFailed))
                continue
            }

            slot.active = call
            call.startClock = ContinuousClock.now
            if call.isDecodeFrame {
                healthState = .decoding(generationID: call.id)
            }

            let standingSleep = self.effectiveStandingSleep
            let timeoutDuration = self.timeoutDuration
            let callID = call.id
            let slotID = slot.id

            call.standingTimer = Task { [weak self] in
                try? await Task.sleep(for: standingSleep)
                guard !Task.isCancelled else { return }
                await self?.onStandingDelayElapsed(callID: callID, slotID: slotID)
            }

            call.timeoutTimer = Task { [weak self] in
                try? await Task.sleep(for: timeoutDuration)
                guard !Task.isCancelled else { return }
                await self?.onRequestTimedOut(callID: callID, slotID: slotID)
            }

            let transport = slot.transport
            Task.detached { [weak self] in
                let result: Result<any Sendable, Error>
                do {
                    result = .success(try await call.execute(transport, input))
                } catch {
                    result = .failure(error)
                }
                await self?.onActiveCallFinished(callID: callID, slotID: slotID, result: result)
            }
            return
        }
    }

    private func findSlot(id: UInt64) -> ConnectionSlot? {
        if let activeSlot, activeSlot.id == id { return activeSlot }
        return retiringSlots.first { $0.id == id }
    }

    private func activeCall(id callID: UInt64, in slot: ConnectionSlot) -> QueuedCall? {
        if let active = slot.active, active.id == callID { return active }
        return slot.activeConcurrentCalls[callID]
    }

    private func markCallerCancelled(callID: UInt64) {
        if let slot = activeSlot {
            if let idx = slot.waiting.firstIndex(where: { $0.id == callID }) {
                let call = slot.waiting.remove(at: idx)
                call.isAbandoned = true
                call.wasCallerCancelled = true
                call.releaseInput()
                call.finish(.failure(CancellationError()))
                return
            }
            if let active = slot.active, active.id == callID {
                active.isAbandoned = true
                active.wasCallerCancelled = true
                if active.standingElapsed {
                    placeReader?.markHelperFileAbandoned(id: active.standingID, for: active.url, placeKey: active.placeKey)
                    if active.isInteractive && !slot.retired && !slot.waiting.isEmpty && canRotateForAbandonedStall() {
                        rotateSlot(slot, spawnNew: true)
                    }
                }
                return
            }
            if let concurrentCall = slot.activeConcurrentCalls[callID] {
                concurrentCall.isAbandoned = true
                concurrentCall.wasCallerCancelled = true
                if concurrentCall.standingElapsed {
                    placeReader?.markHelperFileAbandoned(id: concurrentCall.standingID, for: concurrentCall.url, placeKey: concurrentCall.placeKey)
                }
                return
            }
        }
        for slot in retiringSlots {
            if let active = activeCall(id: callID, in: slot) {
                active.isAbandoned = true
                active.wasCallerCancelled = true
                if active.standingElapsed {
                    placeReader?.markHelperFileAbandoned(id: active.standingID, for: active.url, placeKey: active.placeKey)
                }
                return
            }
        }
    }

    private func onStandingDelayElapsed(callID: UInt64, slotID: UInt64) {
        guard let slot = findSlot(id: slotID), let call = activeCall(id: callID, in: slot) else { return }
        call.standingElapsed = true
        placeReader?.markHelperFileGlobal(id: call.standingID, for: call.url, placeKey: call.placeKey)
        if call.isAbandoned {
            placeReader?.markHelperFileAbandoned(id: call.standingID, for: call.url, placeKey: call.placeKey)
            if call.isInteractive && !slot.retired && activeSlot === slot && !slot.waiting.isEmpty && canRotateForAbandonedStall() {
                rotateSlot(slot, spawnNew: true)
            }
        }
    }

    private func onRequestTimedOut(callID: UInt64, slotID: UInt64) {
        guard let slot = findSlot(id: slotID), let call = activeCall(id: callID, in: slot), !call.isFinished else { return }

        call.isAbandoned = true
        if !call.isInspectMetadata {
            slot.hasEndedForRotation = true
        }
        if call.standingElapsed {
            placeReader?.markHelperFileAbandoned(id: call.standingID, for: call.url, placeKey: call.placeKey)
        }

        if call.isDecodeFrame {
            metrics.timeoutCount += 1
            metrics.crashRecoveryCount += 1
            lastFailedFile = call.canonicalFile
            healthState = .failed(error: .helperTimedOut, failedFileKey: LogRedactor.sanitize(call.canonicalFile.lastPathComponent))
        }

        call.finish(.failure(ViewerError.helperTimedOut))

        // Keep the old transport OPEN until the helper actually answers or breaks (`027` R7, T024).
        // Rotate new and queued requests onto a fresh connection.
        if activeSlot === slot {
            rotateSlot(slot, spawnNew: !slot.waiting.isEmpty)
        } else {
            checkPendingRotationOnActiveSlot()
        }
    }

    private func onActiveCallFinished(callID: UInt64, slotID: UInt64, result: Result<any Sendable, Error>) async {
        guard let slot = findSlot(id: slotID) else { return }
        let call: QueuedCall
        if let active = slot.active, active.id == callID {
            call = active
            slot.active = nil
            slot.hasEndedForRotation = true
        } else if let concurrentCall = slot.activeConcurrentCalls.removeValue(forKey: callID) {
            call = concurrentCall
        } else {
            return
        }

        call.standingTimer?.cancel()
        call.standingTimer = nil
        call.timeoutTimer?.cancel()
        call.timeoutTimer = nil
        placeReader?.clearHelperFileStanding(id: call.standingID, for: call.url)
        call.releaseInput()

        let isCrash: Bool = {
            if case .failure(let error) = result {
                if let viewerError = error as? ViewerError {
                    return viewerError == .helperCrashed
                }
                return true
            }
            return false
        }()

        // Update state if caller was still waiting for this request.
        if !call.isFinished {
            switch result {
            case .success:
                if call.isDecodeFrame {
                    if !call.wasCallerCancelled {
                        healthState = .idle
                        lastFailedFile = nil
                    } else if case .decoding = healthState {
                        healthState = .idle
                    }
                }
                if call.wasCallerCancelled {
                    call.finish(.failure(CancellationError()))
                } else {
                    call.finish(result)
                }
            case .failure(let error):
                let mappedError = (error as? ViewerError) ?? .helperCrashed
                if call.wasCallerCancelled {
                    if call.isDecodeFrame, case .decoding = healthState {
                        healthState = .idle
                    }
                    call.finish(.failure(CancellationError()))
                } else {
                    if call.isDecodeFrame {
                        if mappedError == .fileReadFailed {
                            if lastFailedFile == call.canonicalFile {
                                lastFailedFile = nil
                                healthState = .idle
                            } else if case .decoding = healthState {
                                healthState = .idle
                            }
                        } else {
                            if mappedError == .decodeFailed {
                                metrics.staleResponseDroppedCount += 1
                            }
                            if mappedError == .helperCrashed {
                                metrics.crashRecoveryCount += 1
                            }
                            lastFailedFile = call.canonicalFile
                            healthState = .failed(error: mappedError, failedFileKey: LogRedactor.sanitize(call.canonicalFile.lastPathComponent))
                        }
                    }
                    call.finish(.failure(mappedError))
                }
            }
        }

        if isCrash {
            if !slot.isInvalidated {
                slot.isInvalidated = true
                await slot.transport.invalidate()
            }
            let pending = slot.waiting
            slot.waiting.removeAll()
            for item in pending {
                item.releaseInput()
                item.finish(.failure(ViewerError.helperCrashed))
            }
            let remainingConcurrent = Array(slot.activeConcurrentCalls.values)
            for item in remainingConcurrent {
                item.standingTimer?.cancel()
                item.standingTimer = nil
                item.timeoutTimer?.cancel()
                item.timeoutTimer = nil
                placeReader?.clearHelperFileStanding(id: item.standingID, for: item.url)
                // Do NOT release `item.input` here: `item`'s detached task may still be encoding
                // its `FileHandle` inside `NSXPCConnection`. `onActiveCallFinished` releases it safely.
                item.finish(.failure(item.wasCallerCancelled ? CancellationError() : ViewerError.helperCrashed))
            }
            if activeSlot === slot { activeSlot = nil }
            retiringSlots.removeAll { $0 === slot }
        } else if slot.retired {
            if !slot.hasActiveCalls {
                if !slot.isInvalidated {
                    slot.isInvalidated = true
                    await slot.transport.invalidate()
                }
                retiringSlots.removeAll { $0 === slot }
            }
        } else {
            pump(slot)
        }

        checkPendingRotationOnActiveSlot()
    }

    private func rotateSlot(_ slot: ConnectionSlot, spawnNew: Bool) {
        guard activeSlot === slot else { return }
        slot.retired = true
        retiringSlots.append(slot)
        activeSlot = nil

        let pending = slot.waiting
        slot.waiting.removeAll()

        guard spawnNew && !hasEndedSession && !pending.isEmpty else {
            for item in pending {
                item.releaseInput()
                item.finish(.failure(CancellationError()))
            }
            return
        }

        let newSlot = spawnSlot()
        activeSlot = newSlot

        // Migrate waiting requests to the new connection, each with a freshly opened file (`027` R7).
        for item in pending {
            if item.isAbandoned {
                item.releaseInput()
                item.finish(.failure(CancellationError()))
                continue
            }
            item.releaseInput()
            Task { [weak self] in
                guard let self else { return }
                do {
                    let reopened = try await item.reopen()
                    await self.enqueueMigrated(item, with: reopened)
                } catch {
                    item.finish(.failure(error))
                }
            }
        }
    }

    private func enqueueMigrated(_ call: QueuedCall, with input: OpenedInput) {
        guard !call.isAbandoned, !hasEndedSession else {
            input.release()
            call.finish(.failure(CancellationError()))
            return
        }
        call.input = input
        if let slot = activeSlot {
            slot.waiting.append(call)
            pump(slot)
        } else {
            let slot = spawnSlot()
            activeSlot = slot
            slot.waiting.append(call)
            pump(slot)
        }
    }

    private func checkPendingRotationOnActiveSlot() {
        guard let slot = activeSlot,
              let active = slot.active,
              active.isAbandoned,
              active.standingElapsed,
              active.isInteractive,
              !slot.retired,
              !slot.waiting.isEmpty,
              canRotateForAbandonedStall() else { return }
        rotateSlot(slot, spawnNew: true)
    }

    // MARK: - Off-actor file opening & snapshot helpers

    private nonisolated func openInputOffActor(url: URL, checkReaderLimits: Bool) async throws -> OpenedInput {
        guard let reader = placeReader else {
            let handle = try OrdinaryFile.open(url)
            let snap = FileSnapshot(of: handle)
            return OpenedInput(opened: nil, rawHandle: handle, diskSnapshot: nil, fileSnapshot: snap)
        }

        let bookmark: Data
        if let provided = bookmarkProvider?(url) {
            bookmark = provided
        } else {
            bookmark = try await withCheckedThrowingContinuation { continuation in
                PlaceAccess.runBookmarkWork {
                    do {
                        continuation.resume(returning: try reader.access.plainBookmark(url))
                    } catch {
                        continuation.resume(throwing: ViewerError.fileReadFailed)
                    }
                }
            }
        }

        let box = OSAllocatedUnfairLock<Result<OpenedFile, Error>?>(initialState: nil)
        let opened: OpenedFile = try await withCheckedThrowingContinuation { continuation in
            reader.openFile(bookmark: bookmark, url: url, readingClass: self.readingClass) { result in
                let mapped: Result<OpenedFile, Error> = result.mapError(Self.mapReaderError)
                box.withLock { $0 = mapped }
                continuation.resume(with: mapped)
            }
        }
        _ = box.withLock { $0 }
        return OpenedInput(opened: opened, rawHandle: nil, diskSnapshot: opened.snapshot, fileSnapshot: FileSnapshot(of: opened.handle))
    }

    private nonisolated static func mapReaderError(_ error: PlaceReaderError) -> Error {
        switch error {
        case .cancelled: return CancellationError()
        case .notReachable: return ViewerError.fileReadFailed
        case .readingFailed(let disk):
            switch disk {
            case .accessDenied, .pathEscapeRejected: return ViewerError.sandboxAccessDenied
            case .symlinkRejected: return ViewerError.symlinkRejected
            case .unsupportedFormat: return ViewerError.unsupportedFormat
            case .notFound, .readFailed, .invalidReply, .serviceUnavailable, .bookmarkUnresolvable:
                return ViewerError.fileReadFailed
            }
        }
    }

    private func recordSnapshotPair(_ file: FileSnapshot, _ disk: DiskFileSnapshot) {
        recentSnapshots.removeAll { $0.0 == file }
        recentSnapshots.append((file, disk))
        if recentSnapshots.count > 16 {
            recentSnapshots.removeFirst(recentSnapshots.count - 16)
        }
    }

    private func knownDiskSnapshot(for file: FileSnapshot) -> DiskFileSnapshot? {
        recentSnapshots.last { $0.0 == file }?.1
    }

    private func snapshotMatches(input: OpenedInput, shown: FileSnapshot) -> Bool {
        if let disk = input.diskSnapshot, let known = knownDiskSnapshot(for: shown) {
            return disk == known
        }
        return FileSnapshot(of: input.handle) == shown
    }

    private func fileAtURLMatches(url: URL, shown: FileSnapshot) async -> Bool {
        guard let reader = placeReader else {
            return FileSnapshot(of: url) == shown
        }
        let bookmark: Data
        if let provided = bookmarkProvider?(url) {
            bookmark = provided
        } else if let plain = await withCheckedContinuation({ (continuation: CheckedContinuation<Data?, Never>) in
            PlaceAccess.runBookmarkWork {
                continuation.resume(returning: try? reader.access.plainBookmark(url))
            }
        }) {
            bookmark = plain
        } else {
            return false
        }
        let state: Result<DiskFileState, PlaceReaderError> = await withCheckedContinuation { continuation in
            reader.fileState(bookmark: bookmark, url: url, readingClass: .background) { result in
                continuation.resume(returning: result)
            }
        }
        switch state {
        case .success(.notFound):
            return false
        case .success(.available):
            if let known = knownDiskSnapshot(for: shown),
               let reopened = try? await openInputOffActor(url: url, checkReaderLimits: false) {
                defer { reopened.release() }
                return reopened.diskSnapshot == known
            }
            return FileSnapshot(of: url) == shown
        case .success(.unreadable), .failure:
            return true
        }
    }
}

// MARK: - LiveNSXPCTransport & IsolatedDecoderClient WebM Support (022, C1, FR-008, FR-015)

extension LiveNSXPCTransport {
    public func inspectWebM(
        generationID: UInt64,
        fileHandle: FileHandle,
        maxFileSizeBytes: UInt64,
        maxElements: Int
    ) async throws -> WebMContainerMetadata {
        let clampedFile = min(maxFileSizeBytes, WebMParserLimits.maxFileSizeBytes)
        let clampedElems = min(max(1, maxElements), WebMParserLimits.maxElementsPerCall)
        return try await withCheckedThrowingContinuation { continuation in
            let conn = activeConnection {}
            let guardBox = ReplyGuard()
            guard let proxy = conn?.remoteObjectProxyWithErrorHandler({ _ in
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.fileReadFailed)
            }) as? ImageViewerDecoderXPCProtocol else {
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.fileReadFailed)
                return
            }

            proxy.inspectWebM(
                generationID: generationID,
                fileHandle: fileHandle,
                maxFileSizeBytes: Int64(clamping: clampedFile),
                maxElements: Int64(clampedElems)
            ) { data, errorCode in
                guard guardBox.tryFinish() else { return }
                if let code = errorCode?.intValue, let err = ViewerError(rawValue: code) {
                    continuation.resume(throwing: err)
                    return
                }
                guard let data, data.count <= 16 * 1024 * 1024,
                      let metadata = try? JSONDecoder().decode(WebMContainerMetadata.self, from: data) else {
                    continuation.resume(throwing: ViewerError.decodeFailed)
                    return
                }
                continuation.resume(returning: metadata)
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
        maxClusterBytes: Int,
        maxFrameBytes: Int,
        maxElements: Int
    ) async throws -> WebMClusterPackets {
        let clampedCluster = min(max(1, maxClusterBytes), WebMParserLimits.maxClusterBufferBytes)
        let clampedFrame = min(max(1, maxFrameBytes), WebMParserLimits.maxFrameBytes)
        let clampedElems = min(max(1, maxElements), WebMParserLimits.maxElementsPerCall)
        return try await withCheckedThrowingContinuation { continuation in
            let conn = activeConnection {}
            let guardBox = ReplyGuard()
            guard let proxy = conn?.remoteObjectProxyWithErrorHandler({ _ in
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.fileReadFailed)
            }) as? ImageViewerDecoderXPCProtocol else {
                guard guardBox.tryFinish() else { return }
                continuation.resume(throwing: ViewerError.fileReadFailed)
                return
            }

            proxy.readWebMClusterPackets(
                generationID: generationID,
                fileHandle: fileHandle,
                clusterOffset: clusterOffset,
                videoTrackNumber: videoTrackNumber,
                alphaMode: alphaMode,
                timecodeScaleNanoseconds: timecodeScaleNanoseconds,
                maxClusterBytes: Int64(clampedCluster),
                maxFrameBytes: Int64(clampedFrame),
                maxElements: Int64(clampedElems)
            ) { data, errorCode in
                guard guardBox.tryFinish() else { return }
                if let code = errorCode?.intValue, let err = ViewerError(rawValue: code) {
                    continuation.resume(throwing: err)
                    return
                }
                guard let data, data.count <= WebMParserLimits.maxClusterBufferBytes + 1_048_576 else {
                    continuation.resume(throwing: ViewerError.decodeFailed)
                    return
                }
                do {
                    let packets = try WebMClusterPackets.decodeBinary(data)
                    continuation.resume(returning: packets)
                } catch {
                    continuation.resume(throwing: ViewerError.decodeFailed)
                }
            }
        }
    }
}

extension IsolatedDecoderClient {
    /// Opens an untrusted `.webm` file via `PlaceReader`/`FileReaderService.xpc` (or `OrdinaryFile.open`
    /// symlink-rejecting check when no reader is attached) and inspects it inside `DecoderService.xpc`
    /// with a `15 s` XPC timeout and `0` automatic retries (`022`, `C1`, `FR-008`, `FR-015`).
    /// Holds a `FileHandle` opened through `PlaceReader` / `FileReaderService.xpc` (or `OrdinaryFile.open`
    /// when no `PlaceReader` is configured) so callers keep `30 s` silent-volume cancellation and symlink rejection.
    public final class OpenedWebMInput: @unchecked Sendable {
        public let fileHandle: FileHandle
        private let onRelease: @Sendable () -> Void
        private let lock = NSLock()
        private var released = false

        fileprivate init(fileHandle: FileHandle, onRelease: @escaping @Sendable () -> Void) {
            self.fileHandle = fileHandle
            self.onRelease = onRelease
        }

        public func release() {
            let shouldRelease = lock.withLock { () -> Bool in
                guard !released else { return false }
                released = true
                return true
            }
            if shouldRelease { onRelease() }
        }
    }

    public func openWebMInput(url: URL) async throws -> OpenedWebMInput {
        let input = try await openInputOffActor(url: url, checkReaderLimits: false)
        return OpenedWebMInput(fileHandle: input.handle) {
            input.release()
        }
    }

    public func inspectWebM(
        url: URL,
        generationID: UInt64 = 1,
        maxFileSizeBytes: UInt64 = WebMParserLimits.maxFileSizeBytes,
        maxElements: Int = WebMParserLimits.maxElementsPerCall
    ) async throws -> WebMContainerMetadata {
        let input = try await openInputOffActor(url: url, checkReaderLimits: false)
        defer { input.release() }
        return try await inspectWebM(
            fileHandle: input.handle,
            generationID: generationID,
            maxFileSizeBytes: maxFileSizeBytes,
            maxElements: maxElements
        )
    }

    public func inspectWebM(
        fileHandle: FileHandle,
        generationID: UInt64 = 1,
        maxFileSizeBytes: UInt64 = WebMParserLimits.maxFileSizeBytes,
        maxElements: Int = WebMParserLimits.maxElementsPerCall
    ) async throws -> WebMContainerMetadata {
        let transport = transportFactory()
        return try await runWithTimeout(seconds: WebMParserLimits.xpcTimeoutSeconds) {
            try await transport.inspectWebM(
                generationID: generationID,
                fileHandle: fileHandle,
                maxFileSizeBytes: maxFileSizeBytes,
                maxElements: maxElements
            )
        }
    }

    public func readWebMClusterPackets(
        fileHandle: FileHandle,
        clusterOffset: UInt64,
        videoTrackNumber: UInt64,
        alphaMode: Bool,
        timecodeScaleNanoseconds: UInt64,
        generationID: UInt64 = 1,
        maxClusterBytes: Int = WebMParserLimits.maxClusterBufferBytes,
        maxFrameBytes: Int = WebMParserLimits.maxFrameBytes,
        maxElements: Int = WebMParserLimits.maxElementsPerCall
    ) async throws -> WebMClusterPackets {
        let transport = transportFactory()
        return try await runWithTimeout(seconds: WebMParserLimits.xpcTimeoutSeconds) {
            try await transport.readWebMClusterPackets(
                generationID: generationID,
                fileHandle: fileHandle,
                clusterOffset: clusterOffset,
                videoTrackNumber: videoTrackNumber,
                alphaMode: alphaMode,
                timecodeScaleNanoseconds: timecodeScaleNanoseconds,
                maxClusterBytes: maxClusterBytes,
                maxFrameBytes: maxFrameBytes,
                maxElements: maxElements
            )
        }
    }

    private func runWithTimeout<T: Sendable>(
        seconds: Int,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let guardBox = ReplyGuard()
        return try await withCheckedThrowingContinuation { continuation in
            let timerTask = Task.detached {
                do {
                    try await Task.sleep(for: .seconds(seconds))
                    if guardBox.tryFinish() {
                        continuation.resume(throwing: ViewerError.fileReadFailed)
                    }
                } catch {
                    // Cancelled when operation finishes first.
                }
            }
            Task.detached {
                defer { timerTask.cancel() }
                do {
                    let value = try await operation()
                    if guardBox.tryFinish() {
                        continuation.resume(returning: value)
                    }
                } catch let viewerError as ViewerError {
                    guard guardBox.tryFinish() else { return }
                    switch viewerError {
                    case .helperCrashed, .helperTimedOut, .helperUnavailable:
                        continuation.resume(throwing: ViewerError.fileReadFailed)
                    default:
                        continuation.resume(throwing: viewerError)
                    }
                } catch {
                    if guardBox.tryFinish() {
                        continuation.resume(throwing: ViewerError.fileReadFailed)
                    }
                }
            }
        }
    }
}
