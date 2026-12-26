import Foundation
import Testing
import os
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// Holds every archive reply back while it is closed, so a test decides when an archive has been read
/// (`019` T105). The reading itself is the real one of `InProcessArchiveTransport`.
final class ArchiveGate: Sendable {
    private struct State { var isClosed = false; var waiting: [CheckedContinuation<Void, Never>] = []; var passed = 0 }
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// How many replies are held back now.
    var waitingCount: Int { state.withLock { $0.waiting.count } }
    /// How many replies have been asked for.
    var askedCount: Int { state.withLock { $0.passed } }

    func close() { state.withLock { $0.isClosed = true } }

    func open() {
        let waiting = state.withLock { state in
            defer { state.waiting = []; state.isClosed = false }
            return state.waiting
        }
        for waiter in waiting { waiter.resume() }
    }

    /// Lets only the oldest reply go. The gate stays closed for the others.
    func openFirst() {
        state.withLock { $0.waiting.isEmpty ? nil : $0.waiting.removeFirst() }?.resume()
    }

    func pass() async {
        await withCheckedContinuation { continuation in
            let isClosed = state.withLock { state in
                state.passed += 1
                if state.isClosed { state.waiting.append(continuation) }
                return state.isClosed
            }
            if !isClosed { continuation.resume() }
        }
    }
}

final class GatedArchiveTransport: DecoderXPCTransport, Sendable {
    private let base = InProcessArchiveTransport()
    private let gate: ArchiveGate
    private let dates: ArchiveGate
    private let pictures: ArchiveGate
    private let decoder: any DecoderXPCTransport

    /// `dates` holds the replies for capture dates back and counts them. `pictures` does the same for the pictures of the
    /// viewer, not for thumbnails: this transport cannot decode, so each of these replies becomes a message (`019` T154),
    /// unless `decoder` decodes them. Like the real helper, it answers `decodeFailed` for an entry whose password is wrong; here every one is.
    init(gate: ArchiveGate = ArchiveGate(), dates: ArchiveGate = ArchiveGate(), pictures: ArchiveGate = ArchiveGate(),
         decoder: any DecoderXPCTransport = InProcessArchiveTransport()) {
        self.gate = gate
        self.dates = dates
        self.pictures = pictures
        self.decoder = decoder
    }

    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
        let result: Result<ArchiveIndexResult, Error>
        do {
            result = .success(try await base.indexArchive(generationID: generationID, fileHandle: fileHandle, maxEntries: maxEntries, sortMode: sortMode))
        } catch { result = .failure(error) }
        await gate.pass()
        return try result.get()
    }

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
        await dates.pass()
        return try await base.inspectMetadata(generationID: generationID, fileHandle: fileHandle, limits: limits)
    }

    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        await pictures.pass()
        return try await decoder.decodeFrame(generationID: generationID, fileHandle: fileHandle, frameIndex: frameIndex, limits: limits)
    }

    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        try await base.decodeThumbnail(generationID: generationID, fileHandle: fileHandle, maxPixelSize: maxPixelSize, limits: limits)
    }

    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        await pictures.pass()
        if descriptor.isEncrypted { throw ViewerError.decodeFailed }
        return try await base.decodeArchiveEntry(generationID: generationID, fileHandle: fileHandle, descriptor: descriptor, passwordData: passwordData, frameIndex: frameIndex, limits: limits)
    }

    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        try await base.decodeArchiveThumbnail(generationID: generationID, fileHandle: fileHandle, descriptor: descriptor, passwordData: passwordData, maxPixelSize: maxPixelSize, limits: limits)
    }

    func invalidate() async {}
}

@MainActor
extension MacViewerModel {
    /// Lets the held replies for pictures go and waits for the message that the one of the shown picture causes. A test that
    /// clears or compares `diagnosticMessage` does this first, because the message can come at any time (`019` T154).
    func receivePictureMessage(from pictures: ArchiveGate) async throws {
        diagnosticMessage = nil
        pictures.open()
        await decodeTask?.value
        try #require(diagnosticMessage == LocalizedStrings.message(for: .helperUnavailable, locale: settings.locale))
    }
}
