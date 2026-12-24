import CoreVideo
import Foundation
import IOSurface
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

private final class FaultInjectingTransport: DecoderXPCTransport, @unchecked Sendable {
    enum Mode {
        case success(width: Int, height: Int)
        case crash
        case hang
        case wrongGeneration(UInt64)
    }

    private let lock = NSLock()
    var mode: Mode
    private(set) var callCount = 0
    private(set) var invalidateCount = 0

    init(mode: Mode) {
        self.mode = mode
    }

    private func nextMode() -> Mode {
        lock.lock()
        defer { lock.unlock() }
        callCount += 1
        return mode
    }

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
        throw ViewerError.decodeFailed
    }

    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        let current = nextMode()
        switch current {
        case .crash:
            throw ViewerError.helperCrashed
        case .hang:
            try await Task.sleep(for: .seconds(5))
            throw ViewerError.helperTimedOut
        case .wrongGeneration(let staleID):
            return try makeFrame(generationID: staleID, width: 16, height: 16)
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

    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        try await decodeFrame(generationID: generationID, fileHandle: fileHandle, frameIndex: 0, limits: limits)
    }

    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        try await decodeFrame(generationID: generationID, fileHandle: fileHandle, frameIndex: 0, limits: limits)
    }

    private func recordInvalidate() {
        lock.lock()
        invalidateCount += 1
        lock.unlock()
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
    private let lock = NSLock()
    var count = 0
    var lastTransport: FaultInjectingTransport?

    func next(_ mode: FaultInjectingTransport.Mode) -> FaultInjectingTransport {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        let t = FaultInjectingTransport(mode: mode)
        lastTransport = t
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

    @Test("Timed-out request invalidates helper cleanly and increments timeoutCount (A1 / FR-004)")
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
        #expect(transport.invalidateCount == 1)
        let metrics = await client.metrics
        #expect(metrics.timeoutCount == 1)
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
