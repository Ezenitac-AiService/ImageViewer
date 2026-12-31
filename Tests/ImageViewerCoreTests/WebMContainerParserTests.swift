import Foundation
import Testing
@testable import ImageViewerCore

@Suite("022 WebM container models, parser, cues seek, and security limits")
struct WebMContainerParserTests {
    @Test("WebMColorInfo detects HDR transfer characteristics (PQ/HLG) vs BT.709 SDR")
    func colorInfoHDRClassification() {
        let pq = WebMColorInfo(primaries: 9, transferCharacteristics: 16, matrixCoefficients: 9, range: 1)
        let hlg = WebMColorInfo(primaries: 9, transferCharacteristics: 18, matrixCoefficients: 9, range: 1)
        let sdr = WebMColorInfo(primaries: 1, transferCharacteristics: 1, matrixCoefficients: 1, range: 1)
        let unspecified = WebMColorInfo()
        #expect(pq.isHDR)
        #expect(hlg.isHDR)
        #expect(!sdr.isHDR)
        #expect(!unspecified.isHDR)
    }

    @Test("WebMContainerMetadata.presentationAspectSize honors valid DisplayWidth/DisplayHeight and falls back to coded pixels")
    func presentationAspectSizeFallback() {
        let anamorphic = WebMContainerMetadata(
            docType: "webm",
            fileSizeBytes: 1000,
            timecodeScaleNanoseconds: 1_000_000,
            durationSeconds: 1.0,
            segmentDataOffset: 40,
            firstClusterOffset: 100,
            videoTrackNumber: 1,
            codec: .vp9,
            pixelWidth: 1440,
            pixelHeight: 1080,
            displayWidth: 1920,
            displayHeight: 1080,
            colorInfo: WebMColorInfo(),
            alphaMode: false,
            hasAudioTrack: false,
            codecPrivate: nil,
            cues: []
        )
        #expect(anamorphic.presentationAspectSize.width == 1920)
        #expect(anamorphic.presentationAspectSize.height == 1080)

        let invalidDisplay = WebMContainerMetadata(
            docType: "webm",
            fileSizeBytes: 1000,
            timecodeScaleNanoseconds: 1_000_000,
            durationSeconds: nil,
            segmentDataOffset: 40,
            firstClusterOffset: 100,
            videoTrackNumber: 1,
            codec: .vp9,
            pixelWidth: 1280,
            pixelHeight: 720,
            displayWidth: 0,
            displayHeight: 720,
            colorInfo: WebMColorInfo(),
            alphaMode: false,
            hasAudioTrack: false,
            codecPrivate: nil,
            cues: []
        )
        #expect(invalidDisplay.presentationAspectSize.width == 1280)
        #expect(invalidDisplay.presentationAspectSize.height == 720)
    }

    @Test("WebMCueIndex direct scrub and directional Shift+Left/Right monotonic seek on >5s GOPs")
    func cueIndexDirectionalSeekMath() {
        let sec: UInt64 = 1_000_000_000
        let cues = [
            WebMCuePoint(timeNanoseconds: 0, clusterFileOffset: 100),
            WebMCuePoint(timeNanoseconds: 10 * sec, clusterFileOffset: 200),
            WebMCuePoint(timeNanoseconds: 20 * sec, clusterFileOffset: 300),
        ]

        // Direct scrub snaps to nearest preceding CuePoint.
        #expect(WebMCueIndex.directScrubTarget(for: 7 * sec, cues: cues)?.timeNanoseconds == 0)
        #expect(WebMCueIndex.directScrubTarget(for: 10 * sec, cues: cues)?.timeNanoseconds == 10 * sec)
        #expect(WebMCueIndex.directScrubTarget(for: 25 * sec, cues: cues)?.timeNanoseconds == 20 * sec)

        // Shift+Right (+5 s) from t=2 s on a 10 s GOP MUST advance to 10 s (never jump backward to 0 s).
        #expect(WebMCueIndex.directionalSeekTarget(currentNs: 2 * sec, deltaNs: 5_000_000_000, durationNs: 25 * sec, cues: cues)?.timeNanoseconds == 10 * sec)
        // Shift+Right from near end clamps to last cue.
        #expect(WebMCueIndex.directionalSeekTarget(currentNs: 21 * sec, deltaNs: 5_000_000_000, durationNs: 25 * sec, cues: cues)?.timeNanoseconds == 20 * sec)
        // Shift+Left (-5 s) from t=12 s targets 7 s -> nearest preceding cue 0 s (Post-T033 Spec 1 Changed Expectation: was 10 * sec).
        #expect(WebMCueIndex.directionalSeekTarget(currentNs: 12 * sec, deltaNs: -5_000_000_000, durationNs: 25 * sec, cues: cues)?.timeNanoseconds == 0)
        // Shift+Left (-5 s) from t=16 s on a 10 s GOP targets 11 s -> cue 10 s.
        #expect(WebMCueIndex.directionalSeekTarget(currentNs: 16 * sec, deltaNs: -5_000_000_000, durationNs: 25 * sec, cues: cues)?.timeNanoseconds == 10 * sec)
        // Shift+Left (-5 s) on 1 s GOPs from t=33 s targets 28 s (not 32 s).
        let oneSecCues = (0...40).map { WebMCuePoint(timeNanoseconds: UInt64($0) * sec, clusterFileOffset: UInt64(100 + $0 * 10)) }
        #expect(WebMCueIndex.directionalSeekTarget(currentNs: 33 * sec, deltaNs: -5_000_000_000, durationNs: 40 * sec, cues: oneSecCues)?.timeNanoseconds == 28 * sec)
        // Shift+Left from t=10 s jumps to 0 s.
        #expect(WebMCueIndex.directionalSeekTarget(currentNs: 10 * sec, deltaNs: -5_000_000_000, durationNs: 25 * sec, cues: cues)?.timeNanoseconds == 0)
        // Shift+Left from t=0 s clamps to 0 s.
        #expect(WebMCueIndex.directionalSeekTarget(currentNs: 0, deltaNs: -5_000_000_000, durationNs: 25 * sec, cues: cues)?.timeNanoseconds == 0)
    }

    @Test("WebMColorInfo preserves optional bitsPerChannel from EBML Colour 0x55B2")
    func colorInfoBitsPerChannel() throws {
        let tenBit = WebMColorInfo(primaries: 9, transferCharacteristics: 16, matrixCoefficients: 9, range: 1, bitsPerChannel: 10)
        #expect(tenBit.bitsPerChannel == 10)
        #expect(tenBit.isHDR)
        let defaultColor = WebMColorInfo()
        #expect(defaultColor.bitsPerChannel == nil)

        func makeWebMWithBitsPerChannel(_ bits: UInt64) -> Data {
            let ebmlHeader = WebMFixtureBuilder.element(
                id: [0x1A, 0x45, 0xDF, 0xA3],
                payload: WebMFixtureBuilder.element(id: [0x42, 0x82], payload: Array("webm".utf8))
            )
            let info = WebMFixtureBuilder.element(
                id: [0x15, 0x49, 0xA9, 0x66],
                payload: WebMFixtureBuilder.element(id: [0x2A, 0xD7, 0xB1], payload: WebMFixtureBuilder.uintBytes(1_000_000))
            )
            let colour = WebMFixtureBuilder.element(
                id: [0x55, 0xB0],
                payload: WebMFixtureBuilder.element(id: [0x55, 0xB2], payload: WebMFixtureBuilder.uintBytes(bits))
            )
            let video = WebMFixtureBuilder.element(
                id: [0xE0],
                payload: WebMFixtureBuilder.element(id: [0xB0], payload: WebMFixtureBuilder.uintBytes(64))
                    + WebMFixtureBuilder.element(id: [0xBA], payload: WebMFixtureBuilder.uintBytes(64))
                    + colour
            )
            let trackEntry = WebMFixtureBuilder.element(
                id: [0xAE],
                payload: WebMFixtureBuilder.element(id: [0xD7], payload: WebMFixtureBuilder.uintBytes(1))
                    + WebMFixtureBuilder.element(id: [0x83], payload: WebMFixtureBuilder.uintBytes(1))
                    + WebMFixtureBuilder.element(id: [0x86], payload: Array("V_VP9".utf8))
                    + video
            )
            let tracks = WebMFixtureBuilder.element(id: [0x16, 0x54, 0xAE, 0x6B], payload: trackEntry)
            let cluster = WebMFixtureBuilder.element(
                id: [0x1F, 0x43, 0xB6, 0x75],
                payload: WebMFixtureBuilder.element(id: [0xE7], payload: WebMFixtureBuilder.uintBytes(0))
            )
            let segment = WebMFixtureBuilder.element(id: [0x18, 0x53, 0x80, 0x67], payload: info + tracks + cluster)
            return Data(ebmlHeader + segment)
        }

        #expect(try WebMContainerParser.inspect(data: makeWebMWithBitsPerChannel(10)).colorInfo.bitsPerChannel == 10)
        #expect(try WebMContainerParser.inspect(data: makeWebMWithBitsPerChannel(7)).colorInfo.bitsPerChannel == nil)
        #expect(try WebMContainerParser.inspect(data: makeWebMWithBitsPerChannel(16)).colorInfo.bitsPerChannel == nil)
    }

    @Test("WebMClusterPackets binary framing round-trips packets and optional alphaPayload")
    func clusterPacketsBinaryRoundTrip() throws {
        let packets = [
            WebMVideoFramePacket(
                presentationTimeNanoseconds: 0,
                durationNanoseconds: 33_333_333,
                isKeyframe: true,
                payload: Data(WebMFixtureBuilder.minimalVP9AlphaColorKeyframe),
                alphaPayload: Data(WebMFixtureBuilder.minimalVP9AlphaPlaneKeyframe)
            ),
            WebMVideoFramePacket(
                presentationTimeNanoseconds: 33_333_333,
                durationNanoseconds: nil,
                isKeyframe: false,
                payload: Data([0x01, 0x02, 0x03]),
                alphaPayload: nil
            ),
        ]
        let original = WebMClusterPackets(
            clusterOffset: 512,
            nextClusterOffset: 1024,
            packets: packets,
            isEndOfStream: false
        )
        let encoded = try original.encodeBinary()
        let decoded = try WebMClusterPackets.decodeBinary(encoded)
        #expect(decoded == original)
    }

    // MARK: - Negative Security & Boundary Tests (T010, FR-005–FR-009, SC-003)

    @Test("WebMContainerParser rejects scriptable prefixes fail-closed before EBML parsing")
    func rejectsScriptablePayloads() {
        let samples = [
            "<svg xmlns=\"http://www.w3.org/2000/svg\"></svg>",
            "<?xml version=\"1.0\"?>",
            "<!DOCTYPE html><html>",
            "<html><body></body></html>",
            "%PDF-1.7",
            "%!PS-Adobe-3.0",
            "push graphic-context",
        ]
        for s in samples {
            #expect(throws: ViewerError.spoofedOrScriptablePayload) {
                _ = try WebMContainerParser.inspect(data: WebMFixtureBuilder.makeScriptablePayload(s))
            }
        }
    }

    @Test("WebMContainerParser rejects matroska DocType, truncated headers, bad VINT, and deep nesting")
    func rejectsInvalidContainerStructures() {
        let mkv = WebMFixtureBuilder.buildWebM(docType: "matroska")
        #expect(throws: ViewerError.unsupportedFormat) {
            _ = try WebMContainerParser.inspect(data: mkv)
        }
        #expect(throws: ViewerError.unsupportedFormat) {
            _ = try WebMContainerParser.inspect(data: Data([0x1A, 0x45]))
        }
        #expect(throws: ViewerError.decodeFailed) {
            _ = try WebMContainerParser.inspect(data: WebMFixtureBuilder.makeBadVintHeader())
        }
        #expect(throws: ViewerError.decodeFailed) {
            _ = try WebMContainerParser.inspect(data: WebMFixtureBuilder.makeDeeplyNested(depth: 10))
        }
    }

    @Test("WebMContainerParser selects enabled FlagDefault video track and rejects ContentEncodings and audio-only")
    func trackSelectionAndContentEncodings() throws {
        // Audio-only container rejected.
        let audioOnly = WebMFixtureBuilder.buildWebM(
            tracks: [WebMFixtureBuilder.TrackSpec(trackNumber: 1, trackType: 2, codecID: "A_OPUS")]
        )
        #expect(throws: ViewerError.unsupportedFormat) {
            _ = try WebMContainerParser.inspect(data: audioOnly)
        }

        // Multiple video tracks: picks enabled FlagDefault == 1 (track 2) over non-default (track 1).
        let multi = WebMFixtureBuilder.buildWebM(tracks: [
            WebMFixtureBuilder.TrackSpec(trackNumber: 1, trackType: 1, flagEnabled: 1, flagDefault: 0, codecID: "V_VP8"),
            WebMFixtureBuilder.TrackSpec(trackNumber: 2, trackType: 1, flagEnabled: 1, flagDefault: 1, codecID: "V_VP9"),
            WebMFixtureBuilder.TrackSpec(trackNumber: 3, trackType: 2, codecID: "A_OPUS"),
        ])
        let meta = try WebMContainerParser.inspect(data: multi)
        #expect(meta.videoTrackNumber == 2)
        #expect(meta.codec == .vp9)
        #expect(meta.hasAudioTrack)

        // ContentEncodings rejected fail-closed.
        let encrypted = WebMFixtureBuilder.buildWebM(tracks: [
            WebMFixtureBuilder.TrackSpec(trackNumber: 1, trackType: 1, codecID: "V_VP9", includeContentEncodings: true),
        ])
        #expect(throws: ViewerError.unsupportedFormat) {
            _ = try WebMContainerParser.inspect(data: encrypted)
        }
    }

    @Test("WebMContainerParser parses Colour HDR metadata, missing Cues/Duration, and rejects oversized resolution")
    func parsesColourAndCaps() throws {
        let pqData = WebMFixtureBuilder.makeValidVP9(duration: nil, includeCues: false, color: .pq)
        let pqMeta = try WebMContainerParser.inspect(data: pqData)
        #expect(pqMeta.colorInfo.isHDR)
        #expect(pqMeta.colorInfo.transferCharacteristics == 16)
        #expect(pqMeta.durationSeconds == nil)
        #expect(pqMeta.cues.isEmpty)

        let hlgMeta = try WebMContainerParser.inspect(data: WebMFixtureBuilder.makeValidVP9(color: .hlg))
        #expect(hlgMeta.colorInfo.isHDR)

        let hugeRes = WebMFixtureBuilder.buildWebM(
            tracks: [WebMFixtureBuilder.TrackSpec(pixelWidth: 8000, pixelHeight: 4320)]
        )
        #expect(throws: ViewerError.pixelLimitExceeded) {
            _ = try WebMContainerParser.inspect(data: hugeRes)
        }
    }

    @Test("WebMContainerParser enforces element cap, file size cap, CWE-190 Cue overflow, and AlphaMode BlockAdditions")
    func enforcesLimitsOverflowAndAlpha() throws {
        let valid = WebMFixtureBuilder.makeValidVP9()
        #expect(throws: ViewerError.fileTooLarge) {
            _ = try WebMContainerParser.inspect(data: valid, maxFileSizeBytes: 10)
        }
        #expect(throws: ViewerError.decodeFailed) {
            _ = try WebMContainerParser.inspect(data: valid, maxElements: 5)
        }

        // CWE-190 CueTime * timecodeScale overflow
        let overflowCue = WebMFixtureBuilder.buildWebM(
            timecodeScale: 1_000_000_000,
            includeCues: false,
            extraCues: [(time: UInt64.max / 2, position: 0)]
        )
        #expect(throws: ViewerError.arithmeticOverflow) {
            _ = try WebMContainerParser.inspect(data: overflowCue)
        }

        // Valid AlphaMode = 1 extracts alphaPayload
        let alphaData = WebMFixtureBuilder.makeValidVP9Alpha()
        let alphaMeta = try WebMContainerParser.inspect(data: alphaData)
        #expect(alphaMeta.alphaMode)
        let alphaCluster = try WebMContainerParser.readClusterPackets(
            data: alphaData,
            clusterOffset: alphaMeta.firstClusterOffset,
            videoTrackNumber: alphaMeta.videoTrackNumber,
            alphaMode: true,
            timecodeScaleNanoseconds: alphaMeta.timecodeScaleNanoseconds
        )
        #expect(alphaCluster.packets.first?.alphaPayload?.count == WebMFixtureBuilder.minimalVP9AlphaPlaneKeyframe.count)

        // Malformed AlphaMode = 1 (BlockAddID == 2 instead of 1) fails closed
        let badAlpha = WebMFixtureBuilder.buildWebM(
            tracks: [WebMFixtureBuilder.TrackSpec(alphaMode: 1)],
            clusters: [WebMFixtureBuilder.ClusterSpec(timestamp: 0, blocks: [
                WebMFixtureBuilder.ClusterBlockSpec(
                    payload: WebMFixtureBuilder.minimalVP9AlphaColorKeyframe,
                    alphaPayload: WebMFixtureBuilder.minimalVP9AlphaPlaneKeyframe,
                    blockAddID: 2
                ),
            ])]
        )
        let badMeta = try WebMContainerParser.inspect(data: badAlpha)
        #expect(throws: ViewerError.decodeFailed) {
            _ = try WebMContainerParser.readClusterPackets(
                data: badAlpha,
                clusterOffset: badMeta.firstClusterOffset,
                videoTrackNumber: badMeta.videoTrackNumber,
                alphaMode: true,
                timecodeScaleNanoseconds: badMeta.timecodeScaleNanoseconds
            )
        }

        // Backward mid-stream timestamp inside a cluster fails closed
        let backward = WebMFixtureBuilder.buildWebM(
            clusters: [WebMFixtureBuilder.ClusterSpec(timestamp: 100, blocks: [
                WebMFixtureBuilder.ClusterBlockSpec(relativeTimestamp: 50),
                WebMFixtureBuilder.ClusterBlockSpec(relativeTimestamp: 10),
            ])]
        )
        let bwMeta = try WebMContainerParser.inspect(data: backward)
        #expect(throws: ViewerError.decodeFailed) {
            _ = try WebMContainerParser.readClusterPackets(
                data: backward,
                clusterOffset: bwMeta.firstClusterOffset,
                videoTrackNumber: bwMeta.videoTrackNumber,
                alphaMode: false,
                timecodeScaleNanoseconds: bwMeta.timecodeScaleNanoseconds
            )
        }
    }
}
