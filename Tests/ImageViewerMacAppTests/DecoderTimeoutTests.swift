import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// Helper that never replies. Like the live XPC transport, a pending call ignores task cancellation
/// and ends only when `invalidate()` fails it with `.helperCrashed`.
private final class SilentTransport: DecoderXPCTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [CheckedContinuation<Void, Error>] = []
    private var _invalidateCount = 0

    var pendingCount: Int { lock.withLock { pending.count } }
    var invalidateCount: Int { lock.withLock { _invalidateCount } }

    private func waitForever() async throws -> Never {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock { pending.append(continuation) }
        }
        throw ViewerError.decodeFailed
    }

    /// Ends the pending calls without counting as an invalidation by the client.
    func failPending() {
        let dropped = lock.withLock {
            defer { pending.removeAll() }
            return pending
        }
        for continuation in dropped { continuation.resume(throwing: ViewerError.helperCrashed) }
    }

    func invalidate() async {
        lock.withLock { _invalidateCount += 1 }
        failPending()
    }

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
        try await waitForever()
    }

    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        try await waitForever()
    }

    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        try await waitForever()
    }

    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
        try await waitForever()
    }

    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        try await waitForever()
    }

    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        try await waitForever()
    }
}

@Suite("Decoder timeout with a helper that never replies (FR-004)")
struct DecoderTimeoutTests {
    private func makeFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("iv-timeout-\(UUID().uuidString).png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: url)
        return url
    }

    private func waitUntil(_ what: Comment, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while ContinuousClock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("timed out: \(what)")
    }

    /// Returns the request's error. If the client never invalidates the transport, the pending call is
    /// failed after `limit`, so a regression fails the test instead of hanging the run.
    private func outcome(of request: Task<Void, Error>, on transport: SilentTransport, limit: Duration = .seconds(20)) async -> Error? {
        let watchdog = Task {
            try await Task.sleep(for: limit)
            Issue.record("the client did not end the request by itself")
            transport.failPending()
        }
        defer { watchdog.cancel() }
        do {
            try await request.value
            return nil
        } catch {
            return error
        }
    }

    enum Operation: CaseIterable {
        case inspectMetadata, decodeFrame, decodeThumbnail, indexArchive, decodeArchiveEntry, decodeArchiveThumbnail

        func run(_ client: IsolatedDecoderClient, _ url: URL) async throws {
            let entry = ArchiveEntryDescriptor(
                id: "a.png", displayName: "a.png", localHeaderOffset: 0, compressedSize: 4, uncompressedSize: 4,
                compressionMethod: 0, generalPurposeFlags: 0, crc32: 0, isEncrypted: false
            )
            switch self {
            case .inspectMetadata: _ = try await client.inspectMetadata(url: url, generationID: 1)
            case .decodeFrame: _ = try await client.decodeFrame(url: url, generationID: 1)
            case .decodeThumbnail: _ = try await client.decodeThumbnail(url: url, generationID: 1)
            case .indexArchive: _ = try await client.indexArchive(url: url, generationID: 1)
            case .decodeArchiveEntry:
                _ = try await client.decodeArchiveEntry(url: url, generationID: 1, descriptor: entry, passwordData: nil)
            case .decodeArchiveThumbnail:
                _ = try await client.decodeArchiveThumbnail(url: url, generationID: 1, descriptor: entry, passwordData: nil)
            }
        }
    }

    @Test("Every request times out while keeping the silent connection open until the helper answers (T024)", arguments: Operation.allCases)
    func silentHelperTimesOut(operation: Operation) async throws {
        let url = try makeFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let transport = SilentTransport()
        let client = IsolatedDecoderClient(timeoutDuration: .milliseconds(80)) { transport }

        let error = await outcome(of: Task { try await operation.run(client, url) }, on: transport)
        #expect(error as? ViewerError == .helperTimedOut)
        // Connection stays open until the stand-in helper answers.
        #expect(transport.invalidateCount == 0)
        #expect(transport.pendingCount == 1)

        // When the stand-in answers, the retired connection closes immediately.
        transport.failPending()
        try await waitUntil("retired connection closed after helper answer") { transport.invalidateCount == 1 }
        #expect(transport.pendingCount == 0)
    }

    @Test("Cancelling the caller leaves the shared helper and other requests alone")
    func cancellationKeepsTransport() async throws {
        let url = try makeFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let transport = SilentTransport()
        let client = IsolatedDecoderClient(timeoutDuration: .seconds(300)) { transport }
        let cancelled = Task { try await Operation.decodeThumbnail.run(client, url) }
        try await waitUntil("first call active on serialized connection") { transport.pendingCount == 1 }
        let other = Task { try await Operation.decodeThumbnail.run(client, url) }
        try await Task.sleep(for: .milliseconds(30))

        cancelled.cancel()
        try await Task.sleep(for: .milliseconds(100))
        #expect(transport.invalidateCount == 0)
        #expect(transport.pendingCount == 1)

        // The helper ends the active call: the cancelled one reports cancellation and the queued one reports helperCrashed.
        transport.failPending()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        await #expect(throws: ViewerError.helperCrashed) { try await other.value }
    }

    @Test("A cancelled request to a helper that never replies still ends at the timeout and closes when answered (T024)")
    func cancelledRequestStillTimesOut() async throws {
        let url = try makeFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let transport = SilentTransport()
        let client = IsolatedDecoderClient(timeoutDuration: .seconds(1)) { transport }
        let request = Task { try await Operation.decodeThumbnail.run(client, url) }
        try await waitUntil("call pending") { transport.pendingCount == 1 }
        request.cancel()

        let error = await outcome(of: request, on: transport)
        #expect(error as? ViewerError == .helperTimedOut)
        // Connection stays open until the stand-in helper answers.
        #expect(transport.invalidateCount == 0)
        #expect(transport.pendingCount == 1)

        transport.failPending()
        try await waitUntil("retired connection closed after helper answer") { transport.invalidateCount == 1 }
        #expect(transport.pendingCount == 0)
    }
}
