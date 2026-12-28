import Foundation
import IOSurface
@testable import ImageViewerCore
@testable import ImageViewerDecoderService
@testable import ImageViewerMacApp

/// Test-only `DecoderXPCTransport` (contract C3): archive indexing runs the real `ZipArchiveReader`
/// in-process on real fixture bytes. Pixel decoding is reported unavailable, which the model
/// already handles as a helper failure. Production always uses `LiveNSXPCTransport`.
final class InProcessArchiveTransport: DecoderXPCTransport, @unchecked Sendable {
    /// Reply for `inspectMetadata`; `nil` reports the helper as unavailable.
    let metadata: DecodedFrameMetadata?

    init(metadata: DecodedFrameMetadata? = nil) { self.metadata = metadata }

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
        if let metadata { return metadata }
        throw ViewerError.helperUnavailable
    }

    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }

    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }

    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
        do {
            return try ZipArchiveReader.indexArchive(fileHandle: fileHandle, maxEntries: maxEntries, sortMode: sortMode)
        } catch {
            throw IsolatedImageDecoder.mapError(error)
        }
    }

    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }

    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }

    func invalidate() async {}
}

@MainActor
enum GalleryTestModel {
    /// A real `MacViewerModel` whose decoder client indexes archives in-process (test transport only).
    static func make(settingsDir: URL) -> MacViewerModel {
        let client = IsolatedDecoderClient(transportFactory: { InProcessArchiveTransport() })
        let context = ViewerAppContext(
            settingsStore: SettingsStore(fileURL: settingsDir.appendingPathComponent("settings.json")),
            locationAccess: .direct
        )
        let model = MacViewerModel(
            context: context,
            isolatedDecoderClient: client
        )
        // The boundary hint waits 2 s for the second press, which a busy machine can miss with the real clock.
        model.gallery.arbiter = BoundaryAdvanceArbiter(clock: ManualClock())
        return model
    }
}

/// Runs the recognition code of the helper in this process, through the same call and the same encoded reply.
final class InProcessRecognitionTransport: DecoderXPCTransport, @unchecked Sendable {
    private let base = InProcessArchiveTransport()
    private let decoder = IsolatedImageDecoder()

    func recognizeText(generationID: UInt64, fileHandle: FileHandle, source: RecognitionSource, limits: ResourceLimits) async throws -> RecognitionReply {
        try await ask(source, RecognitionReply.init(data:)) { [decoder] in
            decoder.recognizeText(generationID: generationID, fileHandle: fileHandle, frameIndex: $0, descriptorData: $1, passwordData: $2,
                                  maxPixelCount: limits.maxPixelCount, maxCompressedBytes: limits.maxCompressedFileBytes, reply: $3)
        }
    }

    func readCodes(generationID: UInt64, fileHandle: FileHandle, source: RecognitionSource, limits: ResourceLimits) async throws -> RecognizedCodesReply {
        try await ask(source, RecognizedCodesReply.init(data:)) { [decoder] in
            decoder.readQRCodes(generationID: generationID, fileHandle: fileHandle, frameIndex: $0, descriptorData: $1, passwordData: $2,
                                maxPixelCount: limits.maxPixelCount, maxCompressedBytes: limits.maxCompressedFileBytes, reply: $3)
        }
    }

    private func ask<Reply: Sendable>(_ source: RecognitionSource, _ check: @escaping @Sendable (Data) -> Reply?,
                                      _ call: (Int, Data?, Data?, @escaping (Data?, NSNumber?) -> Void) -> Void) async throws -> Reply {
        var (frameIndex, descriptor, password): (Int, Data?, Data?) = (0, nil, nil)
        switch source {
        case .frame(let index): frameIndex = index
        case .archiveEntry(let entry, let data, let index): (frameIndex, descriptor, password) = (index, try JSONEncoder().encode(entry), data)
        }
        return try await withCheckedThrowingContinuation { continuation in
            call(frameIndex, descriptor, password) { data, code in
                if let code { return continuation.resume(throwing: ViewerError(rawValue: code.intValue) ?? .decodeFailed) }
                guard let reply = data.flatMap(check) else { return continuation.resume(throwing: ViewerError.decodeFailed) }
                continuation.resume(returning: reply)
            }
        }
    }
    func invalidate() async { decoder.cancelRecognitions() }

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
        try await base.inspectMetadata(generationID: generationID, fileHandle: fileHandle, limits: limits)
    }
    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.helperUnavailable }
    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.helperUnavailable }
    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
        try await base.indexArchive(generationID: generationID, fileHandle: fileHandle, maxEntries: maxEntries, sortMode: sortMode)
    }
    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.helperUnavailable }
    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.helperUnavailable }
}
