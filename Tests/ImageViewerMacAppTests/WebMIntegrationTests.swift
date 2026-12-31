import CoreGraphics
import Foundation
import ImageViewerCore
import ImageViewerDecoderService
import Testing
@testable import ImageViewerMacApp

@Suite("022 WebM hardware decoder, XPC boundary, and fault-injection tests")
struct WebMIntegrationTests {
    @Test("WebMHardwareCapability registers supplemental decoders and reports VP9 hardware support")
    func hardwareCapabilityRegistration() {
        let cap = WebMHardwareCapability.current()
        #expect(cap.vp9HardwareSupported)
        #expect(!cap.supportsHardwareDecode(for: .vp8))
        #expect(!cap.supportsHardwareDecode(for: .unknown("V_THEORA")))
    }

    @Test("WebMHardwareDecoder decodes minimal embedded VP9 and AV1 keyframes to wide-gamut SDR CGImage thumbnails")
    func decodeFirstKeyframeThumbnails() throws {
        let vp9Data = WebMFixtureBuilder.makeValidVP9(displayWidth: 128, displayHeight: 64)
        let vp9Meta = try WebMContainerParser.inspect(data: vp9Data)
        let vp9Cluster = try WebMContainerParser.readClusterPackets(
            data: vp9Data,
            clusterOffset: vp9Meta.firstClusterOffset,
            videoTrackNumber: vp9Meta.videoTrackNumber,
            alphaMode: vp9Meta.alphaMode,
            timecodeScaleNanoseconds: vp9Meta.timecodeScaleNanoseconds
        )
        let vp9Packet = try #require(vp9Cluster.packets.first)
        let vp9Image = try WebMHardwareDecoder.decodeThumbnail(
            metadata: vp9Meta,
            keyframePacket: vp9Packet,
            maxPixelSize: 128
        )
        #expect(vp9Image.width > 0 && vp9Image.height > 0)
        // DisplayWidth 128 x DisplayHeight 64 yields 2:1 aspect ratio.
        #expect(vp9Image.width >= vp9Image.height * 2 - 2)

        let cap = WebMHardwareCapability.current()
        if cap.av1HardwareSupported {
            let av1Data = WebMFixtureBuilder.makeValidAV1()
            let av1Meta = try WebMContainerParser.inspect(data: av1Data)
            let av1Cluster = try WebMContainerParser.readClusterPackets(
                data: av1Data,
                clusterOffset: av1Meta.firstClusterOffset,
                videoTrackNumber: av1Meta.videoTrackNumber,
                alphaMode: av1Meta.alphaMode,
                timecodeScaleNanoseconds: av1Meta.timecodeScaleNanoseconds
            )
            let av1Packet = try #require(av1Cluster.packets.first)
            let av1Image = try WebMHardwareDecoder.decodeThumbnail(
                metadata: av1Meta,
                keyframePacket: av1Packet,
                maxPixelSize: 128
            )
            #expect(av1Image.width > 0 && av1Image.height > 0)
        }
    }

    @Test("WebMHardwareDecoder fails closed with ViewerError.unsupportedCodec on VP8 and unavailable AV1")
    func unsupportedCodecFailsClosed() throws {
        let vp8Data = WebMFixtureBuilder.buildWebM(
            tracks: [WebMFixtureBuilder.TrackSpec(codecID: "V_VP8", pixelWidth: 64, pixelHeight: 64)]
        )
        let vp8Meta = try WebMContainerParser.inspect(data: vp8Data)
        let packet = WebMVideoFramePacket(
            presentationTimeNanoseconds: 0,
            durationNanoseconds: nil,
            isKeyframe: true,
            payload: Data([0x01, 0x02, 0x03]),
            alphaPayload: nil
        )
        #expect(throws: ViewerError.unsupportedCodec) {
            _ = try WebMHardwareDecoder.decodeThumbnail(
                metadata: vp8Meta,
                keyframePacket: packet,
                maxPixelSize: 64,
                capability: WebMHardwareCapability(vp9HardwareSupported: true, av1HardwareSupported: false)
            )
        }

        let av1Data = WebMFixtureBuilder.makeValidAV1()
        let av1Meta = try WebMContainerParser.inspect(data: av1Data)
        #expect(throws: ViewerError.unsupportedCodec) {
            _ = try WebMHardwareDecoder.decodeThumbnail(
                metadata: av1Meta,
                keyframePacket: packet,
                maxPixelSize: 64,
                capability: WebMHardwareCapability(vp9HardwareSupported: true, av1HardwareSupported: false)
            )
        }
    }

    @Test("XPC client maps helper crashes and timeouts to .fileReadFailed (Honest Outcomes, 0 retries)")
    func xpcFaultsMapToFileReadFailed() async throws {
        final class FaultTransport: DecoderXPCTransport, @unchecked Sendable {
            let error: ViewerError
            var calls = 0
            init(error: ViewerError) { self.error = error }
            func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata { throw error }
            func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw error }
            func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw error }
            func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult { throw error }
            func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw error }
            func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw error }
            func invalidate() async {}
            func inspectWebM(generationID: UInt64, fileHandle: FileHandle, maxFileSizeBytes: UInt64, maxElements: Int) async throws -> WebMContainerMetadata {
                calls += 1
                throw error
            }
            func readWebMClusterPackets(generationID: UInt64, fileHandle: FileHandle, clusterOffset: UInt64, videoTrackNumber: UInt64, alphaMode: Bool, timecodeScaleNanoseconds: UInt64, maxClusterBytes: Int, maxFrameBytes: Int, maxElements: Int) async throws -> WebMClusterPackets {
                calls += 1
                throw error
            }
        }

        let tmp = try WebMFixtureBuilder.writeTempFile(WebMFixtureBuilder.makeValidVP9())
        defer { try? FileManager.default.removeItem(at: tmp) }
        let handle = try FileHandle(forReadingFrom: tmp)
        defer { try? handle.close() }

        for fault in [ViewerError.helperCrashed, .helperTimedOut, .helperUnavailable] {
            let transport = FaultTransport(error: fault)
            let client = IsolatedDecoderClient { transport }
            do {
                _ = try await client.inspectWebM(fileHandle: handle)
                Issue.record("Expected .fileReadFailed for \(fault)")
            } catch let err as ViewerError {
                #expect(err == .fileReadFailed)
            }
            #expect(transport.calls == 1)
        }
    }

    @Test("IsolatedDecoderClient.inspectWebM(url:) rejects symlinks fail-closed")
    func inspectWebMRejectsSymlink() async throws {
        let target = try WebMFixtureBuilder.writeTempFile(WebMFixtureBuilder.makeValidVP9())
        let link = FileManager.default.temporaryDirectory.appendingPathComponent("webm-link-\(UUID().uuidString).webm")
        defer {
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.removeItem(at: target)
        }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        let client = IsolatedDecoderClient()
        do {
            _ = try await client.inspectWebM(url: link)
            Issue.record("Expected symlink rejection")
        } catch let err as ViewerError {
            #expect(err == .symlinkRejected)
        }
    }

    @Test("IsolatedImageDecoder clamps caller limits and rejects invalid clusterOffset / Cluster ID / scale")
    func helperClampsLimitsAndRejectsInvalidCluster() throws {
        let vp9 = WebMFixtureBuilder.makeValidVP9()
        let url = try WebMFixtureBuilder.writeTempFile(vp9)
        defer { try? FileManager.default.removeItem(at: url) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let helper = IsolatedImageDecoder()
        var inspected: Data?
        var inspectErr: NSNumber?
        helper.inspectWebM(
            generationID: 1,
            fileHandle: handle,
            maxFileSizeBytes: Int64.max,
            maxElements: Int64.max
        ) { data, err in
            inspected = data
            inspectErr = err
        }
        #expect(inspectErr == nil)
        let meta = try JSONDecoder().decode(WebMContainerMetadata.self, from: #require(inspected))
        #expect(meta.docType == "webm")
        #expect(meta.codec == .vp9)

        // Invalid clusterOffset (0 points to EBML header, not Cluster ID 0x1F43B675)
        var clusterErr: NSNumber?
        helper.readWebMClusterPackets(
            generationID: 1,
            fileHandle: handle,
            clusterOffset: 0,
            videoTrackNumber: 1,
            alphaMode: false,
            timecodeScaleNanoseconds: 1_000_000,
            maxClusterBytes: Int64.max,
            maxFrameBytes: Int64.max,
            maxElements: Int64.max
        ) { _, err in
            clusterErr = err
        }
        #expect(clusterErr?.intValue == ViewerError.decodeFailed.rawValue)

        // Zero timecodeScale rejected
        var scaleErr: NSNumber?
        helper.readWebMClusterPackets(
            generationID: 1,
            fileHandle: handle,
            clusterOffset: meta.firstClusterOffset,
            videoTrackNumber: 1,
            alphaMode: false,
            timecodeScaleNanoseconds: 0,
            maxClusterBytes: 1_048_576,
            maxFrameBytes: 1_048_576,
            maxElements: 1000
        ) { _, err in
            scaleErr = err
        }
        #expect(scaleErr?.intValue == ViewerError.decodeFailed.rawValue)
    }
}
