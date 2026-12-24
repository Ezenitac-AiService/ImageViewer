import Foundation
import IOSurface
@testable import ImageViewerCore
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
            throw ViewerError.decodeFailed
        }
    }

    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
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
        let model = MacViewerModel(
            settingsStore: SettingsStore(fileURL: settingsDir.appendingPathComponent("settings.json")),
            isolatedDecoderClient: client
        )
        // The boundary hint waits 2 s for the second press, which a busy machine can miss with the real clock.
        model.gallery.arbiter = BoundaryAdvanceArbiter(clock: ManualClock())
        return model
    }
}
