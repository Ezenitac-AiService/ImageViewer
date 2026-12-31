import Darwin
import Foundation
import ImageViewerCore
import ImageViewerDecoderService
import Testing
@testable import ImageViewerMacApp

private func currentResidentMemoryBytes() -> Int64 {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? Int64(info.resident_size) : 0
}

@Suite("022 WebM performance budget tests (SC-001, SC-002, SC-005)")
struct WebMPerfTests {
    @Test("SC-001 / SC-002 / SC-005: VP9 first frame <= 1 s, main actor block <= 100 ms, 50-item RSS <= 512 MB / growth <= 64 MB")
    @MainActor
    func webMPerformanceBudgets() async throws {
        let helper = IsolatedImageDecoder()
        final class PerfTransport: DecoderXPCTransport, @unchecked Sendable {
            let helper: IsolatedImageDecoder
            init(helper: IsolatedImageDecoder) { self.helper = helper }
            func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata { throw ViewerError.unsupportedFormat }
            func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.unsupportedFormat }
            func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.unsupportedFormat }
            func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult { throw ViewerError.unsupportedFormat }
            func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.unsupportedFormat }
            func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.unsupportedFormat }
            func invalidate() async {}
            func inspectWebM(generationID: UInt64, fileHandle: FileHandle, maxFileSizeBytes: UInt64, maxElements: Int) async throws -> WebMContainerMetadata {
                try await withCheckedThrowingContinuation { cont in
                    helper.inspectWebM(generationID: generationID, fileHandle: fileHandle, maxFileSizeBytes: Int64(clamping: maxFileSizeBytes), maxElements: Int64(clamping: maxElements)) { data, err in
                        if let err { cont.resume(throwing: ViewerError(rawValue: err.intValue) ?? .decodeFailed); return }
                        guard let data, let meta = try? JSONDecoder().decode(WebMContainerMetadata.self, from: data) else {
                            cont.resume(throwing: ViewerError.decodeFailed); return
                        }
                        cont.resume(returning: meta)
                    }
                }
            }
            func readWebMClusterPackets(generationID: UInt64, fileHandle: FileHandle, clusterOffset: UInt64, videoTrackNumber: UInt64, alphaMode: Bool, timecodeScaleNanoseconds: UInt64, maxClusterBytes: Int, maxFrameBytes: Int, maxElements: Int) async throws -> WebMClusterPackets {
                try await withCheckedThrowingContinuation { cont in
                    helper.readWebMClusterPackets(generationID: generationID, fileHandle: fileHandle, clusterOffset: clusterOffset, videoTrackNumber: videoTrackNumber, alphaMode: alphaMode, timecodeScaleNanoseconds: timecodeScaleNanoseconds, maxClusterBytes: Int64(clamping: maxClusterBytes), maxFrameBytes: Int64(clamping: maxFrameBytes), maxElements: Int64(clamping: maxElements)) { data, err in
                        if let err { cont.resume(throwing: ViewerError(rawValue: err.intValue) ?? .decodeFailed); return }
                        guard let data, let packets = try? WebMClusterPackets.decodeBinary(data) else {
                            cont.resume(throwing: ViewerError.decodeFailed); return
                        }
                        cont.resume(returning: packets)
                    }
                }
            }
        }

        let vp9URL = try WebMFixtureBuilder.writeTempFile(WebMFixtureBuilder.makeValidVP9(duration: 1_000))
        defer { try? FileManager.default.removeItem(at: vp9URL) }

        let transport = PerfTransport(helper: helper)
        let controller = WebMPlayerController(decoderClient: IsolatedDecoderClient { transport })

        // SC-001: VP9 64x64 Profile 0 first frame timing
        var elapsed: Duration = .zero
        var ready = false
        let maxBlock = await MainActorProbe.longestBlock {
            let start = ContinuousClock.now
            controller.load(url: vp9URL, autoplay: false, loop: false)
            ready = await waitUntil(timeout: .seconds(5)) { controller.currentColorBuffer != nil }
            elapsed = ContinuousClock.now - start
        }
        #expect(ready)

        let firstFrameLimit = PerfBudget.scaled(.seconds(1))
        let blockLimit = PerfBudget.scaled(.milliseconds(100))
        PerfBudget.report("WebM VP9 64x64 Profile 0 first frame", elapsed, limit: firstFrameLimit)
        PerfBudget.report("main actor blocked, WebM open", maxBlock, limit: blockLimit)
        #expect(elapsed <= firstFrameLimit)
        #expect(maxBlock <= blockLimit)

        // SC-005: 50 consecutive items RSS & growth check
        let baselineRSS = currentResidentMemoryBytes()
        var peakRSS = baselineRSS
        for _ in 0..<50 {
            controller.load(url: vp9URL, autoplay: false, loop: false)
            _ = await waitUntil(timeout: .seconds(5)) { controller.currentColorBuffer != nil }
            controller.teardown()
            let rss = currentResidentMemoryBytes()
            if rss > peakRSS { peakRSS = rss }
        }
        let endRSS = currentResidentMemoryBytes()
        // Shared test-runner processes may hold RSS from preceding suites, so measure WebM's own delta.
        let peakDeltaRSS = max(0, peakRSS - baselineRSS)
        let netGrowth = max(0, endRSS - baselineRSS)
        let peakLimitBytes = Int64(PerfBudget.scaled(536_870_912)) // 512 MB
        let growthLimitBytes = Int64(PerfBudget.scaled(67_108_864)) // 64 MB
        let bytesPerMB = 1_048_576.0
        PerfBudget.report("WebM 50-item peak RSS delta", Double(peakDeltaRSS) / bytesPerMB, limit: Double(peakLimitBytes) / bytesPerMB, unit: "MB")
        PerfBudget.report("WebM 50-item net RSS growth", Double(netGrowth) / bytesPerMB, limit: Double(growthLimitBytes) / bytesPerMB, unit: "MB")
        #expect(peakDeltaRSS <= peakLimitBytes)
        #expect(netGrowth <= growthLimitBytes)
    }
}
