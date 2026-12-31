import CoreGraphics
import Foundation
import ImageViewerCore
import ImageViewerDecoderService
import Testing
import VideoToolbox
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

    // MARK: - Phase 4 (US4): Exposure, Registration, Archive Exclusion, Thumbnails & Duration

    @Test("US4: DirectoryEnumerator recognizes .webm as video while FormatAllowlist and archive enumeration exclude it")
    func directoryEnumeratorAndArchiveExclusion() throws {
        #expect(DirectoryEnumerator.videoExtensions.contains("webm"))
        #expect(!DirectoryEnumerator.candidateExtensions.contains("webm"))
        #expect(DirectoryEnumerator.candidateExtensions.isDisjoint(with: DirectoryEnumerator.videoExtensions))
        #expect(!FormatAllowlist.supportedUTIs(availableSystemUTIs: ["org.webmproject.webm", "public.png"]).contains("org.webmproject.webm"))

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("webm-dir-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let webmURL = dir.appendingPathComponent("clip.webm")
        try WebMFixtureBuilder.makeValidVP9().write(to: webmURL)
        let entries = try DirectoryEnumerator().enumerateImages(in: dir)
        #expect(entries.count == 1)
        #expect(entries.first?.mediaKind == .video)
    }

    @Test("US4: Info.plist.in declares org.webmproject.webm conforming to public.movie with LSHandlerRank = Alternate")
    func infoPlistDeclaresWebMUTI() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let plistURL = repoRoot.appendingPathComponent("packaging/macos/Info.plist.in")
        let data = try Data(contentsOf: plistURL)
        let raw = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])

        let docTypes = try #require(raw["CFBundleDocumentTypes"] as? [[String: Any]])
        let webmDoc = docTypes.first { ($0["LSItemContentTypes"] as? [String])?.contains("org.webmproject.webm") == true }
        let matchedDoc = try #require(webmDoc)
        #expect(matchedDoc["LSHandlerRank"] as? String == "Alternate")

        let imported = try #require(raw["UTImportedTypeDeclarations"] as? [[String: Any]])
        let webmUTI = try #require(imported.first { $0["UTTypeIdentifier"] as? String == "org.webmproject.webm" })
        #expect((webmUTI["UTTypeConformsTo"] as? [String])?.contains("public.movie") == true)
        let tagSpec = try #require(webmUTI["UTTypeTagSpecification"] as? [String: Any])
        #expect((tagSpec["public.filename-extension"] as? [String])?.contains("webm") == true)
        #expect((tagSpec["public.mime-type"] as? [String])?.contains("video/webm") == true)
    }

    @Test("US4: ThumbnailCoordinator generates first-keyframe SDR thumbnail for .webm and fails closed on unsupported codec")
    @MainActor
    func thumbnailCoordinatorHandlesWebM() async throws {
        let helper = IsolatedImageDecoder()
        final class LocalWebMTransport: DecoderXPCTransport, @unchecked Sendable {
            let helper: IsolatedImageDecoder
            var decodeThumbnailCalls = 0
            var inspectWebMCalls = 0
            var readClusterCalls = 0
            init(helper: IsolatedImageDecoder) { self.helper = helper }
            func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata { throw ViewerError.unsupportedFormat }
            func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.unsupportedFormat }
            func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
                decodeThumbnailCalls += 1
                throw ViewerError.unsupportedFormat
            }
            func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult { throw ViewerError.unsupportedFormat }
            func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.unsupportedFormat }
            func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.unsupportedFormat }
            func invalidate() async {}
            func inspectWebM(generationID: UInt64, fileHandle: FileHandle, maxFileSizeBytes: UInt64, maxElements: Int) async throws -> WebMContainerMetadata {
                inspectWebMCalls += 1
                return try await withCheckedThrowingContinuation { cont in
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
                readClusterCalls += 1
                return try await withCheckedThrowingContinuation { cont in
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

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("webm-thumb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let goodURL = dir.appendingPathComponent("good.webm")
        try WebMFixtureBuilder.makeValidVP9(displayWidth: 128, displayHeight: 64).write(to: goodURL)
        let badURL = dir.appendingPathComponent("vp8.webm")
        try WebMFixtureBuilder.buildWebM(tracks: [WebMFixtureBuilder.TrackSpec(codecID: "V_VP8", pixelWidth: 64, pixelHeight: 64)]).write(to: badURL)

        let transport = LocalWebMTransport(helper: helper)
        let client = IsolatedDecoderClient { transport }
        let coordinator = ThumbnailCoordinator(client: client)

        let goodEntry = ImageEntry(id: "good.webm", url: goodURL, detectedFormat: nil, fileSizeBytes: 100, mediaKind: .video)
        let badEntry = ImageEntry(id: "vp8.webm", url: badURL, detectedFormat: nil, fileSizeBytes: 100, mediaKind: .video)

        coordinator.requestThumbnail(for: goodEntry)
        let goodReady = await waitUntil(timeout: .seconds(5)) { coordinator.states["good.webm"] == .ready }
        #expect(goodReady)
        #expect(coordinator.images["good.webm"] != nil)
        if let img = coordinator.images["good.webm"] {
            #expect(img.size.width >= img.size.height * 2 - 2)
        }
        #expect(transport.decodeThumbnailCalls == 0)

        let badCallsBefore = transport.inspectWebMCalls
        coordinator.requestThumbnail(for: badEntry)
        let badFailed = await waitUntil(timeout: .seconds(5)) { coordinator.states["vp8.webm"] == .failedPlaceholder }
        #expect(badFailed)
        #expect(transport.inspectWebMCalls - badCallsBefore == 1)

        // Regression test: scheduleIdlePrefetch must not send .webm to ImageIO decodeThumbnail.
        let prefetchEntry = ImageEntry(id: "prefetch.webm", url: goodURL, detectedFormat: nil, fileSizeBytes: 100, mediaKind: .video)
        coordinator.scheduleIdlePrefetch(entries: [goodEntry, prefetchEntry], currentIndex: 0)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(transport.decodeThumbnailCalls == 0)
    }

    @Test("US4: ContainerScanCoordinator extracts .webm duration via inspectWebM (bounded, nil when absent)")
    @MainActor
    func containerScanCoordinatorExtractsWebMDuration() async throws {
        let helper = IsolatedImageDecoder()
        final class DurationTransport: DecoderXPCTransport, @unchecked Sendable {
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
            func readWebMClusterPackets(generationID: UInt64, fileHandle: FileHandle, clusterOffset: UInt64, videoTrackNumber: UInt64, alphaMode: Bool, timecodeScaleNanoseconds: UInt64, maxClusterBytes: Int, maxFrameBytes: Int, maxElements: Int) async throws -> WebMClusterPackets { throw ViewerError.unsupportedFormat }
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("webm-dur-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let withDur = dir.appendingPathComponent("with_dur.webm")
        try WebMFixtureBuilder.makeValidVP9(duration: 12_500).write(to: withDur)
        let noDur = dir.appendingPathComponent("no_dur.webm")
        try WebMFixtureBuilder.makeValidVP9(duration: nil).write(to: noDur)

        let scanner = ContainerScanCoordinator(client: IsolatedDecoderClient { DurationTransport(helper: helper) })
        scanner.requestDuration(for: ImageEntry(id: "with_dur.webm", url: withDur, detectedFormat: nil, fileSizeBytes: 100, mediaKind: .video))
        let loaded = await waitUntil(timeout: .seconds(5)) { scanner.videoDurations["with_dur.webm"] != nil }
        #expect(loaded)
        if let dur = scanner.videoDurations["with_dur.webm"] {
            #expect(abs(dur - 12.5) < 0.1)
        }

        scanner.requestDuration(for: ImageEntry(id: "no_dur.webm", url: noDur, detectedFormat: nil, fileSizeBytes: 100, mediaKind: .video))
        try? await Task.sleep(for: .milliseconds(250))
        #expect(scanner.videoDurations["no_dur.webm"] == nil)
    }

    @Test("US4: Info HUD stays image-only (currentInfo == nil) for .webm video entries")
    @MainActor
    func infoHUDDisabledForWebM() {
        let model = MacViewerModel()
        let url = URL(fileURLWithPath: "/tmp/sample.webm")
        model.session = ViewerSession(
            accessMode: .singleFile(url: url),
            entries: [ImageEntry(id: "sample.webm", url: url, detectedFormat: nil, fileSizeBytes: 100, mediaKind: .video)],
            currentIndex: 0
        )
        #expect(model.currentInfo == nil)
        #expect(model.isCurrentEntryWebM)
    }

    @Test("PR3 Failure 3: VP9 Profile 2 10-bit PQ header synthesizes valid vpcC and HDR hardware session without CodecPrivate")
    func vp9Profile2TenBitPQHardwareSession() throws {
        // Minimal VP9 uncompressed header bits for Profile 2, keyframe, 10-bit (VP9 spec §6.2 / §6.2.2):
        // frame_marker = 10 (2b), profile_low_bit = 0 (1b), profile_high_bit = 1 (1b),
        // show_existing_frame = 0 (1b), frame_type = 0 (keyframe, 1b), show_frame = 1 (1b),
        // error_resilient_mode = 0 (1b) -> 0b10_0_1_0_0_1_0 = 0x92
        // Bytes 1-3: sync_code = 0x49 0x83 0x42; Byte 4 MSB: ten_or_twelve_bit = 0 (10-bit)
        let vp9Profile2Header = Data([0x92, 0x49, 0x83, 0x42, 0x00, 0x00, 0x00, 0x00])
        let parsed = WebMHardwareDecoder.parseVP9HeaderProfileAndBitDepth(vp9Profile2Header)
        #expect(parsed?.profile == 2)
        #expect(parsed?.bitDepth == 10)

        let hdrColor = WebMColorInfo(primaries: 9, transferCharacteristics: 16, matrixCoefficients: 9, range: 1, bitsPerChannel: 10)
        let desc = try WebMHardwareDecoder.makeFormatDescription(
            codec: .vp9,
            width: 1920,
            height: 1080,
            codecPrivate: nil,
            colorInfo: hdrColor,
            firstKeyframePayload: vp9Profile2Header
        )
        let sess = try WebMHardwareDecoder.makeHardwareSession(formatDescription: desc, isHDR: true)
        VTDecompressionSessionInvalidate(sess)

        // When EBML Colour/BitsPerChannel is absent, VP9 Profile 2 10-bit header alone selects HDR pixel format.
        #expect(WebMHardwareDecoder.shouldUseHDRPixelFormat(colorInfo: WebMColorInfo(), firstKeyframePayload: vp9Profile2Header) == true)
        // 8-bit Profile 0 header with default Colour metadata stays SDR.
        let vp9Profile0Header = Data([0x82, 0x49, 0x83, 0x42, 0x00, 0x00, 0x00, 0x00])
        #expect(WebMHardwareDecoder.shouldUseHDRPixelFormat(colorInfo: WebMColorInfo(), firstKeyframePayload: vp9Profile0Header) == false)
    }
}
