import CoreVideo
import Foundation
import IOSurface
import Synchronization
import Testing
import os
@testable import ImageViewerCore
@testable import ImageViewerMacApp

private final class FaultInjectingTransport: DecoderXPCTransport, @unchecked Sendable {
    enum Mode {
        case success(width: Int, height: Int)
        case crash
        /// Fails after 300 ms.
        case crashSlowly
        case hang
        case wrongGeneration(UInt64)
        case readError
        case mismatchedSurface
    }

    /// The test reads and changes these while a request runs on another thread.
    private struct State {
        var mode: Mode
        var callCount = 0
        var invalidateCount = 0
    }

    private let state: OSAllocatedUnfairLock<State>
    var mode: Mode {
        get { state.withLock { $0.mode } }
        set { state.withLock { $0.mode = newValue } }
    }
    var callCount: Int { state.withLock { $0.callCount } }
    var invalidateCount: Int { state.withLock { $0.invalidateCount } }

    init(mode: Mode) {
        state = OSAllocatedUnfairLock(initialState: State(mode: mode))
    }

    private func nextMode() -> Mode {
        state.withLock {
            $0.callCount += 1
            return $0.mode
        }
    }

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
        throw ViewerError.decodeFailed
    }

    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        let current = nextMode()
        switch current {
        case .crash:
            throw ViewerError.helperCrashed
        case .crashSlowly:
            try await Task.sleep(for: .milliseconds(300))
            throw ViewerError.helperCrashed
        case .hang:
            try await Task.sleep(for: .seconds(5))
            throw ViewerError.helperTimedOut
        case .wrongGeneration(let staleID):
            return try makeFrame(generationID: staleID, width: 16, height: 16)
        case .readError:
            throw ViewerError.fileReadFailed
        case .mismatchedSurface:
            let frame = try makeFrame(generationID: generationID, width: 16, height: 16)
            let mismatched = DecodedFrameMetadata(
                generationID: generationID,
                format: .png,
                pixelWidth: 32,
                pixelHeight: 32,
                frameCount: 1,
                fileSizeBytes: 128,
                exifOrientation: .up,
                frameDurationSeconds: 0.1,
                colorSpace: frame.metadata.colorSpace,
                declaredPixelFormat: .bgra8
            )
            return IsolatedDecodedFrame(surface: frame.surface, metadata: mismatched)
        case .success(let w, let h):
            return try makeFrame(generationID: generationID, width: w, height: h)
        }
    }

    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        try await decodeFrame(generationID: generationID, fileHandle: fileHandle, frameIndex: 0, limits: limits)
    }

    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
        throw ViewerError.decodeFailed
    }

    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        try await decodeFrame(generationID: generationID, fileHandle: fileHandle, frameIndex: frameIndex, limits: limits)
    }

    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        try await decodeFrame(generationID: generationID, fileHandle: fileHandle, frameIndex: 0, limits: limits)
    }

    private func recordInvalidate() {
        state.withLock { $0.invalidateCount += 1 }
    }

    func invalidate() async {
        recordInvalidate()
    }

    private func makeFrame(generationID: UInt64, width: Int, height: Int) throws -> IsolatedDecodedFrame {
        let props: [IOSurfacePropertyKey: Any] = [
            .width: width,
            .height: height,
            .pixelFormat: kCVPixelFormatType_32BGRA,
            .bytesPerElement: 4,
        ]
        guard let surface = IOSurface(properties: props) else {
            throw ViewerError.decodeFailed
        }
        let metadata = DecodedFrameMetadata(
            generationID: generationID,
            format: .png,
            pixelWidth: width,
            pixelHeight: height,
            frameCount: 1,
            fileSizeBytes: 128,
            exifOrientation: .up,
            frameDurationSeconds: 0.1,
            colorSpace: ColorSpacePayload(canonicalName: "kCGColorSpaceSRGB", iccProfileData: nil),
            declaredPixelFormat: .bgra8
        )
        return IsolatedDecodedFrame(surface: surface, metadata: metadata)
    }
}

private final class SpawnCounter: @unchecked Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (count: 0, lastTransport: FaultInjectingTransport?.none))
    var count: Int { state.withLock { $0.count } }
    var lastTransport: FaultInjectingTransport? { state.withLock { $0.lastTransport } }

    func next(_ mode: FaultInjectingTransport.Mode) -> FaultInjectingTransport {
        let t = FaultInjectingTransport(mode: mode)
        state.withLock { $0 = ($0.count + 1, t) }
        return t
    }
}

/// `019` T031 (R8): all windows share one helper process, so losing it also fails a decode that runs
/// in another window. This records the behavior; it is not a guarantee we want to keep.
@Suite("019 Helper loss across windows (T031)")
struct HelperLossAcrossSessionsTests {
    @Test("A second session shows its file as failed once, does not retry by itself, and works on the next selection")
    func secondSessionFailsOnceThenRecovers() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-r8-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: file)
        // Both sessions' first connection reaches the helper that is lost; the next one a new helper.
        let counters = [SpawnCounter(), SpawnCounter()]
        let sessions = counters.map { counter in
            IsolatedDecoderClient(timeoutDuration: .milliseconds(250)) {
                counter.count == 0 ? counter.next(.crash) : counter.next(.success(width: 32, height: 32))
            }
        }
        for client in sessions {
            await #expect(throws: ViewerError.self) { _ = try await client.decodeFrame(url: file, generationID: 1) }
        }
        #expect(counters.map(\.count) == [1, 1])  // no retry by itself
        let next = dir.appendingPathComponent("b.png")
        try FileManager.default.copyItem(at: file, to: next)
        let frame = try await sessions[1].decodeFrame(url: next, generationID: 2)
        #expect(frame.metadata.pixelWidth == 32)
        #expect(counters.map(\.count) == [1, 2])
    }
}

@Suite("009 IsolatedDecoderClient Fault-Injection Tests")
struct IsolatedDecoderClientTests {
    private func makeTempFile(name: String) throws -> (URL, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-xpc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(name)
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: file)
        return (dir, file)
    }

    @Test("OrdinaryFile rejects symlinks with O_NOFOLLOW and FileSnapshot captures device and inode (T151 F11)")
    func ordinaryFileRejectsSymlinkAndSnapshotHasIdentity() throws {
        let (dir, file) = try makeTempFile(name: "real.png")
        defer { try? FileManager.default.removeItem(at: dir) }
        let link = dir.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(throws: ViewerError.symlinkRejected) { _ = try OrdinaryFile.open(link) }

        let handle = try OrdinaryFile.open(file)
        defer { try? handle.close() }
        let handleSnap = try #require(FileSnapshot(of: handle))
        let urlSnap = try #require(FileSnapshot(of: file))
        #expect(handleSnap == urlSnap)
        #expect(handleSnap.inode != 0)
        #expect(handleSnap.device == urlSnap.device)

        let linkSnap = try #require(FileSnapshot(of: link))
        #expect(linkSnap != urlSnap, "FileSnapshot(of: url) uses lstat so symlink identity differs from target")
    }

    @Test("LiveNSXPCTransport enforces a 32 MiB cap on archive index replies (T151 F13)")
    func archiveIndexByteCap() {
        #expect(LiveNSXPCTransport.maxArchiveIndexBytes == 32 * 1_024 * 1_024)
    }

    @Test("A pipe is no picture: every request refuses it at once, and the next picture is decoded (T171)", .timeLimit(.minutes(1)))
    func pipe() async throws {
        let (dir, file) = try makeTempFile(name: "a.png")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pipe = dir.appendingPathComponent("b.png")
        try #require(mkfifo(pipe.path, 0o600) == 0)
        let counter = SpawnCounter()
        let client = IsolatedDecoderClient { counter.next(.success(width: 8, height: 8)) }
        let entry = ArchiveEntryDescriptor(id: "a.png", displayName: "a.png", localHeaderOffset: 0, compressedSize: 1, uncompressedSize: 1,
                                           compressionMethod: 0, generalPurposeFlags: 0, crc32: 0)
        let requests: [@Sendable () async throws -> Void] = [
            { _ = try await client.decodeFrame(url: pipe, generationID: 1) },
            { _ = try await client.inspectMetadata(url: pipe, generationID: 1) },
            { _ = try await client.decodeThumbnail(url: pipe, generationID: 1) },
            { _ = try await client.indexArchive(url: pipe, generationID: 1) },
            { _ = try await client.decodeArchiveEntry(url: pipe, generationID: 1, descriptor: entry, passwordData: nil) },
            { _ = try await client.decodeArchiveThumbnail(url: pipe, generationID: 1, descriptor: entry, passwordData: nil) },
        ]
        for request in requests { await #expect(throws: ViewerError.unsupportedFormat) { try await request() } }
        let shown = try #require(FileSnapshot(of: pipe))
        await #expect(throws: RecognitionError.imageChanged) { try await client.recognizeText(url: pipe, shown: shown, generationID: 1, source: .frame(0)) }
        #expect(throws: ViewerError.unsupportedFormat) { try VideoMagicByteSniffer.detect(url: pipe) }
        #expect(counter.count == 0)
        #expect(try await client.decodeFrame(url: file, generationID: 2).metadata.pixelWidth == 8)
    }

    @Test("A request that fails late does not give up the connection that has taken the place of its own (T172)")
    func lateFailure() async throws {
        let (dir, file) = try makeTempFile(name: "a.png")
        defer { try? FileManager.default.removeItem(at: dir) }
        let counter = SpawnCounter()
        // The first connection fails its first request at once and its second one after a while.
        let client = IsolatedDecoderClient(timeoutDuration: .seconds(5)) { counter.next(counter.count == 0 ? .crashSlowly : .success(width: 8, height: 8)) }
        let late = Task { _ = try await client.decodeThumbnail(url: file, generationID: 1) }
        while (counter.lastTransport?.callCount ?? 0) < 1 { try await Task.sleep(for: .milliseconds(2)) }
        let first = try #require(counter.lastTransport)
        first.mode = .crash
        await #expect(throws: ViewerError.helperCrashed) { try await client.decodeThumbnail(url: file, generationID: 2) }
        _ = try await client.decodeThumbnail(url: file, generationID: 3)
        #expect(counter.count == 2)
        await #expect(throws: ViewerError.helperCrashed) { try await late.value }
        _ = try await client.decodeThumbnail(url: file, generationID: 4)
        #expect(counter.count == 2 && counter.lastTransport?.invalidateCount == 0)
    }

    @Test("The connection of a recognition that was ended before it was opened stays closed; the one for decoding opens again (T172)")
    func endedTransport() async throws {
        let (dir, file) = try makeTempFile(name: "a.png")
        defer { try? FileManager.default.removeItem(at: dir) }
        let handle = try OrdinaryFile.open(file)
        let ended = LiveNSXPCTransport()
        await ended.end()
        await #expect(throws: ViewerError.helperUnavailable) {
            try await ended.recognizeText(generationID: 1, fileHandle: handle, source: .frame(0), limits: .default)
        }
        #expect(!ended.isConnected)
        // Without a helper in the test process this one fails too, but it does try.
        let closed = LiveNSXPCTransport()
        await closed.invalidate()
        await #expect(throws: ViewerError.helperCrashed) { try await closed.decodeFrame(generationID: 1, fileHandle: handle, frameIndex: 0, limits: .default) }
    }

    @Test("Zero automatic retries on crashing file, then respawns fresh helper on next file (FR-004)")
    func crashZeroRetryAndRespawn() async throws {
        let (dirA, badFile) = try makeTempFile(name: "bad.png")
        let (dirB, goodFile) = try makeTempFile(name: "good.png")
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }

        let counter = SpawnCounter()
        let client = IsolatedDecoderClient(timeoutDuration: .milliseconds(250)) {
            counter.count == 0 ? counter.next(.crash) : counter.next(.success(width: 32, height: 32))
        }

        await #expect(throws: ViewerError.helperCrashed) {
            _ = try await client.decodeFrame(url: badFile, generationID: 1)
        }
        let firstTransport = counter.lastTransport
        #expect(firstTransport?.invalidateCount == 1)

        // Same bad file MUST fail closed immediately with ZERO extra IPC calls.
        await #expect(throws: ViewerError.helperCrashed) {
            _ = try await client.decodeFrame(url: badFile, generationID: 2)
        }
        #expect(firstTransport?.callCount == 1)

        // Selecting a different valid file respawns a fresh helper and succeeds.
        let frame = try await client.decodeFrame(url: goodFile, generationID: 3)
        #expect(frame.metadata.pixelWidth == 32)
        #expect(counter.count == 2)
        let metrics = await client.metrics
        #expect(metrics.crashRecoveryCount == 1)
    }

    @Test("A failed file does not block an equally named file in another folder (FR-004)", arguments: [
        ViewerError.helperCrashed, .helperTimedOut,
    ])
    func equalNamesInDifferentFoldersAreDistinct(failure: ViewerError) async throws {
        let (dirC, badFile) = try makeTempFile(name: "1.png")
        let (dirD, goodFile) = try makeTempFile(name: "1.png")
        defer {
            try? FileManager.default.removeItem(at: dirC)
            try? FileManager.default.removeItem(at: dirD)
        }

        let counter = SpawnCounter()
        let client = IsolatedDecoderClient(timeoutDuration: .milliseconds(250)) {
            guard counter.count == 0 else { return counter.next(.success(width: 32, height: 32)) }
            return counter.next(failure == .helperTimedOut ? .hang : .crash)
        }

        await #expect(throws: failure) {
            _ = try await client.decodeFrame(url: badFile, generationID: 1)
        }
        // The published state names the file without exposing its folder.
        #expect(await client.healthState == .failed(error: failure, failedFileKey: "1.png"))

        // The same file is still refused without another helper.
        await #expect(throws: failure) {
            _ = try await client.decodeFrame(url: badFile, generationID: 2)
        }
        #expect(counter.count == 1)

        let frame = try await client.decodeFrame(url: goodFile, generationID: 3)
        #expect(frame.metadata.pixelWidth == 32)
        #expect(counter.count == 2)
    }

    @Test("Timed-out request keeps silent connection open until answered and increments timeoutCount (T024 / FR-004)")
    func timeoutInvalidatesHelper() async throws {
        let (dir, slowFile) = try makeTempFile(name: "slow.png")
        defer { try? FileManager.default.removeItem(at: dir) }

        let transport = FaultInjectingTransport(mode: .hang)
        let client = IsolatedDecoderClient(timeoutDuration: .milliseconds(80)) {
            transport
        }

        await #expect(throws: ViewerError.helperTimedOut) {
            _ = try await client.decodeFrame(url: slowFile, generationID: 1)
        }
        // The connection stays open until the stand-in helper answers.
        #expect(transport.invalidateCount == 0)
        #expect(transport.callCount == 1)
        let metrics = await client.metrics
        #expect(metrics.timeoutCount == 1)
        // Wait for the stand-in's 5s sleep? We don't need to wait 5s: verify no new request goes over it.
        await #expect(throws: ViewerError.helperTimedOut) {
            _ = try await client.decodeFrame(url: slowFile, generationID: 2)
        }
        #expect(transport.callCount == 1)
    }

    @Test("Drops stale out-of-order generationID responses safely")
    func dropsStaleGeneration() async throws {
        let (dir, file) = try makeTempFile(name: "stale.png")
        defer { try? FileManager.default.removeItem(at: dir) }

        let transport = FaultInjectingTransport(mode: .wrongGeneration(99))
        let client = IsolatedDecoderClient(timeoutDuration: .milliseconds(250)) {
            transport
        }

        await #expect(throws: ViewerError.decodeFailed) {
            _ = try await client.decodeFrame(url: file, generationID: 100)
        }
        let metrics = await client.metrics
        #expect(metrics.staleResponseDroppedCount == 1)
    }

    @Test("fileReadFailed does not mark lastFailedFile and allows subsequent read on the same file (T057)")
    func fileReadFailedDoesNotPoisonLastFailedFile() async throws {
        let (dir, file) = try makeTempFile(name: "flaky.png")
        defer { try? FileManager.default.removeItem(at: dir) }

        let transport = FaultInjectingTransport(mode: .readError)
        let client = IsolatedDecoderClient(timeoutDuration: .milliseconds(250)) { transport }

        await #expect(throws: ViewerError.fileReadFailed) {
            _ = try await client.decodeFrame(url: file, generationID: 1)
        }
        #expect(await client.healthState == .idle)

        transport.mode = .success(width: 24, height: 24)
        let frame = try await client.decodeFrame(url: file, generationID: 2)
        #expect(frame.metadata.pixelWidth == 24)
        #expect(transport.callCount == 2)
        #expect(transport.invalidateCount == 0)
    }

    @Test("Timed-out file is blocked for automatic callers and retried when opensByUser is true (T057)")
    func timedOutFileRetriedWhenOpenedByUser() async throws {
        let (dir, slowFile) = try makeTempFile(name: "slow.png")
        defer { try? FileManager.default.removeItem(at: dir) }

        let counter = SpawnCounter()
        let client = IsolatedDecoderClient(timeoutDuration: .milliseconds(80)) {
            counter.count == 0 ? counter.next(.hang) : counter.next(.success(width: 32, height: 32))
        }

        await #expect(throws: ViewerError.helperTimedOut) {
            _ = try await client.decodeFrame(url: slowFile, generationID: 1, opensByUser: true)
        }
        #expect(counter.count == 1)

        // Automatic retry (default opensByUser: false) stays blocked.
        await #expect(throws: ViewerError.helperTimedOut) {
            _ = try await client.decodeFrame(url: slowFile, generationID: 2)
        }
        #expect(counter.count == 1)

        // Explicit user open retries and succeeds.
        let frame = try await client.decodeFrame(url: slowFile, generationID: 3, opensByUser: true)
        #expect(frame.metadata.pixelWidth == 32)
        #expect(counter.count == 2)
    }

    @Test("Archive entry wrong generation or refused surface maps to helperCrashed and drops transport (T057)")
    func archiveWrongGenerationAndRefusedSurfaceMapToHelperCrashed() async throws {
        let (dir, file) = try makeTempFile(name: "archive.zip")
        defer { try? FileManager.default.removeItem(at: dir) }
        let entry = ArchiveEntryDescriptor(
            id: "a.png", displayName: "a.png", localHeaderOffset: 0, compressedSize: 1, uncompressedSize: 1,
            compressionMethod: 0, generalPurposeFlags: 1, crc32: 0
        )

        let wrongGenTransport = FaultInjectingTransport(mode: .wrongGeneration(42))
        let wrongGenClient = IsolatedDecoderClient(timeoutDuration: .milliseconds(250)) { wrongGenTransport }
        await #expect(throws: ViewerError.helperCrashed) {
            _ = try await wrongGenClient.decodeArchiveEntry(url: file, generationID: 100, descriptor: entry, passwordData: nil)
        }
        #expect(wrongGenTransport.invalidateCount == 1)

        let refusedSurfaceTransport = FaultInjectingTransport(mode: .mismatchedSurface)
        let refusedSurfaceClient = IsolatedDecoderClient(timeoutDuration: .milliseconds(250)) { refusedSurfaceTransport }
        await #expect(throws: ViewerError.helperCrashed) {
            _ = try await refusedSurfaceClient.decodeArchiveEntry(url: file, generationID: 101, descriptor: entry, passwordData: nil)
        }
        #expect(refusedSurfaceTransport.invalidateCount == 1)

        let wrongThumbTransport = FaultInjectingTransport(mode: .wrongGeneration(42))
        let wrongThumbClient = IsolatedDecoderClient(timeoutDuration: .milliseconds(250)) { wrongThumbTransport }
        await #expect(throws: ViewerError.helperCrashed) {
            _ = try await wrongThumbClient.decodeArchiveThumbnail(url: file, generationID: 102, descriptor: entry, passwordData: nil)
        }
        #expect(wrongThumbTransport.invalidateCount == 1)
    }

    @MainActor
    @Test("ThumbnailCoordinator queues visible requests beyond 2 and drains all entries (T018)")
    func thumbnailCoordinatorQueuesAndDrainsVisibleRequests() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("thumb-queue-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        var entries: [ImageEntry] = []
        for idx in 1...4 {
            let url = dir.appendingPathComponent("img\(idx).png")
            try Data([0x89, 0x50, 0x4E, 0x47]).write(to: url)
            entries.append(ImageEntry(id: "img\(idx).png", url: url, detectedFormat: .png, fileSizeBytes: 4))
        }

        let transport = FaultInjectingTransport(mode: .success(width: 16, height: 16))
        let client = IsolatedDecoderClient(timeoutDuration: .seconds(2)) { transport }
        let coordinator = ThumbnailCoordinator(client: client)

        for entry in entries {
            coordinator.requestThumbnail(for: entry)
        }
        #expect(coordinator.activeVisibleCount == 2)
        #expect(coordinator.pendingVisibleCount == 2)

        for _ in 0..<50 {
            if entries.allSatisfy({ coordinator.states[$0.id] == .ready }) {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(coordinator.pendingVisibleCount == 0)
        #expect(coordinator.activeVisibleCount == 0)
        #expect(entries.allSatisfy { coordinator.states[$0.id] == .ready })
    }
}

// MARK: - Recognition (`019` T063, contract C7)

/// Replies to a recognition as the test says, and decodes nothing.
private final class RecognitionTransport: DecoderXPCTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _invalidateCount = 0
    var invalidateCount: Int { lock.withLock { _invalidateCount } }
    private var _endCount = 0
    /// How often it was closed for good.
    var endCount: Int { lock.withLock { _endCount } }
    private var _endRecognitionsCount = 0
    var endRecognitionsCount: Int { lock.withLock { _endRecognitionsCount } }
    private let onInvalidate = AsyncStream<Void>.makeStream()
    private let onEndRecognitions = AsyncStream<Void>.makeStream()
    let answer: @Sendable (UInt64) async throws -> RecognitionReply

    init(_ answer: @escaping @Sendable (UInt64) async throws -> RecognitionReply) { self.answer = answer }

    func recognizeText(generationID: UInt64, fileHandle: FileHandle, source: RecognitionSource, limits: ResourceLimits) async throws -> RecognitionReply {
        try await answer(generationID)
    }
    /// As a live connection: the call ignores cancellation and ends only when the connection is closed.
    func waitForInvalidation() async { for await _ in onInvalidate.stream { return } }
    func waitForEndRecognitions() async { for await _ in onEndRecognitions.stream { return } }
    func releaseEndRecognitions() { onEndRecognitions.continuation.finish() }
    func endRecognitions() async {
        lock.withLock { _endRecognitionsCount += 1 }
        onEndRecognitions.continuation.finish()
    }
    func invalidate() async {
        lock.withLock { _invalidateCount += 1 }
        onInvalidate.continuation.finish()
    }
    func end() async {
        lock.withLock { _endCount += 1 }
        await invalidate()
    }

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata { throw ViewerError.decodeFailed }
    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.decodeFailed }
    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.decodeFailed }
    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult { throw ViewerError.decodeFailed }
    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.decodeFailed }
    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.decodeFailed }
}

@Suite("019 Recognition over its own connection (T063)")
struct RecognitionClientTests {
    private static func line(_ text: String, x: Double = 0.1) -> RecognizedTextLine {
        let box = NormalizedQuad(x: x, y: 0.1, width: 0.2, height: 0.05)
        return RecognizedTextLine(text: text, box: box, characterBoxes: Array(repeating: box, count: text.count))
    }
    private static let hello = RecognizedText(lines: [line("Hello")])

    private func withFile(_ body: (URL, FileSnapshot) async throws -> Void) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("iv-recognize-\(UUID().uuidString).png")
        try Data("first".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        try await body(url, try #require(FileSnapshot(of: url)))
    }

    /// The transports that a client made, in order.
    private final class Made: @unchecked Sendable {
        private let lock = NSLock()
        private var made: [RecognitionTransport] = []
        var all: [RecognitionTransport] { lock.withLock { made } }
        func add(_ transport: RecognitionTransport) -> RecognitionTransport { lock.withLock { made.append(transport) }; return transport }
    }

    @Test("A result arrives over a connection of its own, which is closed afterwards")
    func success() async throws {
        try await withFile { url, shown in
            let made = Made()
            let client = IsolatedDecoderClient { made.add(RecognitionTransport { RecognitionReply(generationID: $0, text: Self.hello) }) }
            _ = try? await client.decodeThumbnail(url: url, generationID: 1)
            for id in [2, 3] as [UInt64] {
                let text = try await client.recognizeText(url: url, shown: shown, generationID: id, source: .frame(0))
                #expect(text == Self.hello)
            }
            #expect(made.all.count == 3 && made.all[0].invalidateCount == 0, "the connection for decoding is not touched")
            #expect(made.all[0].endCount == 0 && made.all.dropFirst().allSatisfy { $0.endCount > 0 }, "for good (T172)")
        }
    }

    @Test("A reply for another request, or one that breaks the rules, gives no result at all")
    func invalidReplies() async throws {
        var outside = Self.line("Outside")
        outside.box.topLeft.x = 1.5
        let replies: [@Sendable (UInt64) -> RecognitionReply] = [
            { RecognitionReply(generationID: $0 &+ 1, text: Self.hello) },
            { [outside] in RecognitionReply(generationID: $0, text: RecognizedText(lines: [Self.line("ok"), outside])) },
            { RecognitionReply(generationID: $0, text: RecognizedText(lines: [Self.line("two\nlines")])) },
        ]
        try await withFile { url, shown in
            for reply in replies {
                let client = IsolatedDecoderClient { RecognitionTransport { reply($0) } }
                await #expect(throws: RecognitionError.failed) { try await client.recognizeText(url: url, shown: shown, generationID: 7, source: .frame(0)) }
            }
        }
    }

    @Test("Data that is too large, broken, or has numbers out of range is refused before it is used")
    func replyData() throws {
        let good = try RecognitionReply(generationID: 1, text: Self.hello).encoded()
        #expect(RecognitionReply(data: good)?.text.fullText == "Hello")
        #expect(RecognitionReply(data: good.dropLast()) == nil && RecognitionReply(data: Data()) == nil)
        #expect(RecognitionReply(data: good + Data(repeating: 0x20, count: RecognitionReply.maxBytes)) == nil)
        let text = String(decoding: good, as: UTF8.self)
        #expect(RecognitionReply(data: Data(text.replacingOccurrences(of: "0.1", with: "7.1").utf8)) == nil)
        #expect(RecognitionReply(data: Data(text.replacingOccurrences(of: "0.1", with: "1e999").utf8)) == nil)
    }

    @Test("A file that changed after it was shown gives that message, not a result", arguments: [true, false])
    func changedFile(whileRunning: Bool) async throws {
        try await withFile { url, shown in
            let client = IsolatedDecoderClient {
                RecognitionTransport { id in
                    if whileRunning { try Data("second, longer".utf8).write(to: url) }
                    return RecognitionReply(generationID: id, text: Self.hello)
                }
            }
            if !whileRunning { try Data("second, longer".utf8).write(to: url) }
            await #expect(throws: RecognitionError.imageChanged) { try await client.recognizeText(url: url, shown: shown, generationID: 1, source: .frame(0)) }
            // Gone altogether.
            try FileManager.default.removeItem(at: url)
            await #expect(throws: RecognitionError.imageChanged) { try await client.recognizeText(url: url, shown: shown, generationID: 2, source: .frame(0)) }
        }
    }

    @Test("Cancelling sends endRecognitions and keeps the connection open until the helper answers (T024)")
    func cancelling() async throws {
        try await withFile { url, shown in
            let made = Made()
            let gate = AsyncStream<Void>.makeStream()
            let client = IsolatedDecoderClient {
                let live = RecognitionTransport { _ in
                    for await _ in gate.stream { break }
                    throw ViewerError.helperCrashed
                }
                return made.add(live)
            }
            let work = Task { try await client.recognizeText(url: url, shown: shown, generationID: 1, source: .frame(0)) }
            while made.all.isEmpty { try await Task.sleep(for: .milliseconds(2)) }
            try await Task.sleep(for: .milliseconds(20))
            let start = ContinuousClock.now
            work.cancel()
            await #expect(throws: CancellationError.self) { try await work.value }
            #expect(await waitUntil { made.all[0].endRecognitionsCount == 1 })
            #expect(start.duration(to: .now) < .seconds(5))
            // Connection stays open until the stand-in helper answers.
            #expect(made.all[0].endCount == 0 && made.all[0].invalidateCount == 0)
            gate.continuation.finish()
            #expect(await waitUntil { made.all[0].endCount > 0 && made.all[0].invalidateCount > 0 })
            #expect(await client.healthState == .idle)
        }
    }
    private final class Holder: @unchecked Sendable { weak var value: RecognitionTransport? }

    @Test("A recognition that takes too long ends with its own message, keeps its connection until answered, and decoding goes on (T024)")
    func timeout() async throws {
        #expect(await IsolatedDecoderClient().recognitionTimeout == .seconds(60))
        try await withFile { url, shown in
            let made = Made()
            let gate = AsyncStream<Void>.makeStream()
            let client = IsolatedDecoderClient(recognitionTimeout: .milliseconds(60)) {
                made.add(RecognitionTransport { _ in
                    for await _ in gate.stream { break }
                    throw ViewerError.helperCrashed
                })
            }
            _ = try? await client.decodeThumbnail(url: url, generationID: 1)
            await #expect(throws: RecognitionError.timedOut) { try await client.recognizeText(url: url, shown: shown, generationID: 2, source: .frame(0)) }
            #expect(await waitUntil { made.all[1].endRecognitionsCount == 1 })
            #expect(made.all[0].invalidateCount == 0 && made.all[1].invalidateCount == 0)
            gate.continuation.finish()
            #expect(await waitUntil { made.all[1].invalidateCount > 0 })
            #expect(await client.healthState == .idle)
        }
    }

    @Test("A helper that stops during a recognition is reported, and is not tried again by itself")
    func crash() async throws {
        try await withFile { url, shown in
            let made = Made()
            let client = IsolatedDecoderClient { made.add(RecognitionTransport { _ in throw ViewerError.helperCrashed }) }
            await #expect(throws: RecognitionError.failed) { try await client.recognizeText(url: url, shown: shown, generationID: 1, source: .frame(0)) }
            #expect(made.all.count == 1)
        }
    }

    @Test("A recognition whose helper reports fileReadFailed fails with failed (T057)")
    func fileReadFailed() async throws {
        try await withFile { url, shown in
            let client = IsolatedDecoderClient { RecognitionTransport { _ in throw ViewerError.fileReadFailed } }
            await #expect(throws: RecognitionError.failed) { try await client.recognizeText(url: url, shown: shown, generationID: 1, source: .frame(0)) }
        }
    }
}

// MARK: - 027 R7 rotation, PlaceReader opening & standing-file bounds (T024)

private final class GateableTransport: DecoderXPCTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var gates: [UInt64: AsyncStream<Void>.Continuation] = [:]
    private var _callIDs: [UInt64] = []
    private var _invalidateCount = 0
    private var _endCount = 0
    var holdGeneration: (@Sendable (UInt64) -> Bool)?

    var callIDs: [UInt64] { lock.withLock { _callIDs } }
    var invalidateCount: Int { lock.withLock { _invalidateCount } }
    var endCount: Int { lock.withLock { _endCount } }

    func release(generationID: UInt64) {
        let cont = lock.withLock { gates.removeValue(forKey: generationID) }
        cont?.finish()
    }

    func releaseAll() {
        let all = lock.withLock {
            defer { gates.removeAll() }
            return Array(gates.values)
        }
        for cont in all { cont.finish() }
    }

    private func waitIfHeld(generationID: UInt64) async {
        lock.withLock { _callIDs.append(generationID) }
        guard holdGeneration?(generationID) == true else { return }
        let stream = AsyncStream<Void>.makeStream()
        lock.withLock { gates[generationID] = stream.continuation }
        for await _ in stream.stream { break }
    }

    private func makeFrame(generationID: UInt64, width: Int = 16, height: Int = 16) throws -> IsolatedDecodedFrame {
        let props: [IOSurfacePropertyKey: Any] = [
            .width: width,
            .height: height,
            .pixelFormat: kCVPixelFormatType_32BGRA,
            .bytesPerElement: 4,
        ]
        guard let surface = IOSurface(properties: props) else { throw ViewerError.decodeFailed }
        let metadata = DecodedFrameMetadata(
            generationID: generationID,
            format: .png,
            pixelWidth: width,
            pixelHeight: height,
            frameCount: 1,
            fileSizeBytes: 128,
            exifOrientation: .up,
            frameDurationSeconds: 0.1,
            colorSpace: ColorSpacePayload(canonicalName: "kCGColorSpaceSRGB", iccProfileData: nil),
            declaredPixelFormat: .bgra8
        )
        return IsolatedDecodedFrame(surface: surface, metadata: metadata)
    }

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
        await waitIfHeld(generationID: generationID)
        return try makeFrame(generationID: generationID).metadata
    }

    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        await waitIfHeld(generationID: generationID)
        return try makeFrame(generationID: generationID)
    }

    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        await waitIfHeld(generationID: generationID)
        return try makeFrame(generationID: generationID)
    }

    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
        await waitIfHeld(generationID: generationID)
        return ArchiveIndexResult(entries: [], hasEncryptedEntries: false)
    }

    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        await waitIfHeld(generationID: generationID)
        return try makeFrame(generationID: generationID)
    }

    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        await waitIfHeld(generationID: generationID)
        return try makeFrame(generationID: generationID)
    }

    func invalidate() async {
        lock.withLock { _invalidateCount += 1 }
    }

    func end() async {
        lock.withLock { _endCount += 1 }
        await invalidate()
    }
}

private final class GateableFactory: @unchecked Sendable {
    private let lock = NSLock()
    private var _transports: [GateableTransport] = []
    private let configure: (Int, GateableTransport) -> Void

    init(configure: @escaping (Int, GateableTransport) -> Void = { _, _ in }) {
        self.configure = configure
    }

    var transports: [GateableTransport] { lock.withLock { _transports } }
    var count: Int { lock.withLock { _transports.count } }

    func make() -> GateableTransport {
        let t = GateableTransport()
        let idx = lock.withLock {
            let i = _transports.count
            _transports.append(t)
            return i
        }
        configure(idx, t)
        return t
    }
}

@Suite("027 Decoder client rotation, PlaceReader opening, and standing-file bounds (T024)")
struct DecoderClientRotationAndBoundsTests {
    private func makeFiles(_ names: [String]) throws -> (URL, [URL], Data) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-t024-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var urls: [URL] = []
        for name in names {
            let url = dir.appendingPathComponent(name)
            try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: url)
            urls.append(url)
        }
        let bookmark = try dir.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        return (dir, urls, bookmark)
    }

    @Test("Silent file open does not block decoding a later picture on the same client, and late reader copy is released")
    func silentOpenDoesNotBlockLaterDecodeAndReleasesCopy() async throws {
        let (dir, files, bookmark) = try makeFiles(["silent.png", "fast.png"])
        defer { try? FileManager.default.removeItem(at: dir) }

        let silent = SilentVolume(["silent.png"])
        let volumes = MountedVolumes { [MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: true)] }
        volumes.refresh()
        let reader = PlaceReader(access: silent.access, volumes: volumes, clock: { silent.now })
        let factory = GateableFactory()
        let client = IsolatedDecoderClient(
            timeoutDuration: .seconds(5),
            standingDelay: .milliseconds(60),
            placeReader: reader,
            transportFactory: { factory.make() },
            bookmarkProvider: { _ in bookmark }
        )

        let slowTask = Task { try await client.decodeFrame(url: files[0], generationID: 1) }
        #expect(await waitUntil { silent.looks(at: "silent.png") == 1 })

        // Fast file opens and decodes while silent.png is still stuck in PlaceReader.openFile.
        let fastFrame = try await client.decodeFrame(url: files[1], generationID: 2)
        #expect(fastFrame.metadata.pixelWidth == 16)
        #expect(fastFrame.diskSnapshot != nil)

        // Cancel the slow request and let the silent open finish; its reader copy must be released without decoding it.
        slowTask.cancel()
        silent.answer()
        await #expect(throws: CancellationError.self) { try await slowTask.value }
        #expect(await waitUntil { silent.releasedCopies.count == 2 })
        #expect(factory.transports[0].callIDs == [2])
    }

    @Test("Fast consecutive decodes reuse a single connection without rotating")
    func fastMovesReuseSingleConnection() async throws {
        let (dir, files, bookmark) = try makeFiles(["a.png", "b.png", "c.png"])
        defer { try? FileManager.default.removeItem(at: dir) }

        let silent = SilentVolume()
        let volumes = MountedVolumes { [MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: true)] }
        volumes.refresh()
        let reader = PlaceReader(access: silent.access, volumes: volumes, clock: { silent.now })
        let factory = GateableFactory()
        let client = IsolatedDecoderClient(
            timeoutDuration: .seconds(5),
            standingDelay: .seconds(1),
            placeReader: reader,
            transportFactory: { factory.make() },
            bookmarkProvider: { _ in bookmark }
        )

        for (i, url) in files.enumerated() {
            let frame = try await client.decodeFrame(url: url, generationID: UInt64(i + 1))
            #expect(frame.metadata.pixelWidth == 16)
        }
        #expect(factory.count == 1)
        #expect(factory.transports[0].callIDs == [1, 2, 3])
        #expect(factory.transports[0].invalidateCount == 0)
    }

    @Test("Abandoned stalled interactive request rotates connection after standingDelay, migrates waiting call with reopened file, and closes old connection when answered")
    func abandonedStallRotatesAndReopensWaiting() async throws {
        let (dir, files, bookmark) = try makeFiles(["stuck.png", "next.png"])
        defer { try? FileManager.default.removeItem(at: dir) }

        let silent = SilentVolume()
        let volumes = MountedVolumes { [MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: true)] }
        volumes.refresh()
        let reader = PlaceReader(access: silent.access, volumes: volumes, clock: { silent.now })
        let factory = GateableFactory { idx, transport in
            if idx == 0 {
                transport.holdGeneration = { $0 == 1 }
            }
        }
        let client = IsolatedDecoderClient(
            timeoutDuration: .seconds(10),
            standingDelay: .milliseconds(60),
            placeReader: reader,
            transportFactory: { factory.make() },
            bookmarkProvider: { _ in bookmark }
        )

        let first = Task { try await client.decodeFrame(url: files[0], generationID: 1) }
        #expect(await waitUntil { factory.transports.first?.callIDs.contains(1) == true })

        let second = Task { try await client.decodeFrame(url: files[1], generationID: 2) }
        #expect(await waitUntil { silent.looks(at: "next.png") == 1 })

        // Abandon the first request; after standingDelay, a second connection takes `next.png` with a freshly opened file.
        first.cancel()
        let frame2 = try await second.value
        #expect(frame2.metadata.pixelWidth == 16)
        #expect(factory.count == 2)
        #expect(silent.looks(at: "next.png") >= 2, "waiting request must be reopened on the new connection")
        // Old connection stays open until its active request answers.
        #expect(factory.transports[0].invalidateCount == 0)

        factory.transports[0].release(generationID: 1)
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(await waitUntil { factory.transports[0].invalidateCount == 1 })
    }

    @Test("At most one old connection retires while its triggering request is unanswered and not yet timed out")
    func atMostOneRetiringConnectionUntilEnded() async throws {
        let (dir, files, bookmark) = try makeFiles(["a.png", "b.png", "c.png"])
        defer { try? FileManager.default.removeItem(at: dir) }

        let silent = SilentVolume()
        let volumes = MountedVolumes { [MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: true)] }
        volumes.refresh()
        let reader = PlaceReader(access: silent.access, volumes: volumes, clock: { silent.now })
        let factory = GateableFactory { idx, transport in
            if idx == 0 { transport.holdGeneration = { $0 == 1 } }
            if idx == 1 { transport.holdGeneration = { $0 == 2 } }
        }
        let client = IsolatedDecoderClient(
            timeoutDuration: .seconds(10),
            standingDelay: .milliseconds(50),
            placeReader: reader,
            transportFactory: { factory.make() },
            bookmarkProvider: { _ in bookmark }
        )

        let t1 = Task { try await client.decodeFrame(url: files[0], generationID: 1) }
        #expect(await waitUntil { factory.transports.first?.callIDs.contains(1) == true })
        let t2 = Task { try await client.decodeFrame(url: files[1], generationID: 2) }
        t1.cancel()
        #expect(await waitUntil { factory.count == 2 && factory.transports[1].callIDs.contains(2) })

        // Abandon the second stalled request too; a third connection must NOT open while t1 has not answered/timed out.
        let t3 = Task { try await client.decodeFrame(url: files[2], generationID: 3) }
        t2.cancel()
        try await Task.sleep(for: .milliseconds(120))
        #expect(factory.count == 2)

        // Once t1 answers, retiring slot ends and t3 can rotate onto a third connection.
        factory.transports[0].release(generationID: 1)
        let frame3 = try await t3.value
        #expect(frame3.metadata.pixelWidth == 16)
        #expect(factory.count == 3)

        factory.transports[1].release(generationID: 2)
        await #expect(throws: CancellationError.self) { try await t1.value }
        await #expect(throws: CancellationError.self) { try await t2.value }
    }

    @Test("Background thumbnail rotates only on timeout and queued healthy cover succeeds on new connection")
    func backgroundRotatesOnlyOnTimeout() async throws {
        let (dir, files, bookmark) = try makeFiles(["stuck.png", "ok.png"])
        defer { try? FileManager.default.removeItem(at: dir) }

        let silent = SilentVolume()
        let volumes = MountedVolumes { [MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: true)] }
        volumes.refresh()
        let reader = PlaceReader(access: silent.access, volumes: volumes, clock: { silent.now })
        let factory = GateableFactory { idx, transport in
            if idx == 0 { transport.holdGeneration = { $0 == 1 } }
        }
        let client = IsolatedDecoderClient(
            timeoutDuration: .milliseconds(180),
            standingDelay: .milliseconds(40),
            placeReader: reader,
            readingClass: .background,
            transportFactory: { factory.make() },
            bookmarkProvider: { _ in bookmark }
        )

        let entry = ArchiveEntryDescriptor(
            id: "a.png", displayName: "a.png", localHeaderOffset: 0, compressedSize: 4, uncompressedSize: 4,
            compressionMethod: 0, generalPurposeFlags: 0, crc32: 0, isEncrypted: false
        )
        let first = Task {
            try await client.decodeArchiveThumbnail(url: files[0], generationID: 1, descriptor: entry, passwordData: nil)
        }
        #expect(await waitUntil { factory.transports.first?.callIDs.contains(1) == true })
        let second = Task {
            try await client.decodeArchiveThumbnail(url: files[1], generationID: 2, descriptor: entry, passwordData: nil)
        }
        first.cancel()

        // Must NOT rotate before timeout despite abandonment + standingDelay.
        try await Task.sleep(for: .milliseconds(80))
        #expect(factory.count == 1)

        // At timeout, first ends with helperTimedOut, and second succeeds on a fresh connection.
        await #expect(throws: ViewerError.helperTimedOut) { try await first.value }
        let thumb2 = try await second.value
        #expect(thumb2.metadata.pixelWidth == 16)
        #expect(factory.count == 2)
        #expect(factory.transports[0].invalidateCount == 0)

        factory.transports[0].release(generationID: 1)
        #expect(await waitUntil { factory.transports[0].invalidateCount == 1 })
    }

    @Test("PlaceReader standing-file bounds enforce 16 per place, 24 reserve, 32 global, and isolate volume remounts")
    func standingFileBoundsAndRemountRules() {
        let volAMount = "/Volumes/VolA"
        let volBMount = "/Volumes/VolB"
        let volCMount = "/Volumes/VolC"
        let mounted = Mutex<[MountedVolume]>([
            MountedVolume(mountPath: volAMount, fsID: VolumeFSID(val0: 100, val1: 1), isLocal: false),
            MountedVolume(mountPath: volBMount, fsID: VolumeFSID(val0: 200, val1: 1), isLocal: false),
            MountedVolume(mountPath: volCMount, fsID: VolumeFSID(val0: 300, val1: 1), isLocal: false),
            MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: true),
        ])
        let volumes = MountedVolumes { mounted.withLock { $0 } }
        volumes.refresh()
        let reader = PlaceReader(access: LocationAccess.direct, volumes: volumes)

        let urlA = URL(fileURLWithPath: "/Volumes/VolA/a.png")
        let urlB = URL(fileURLWithPath: "/Volumes/VolB/b.png")
        let urlC = URL(fileURLWithPath: "/Volumes/VolC/c.png")
        let urlRoot = URL(fileURLWithPath: "/Users/test/r.png")

        // 16 abandoned on VolA + 8 active global on VolB = 24 global.
        for i in 1...16 {
            reader.markHelperFileAbandoned(id: UInt64(i), for: urlA)
        }
        for i in 17...24 {
            reader.markHelperFileGlobal(id: UInt64(i), for: urlB)
        }
        #expect(reader.canSendToHelper(for: urlA) == false)
        #expect(reader.canSendToHelper(for: urlB) == false) // reserve reached & VolB has > 0 in global sum
        #expect(reader.canSendToHelper(for: urlC) == true)  // reserve allows places with 0 in global sum
        #expect(reader.canSendToHelper(for: urlRoot) == true)

        // Fill remaining 8 global slots on VolC -> 32 blocks every place.
        for i in 25...32 {
            reader.markHelperFileGlobal(id: UInt64(i), for: urlC)
        }
        #expect(reader.canSendToHelper(for: urlC) == false)
        #expect(reader.canSendToHelper(for: urlRoot) == false)

        // Unmounting VolA does NOT clear its count; clearing id 1 does.
        mounted.withLock { $0.removeAll { $0.mountPath == volAMount } }
        volumes.refresh()
        reader.clearHelperFileStanding(id: 1, for: urlA)
        #expect(reader.canSendToHelper(for: urlRoot) == true)

        // Remounting VolA with a new fsID gives it a fresh 16 per-place limit while old files remain in global sum.
        mounted.withLock { $0.append(MountedVolume(mountPath: volAMount, fsID: VolumeFSID(val0: 100, val1: 2), isLocal: false)) }
        volumes.refresh()
        #expect(reader.helperStandingCounts(for: urlA).place == 0)
        #expect(reader.helperStandingCounts(for: urlA).global == 31)
    }

    @Test("endSession closes idle connection immediately and keeps active connection open until answered")
    func endSessionKeepsActiveConnectionUntilAnswered() async throws {
        let (dir, files, bookmark) = try makeFiles(["a.png"])
        defer { try? FileManager.default.removeItem(at: dir) }

        let silent = SilentVolume()
        let volumes = MountedVolumes { [MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: true)] }
        volumes.refresh()
        let reader = PlaceReader(access: silent.access, volumes: volumes, clock: { silent.now })

        let idleFactory = GateableFactory()
        let idleClient = IsolatedDecoderClient(
            placeReader: reader,
            transportFactory: { idleFactory.make() },
            bookmarkProvider: { _ in bookmark }
        )
        _ = try await idleClient.decodeFrame(url: files[0], generationID: 1)
        await idleClient.endSession()
        #expect(idleFactory.transports[0].invalidateCount == 1)

        let activeFactory = GateableFactory { _, t in t.holdGeneration = { $0 == 2 } }
        let activeClient = IsolatedDecoderClient(
            timeoutDuration: .seconds(10),
            standingDelay: .milliseconds(40),
            placeReader: reader,
            transportFactory: { activeFactory.make() },
            bookmarkProvider: { _ in bookmark }
        )
        let inFlight = Task { try await activeClient.decodeFrame(url: files[0], generationID: 2) }
        #expect(await waitUntil { activeFactory.transports.first?.callIDs.contains(2) == true })
        await activeClient.endSession()
        #expect(activeFactory.transports[0].invalidateCount == 0)

        activeFactory.transports[0].release(generationID: 2)
        _ = try? await inFlight.value
        #expect(await waitUntil { activeFactory.transports[0].invalidateCount == 1 })
    }

    @Test("Sixteen overdue readings in PlaceReader refuse a further picture decode with fileReadFailed")
    func sixteenOverdueReadingsRefuseFurtherDecode() async throws {
        let (dir, files, bookmark) = try makeFiles(["photo.png"])
        defer { try? FileManager.default.removeItem(at: dir) }

        let mountPath = "/Volumes/DeadDisk-\(UUID().uuidString)"
        let silent = SilentVolume(["*"])
        let volumes = MountedVolumes {
            [
                MountedVolume(mountPath: mountPath, fsID: VolumeFSID(val0: 77, val1: 1), isLocal: false),
                MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: true),
            ]
        }
        volumes.refresh()
        let reader = PlaceReader(access: silent.access, volumes: volumes, clock: { silent.now })

        let held = DispatchGroup()
        for i in 0..<PlaceReader.maxPerVolume {
            held.enter()
            let sub = URL(fileURLWithPath: "\(mountPath)/f\(i)", isDirectory: true)
            reader.listFolder(bookmark: bookmark, url: sub) { _ in held.leave() }
        }
        silent.advance(by: 2.0)

        let client = IsolatedDecoderClient(
            placeReader: reader,
            transportFactory: { GateableTransport() },
            bookmarkProvider: { _ in bookmark }
        )
        let deadFile = URL(fileURLWithPath: "\(mountPath)/photo.png")
        await #expect(throws: ViewerError.fileReadFailed) {
            _ = try await client.decodeFrame(url: deadFile, generationID: 1)
        }
        silent.answer()
        await withCheckedContinuation { continuation in
            held.notify(queue: .global()) { continuation.resume() }
        }
        _ = files
    }
}
