import Foundation

/// Pure-Swift deterministic EBML/WebM fixture generator (`022-webm-hardware-playback`, `T002`).
/// Embeds minimal valid 64x64 solid-color VP9 Profile 0, VP9 `AlphaMode = 1`, and AV1 Main Profile
/// keyframe bitstreams so hardware `VTDecompressionSession` tests run deterministically with zero
/// external files or dependencies.
public enum WebMFixtureBuilder {
    // Minimal 64x64 solid red VP9 Profile 0 keyframe (43 bytes).
    public static let minimalVP9RedKeyframe: [UInt8] = [
        0x82, 0x49, 0x83, 0x42, 0x00, 0x03, 0xF0, 0x03, 0xF6, 0x00, 0x38, 0x24, 0x1C, 0x18, 0x4A, 0x00,
        0x00, 0x30, 0x60, 0x00, 0x00, 0x13, 0xBF, 0xFF, 0xF8, 0x73, 0x10, 0x00, 0x08, 0xFF, 0xFF, 0xFF,
        0xF7, 0x14, 0xDB, 0xFF, 0xFF, 0xFF, 0xFE, 0xAC, 0x75, 0x80, 0x00,
    ]

    // Minimal 64x64 solid green (alpha 0.5) VP9 Profile 0 color keyframe (42 bytes).
    public static let minimalVP9AlphaColorKeyframe: [UInt8] = [
        0x82, 0x49, 0x83, 0x42, 0x00, 0x03, 0xF0, 0x03, 0xF6, 0x00, 0x38, 0x24, 0x1C, 0x18, 0x4A, 0x00,
        0x00, 0x30, 0x60, 0x00, 0x00, 0x1C, 0xDF, 0xFF, 0xFC, 0x39, 0x88, 0x00, 0x04, 0x7F, 0xFF, 0xFF,
        0xFB, 0x8A, 0x6D, 0xFF, 0xFF, 0xFF, 0xFE, 0x22, 0x20, 0x00,
    ]

    // Minimal 64x64 VP9 Profile 0 luma alpha plane keyframe (24 bytes, BlockAddID == 1).
    public static let minimalVP9AlphaPlaneKeyframe: [UInt8] = [
        0x82, 0x49, 0x83, 0x42, 0x00, 0x03, 0xF0, 0x03, 0xF6, 0x00, 0x38, 0x24, 0x1C, 0x18, 0x4A, 0x00,
        0x00, 0x30, 0x60, 0x00, 0x00, 0x4E, 0x00, 0x00,
    ]

    // Minimal AV1 av1C CodecPrivate (17 bytes, 64x64 Main Profile).
    public static let minimalAV1CodecPrivate: [UInt8] = [
        0x81, 0x00, 0x0C, 0x00, 0x0A, 0x0B, 0x02, 0x00, 0x00, 0x05, 0x55, 0x7F, 0xFC, 0x02, 0xF8, 0x00,
        0x40,
    ]

    // Minimal 64x64 solid blue AV1 Main Profile keyframe (37 bytes).
    public static let minimalAV1BlueKeyframe: [UInt8] = [
        0x0A, 0x0B, 0x02, 0x00, 0x00, 0x05, 0x55, 0x7F, 0xFC, 0x6A, 0xF9, 0x80, 0x40, 0x32, 0x16, 0x10,
        0x00, 0xBA, 0x02, 0x08, 0x20, 0x41, 0x01, 0x00, 0x00, 0x08, 0x00, 0x95, 0xCF, 0x4B, 0x7E, 0x83,
        0x9E, 0xA7, 0x53, 0x64, 0x40,
    ]

    public struct ColorSpec: Sendable {
        public var primaries: UInt64?
        public var transferCharacteristics: UInt64?
        public var matrixCoefficients: UInt64?
        public var range: UInt64?

        public init(
            primaries: UInt64? = nil,
            transferCharacteristics: UInt64? = nil,
            matrixCoefficients: UInt64? = nil,
            range: UInt64? = nil
        ) {
            self.primaries = primaries
            self.transferCharacteristics = transferCharacteristics
            self.matrixCoefficients = matrixCoefficients
            self.range = range
        }

        public static let bt709 = ColorSpec(primaries: 1, transferCharacteristics: 1, matrixCoefficients: 1, range: 1)
        public static let pq = ColorSpec(primaries: 9, transferCharacteristics: 16, matrixCoefficients: 9, range: 1)
        public static let hlg = ColorSpec(primaries: 9, transferCharacteristics: 18, matrixCoefficients: 9, range: 1)
    }

    public struct TrackSpec: Sendable {
        public var trackNumber: UInt64
        public var trackType: UInt64 // 1 = video, 2 = audio
        public var flagEnabled: UInt64
        public var flagDefault: UInt64
        public var codecID: String
        public var codecPrivate: [UInt8]?
        public var pixelWidth: UInt64
        public var pixelHeight: UInt64
        public var displayWidth: UInt64?
        public var displayHeight: UInt64?
        public var alphaMode: UInt64?
        public var color: ColorSpec?
        public var includeContentEncodings: Bool

        public init(
            trackNumber: UInt64 = 1,
            trackType: UInt64 = 1,
            flagEnabled: UInt64 = 1,
            flagDefault: UInt64 = 1,
            codecID: String = "V_VP9",
            codecPrivate: [UInt8]? = nil,
            pixelWidth: UInt64 = 64,
            pixelHeight: UInt64 = 64,
            displayWidth: UInt64? = nil,
            displayHeight: UInt64? = nil,
            alphaMode: UInt64? = nil,
            color: ColorSpec? = nil,
            includeContentEncodings: Bool = false
        ) {
            self.trackNumber = trackNumber
            self.trackType = trackType
            self.flagEnabled = flagEnabled
            self.flagDefault = flagDefault
            self.codecID = codecID
            self.codecPrivate = codecPrivate
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
            self.displayWidth = displayWidth
            self.displayHeight = displayHeight
            self.alphaMode = alphaMode
            self.color = color
            self.includeContentEncodings = includeContentEncodings
        }
    }

    public struct ClusterBlockSpec: Sendable {
        public var trackNumber: UInt64
        public var relativeTimestamp: Int16
        public var isKeyframe: Bool
        public var payload: [UInt8]
        public var alphaPayload: [UInt8]?
        public var blockAddID: UInt64

        public init(
            trackNumber: UInt64 = 1,
            relativeTimestamp: Int16 = 0,
            isKeyframe: Bool = true,
            payload: [UInt8] = WebMFixtureBuilder.minimalVP9RedKeyframe,
            alphaPayload: [UInt8]? = nil,
            blockAddID: UInt64 = 1
        ) {
            self.trackNumber = trackNumber
            self.relativeTimestamp = relativeTimestamp
            self.isKeyframe = isKeyframe
            self.payload = payload
            self.alphaPayload = alphaPayload
            self.blockAddID = blockAddID
        }
    }

    public struct ClusterSpec: Sendable {
        public var timestamp: UInt64
        public var blocks: [ClusterBlockSpec]

        public init(timestamp: UInt64 = 0, blocks: [ClusterBlockSpec]) {
            self.timestamp = timestamp
            self.blocks = blocks
        }
    }

    public static func encodeVintSize(_ value: UInt64) -> [UInt8] {
        for width in 1...8 {
            let maxVal = (UInt64(1) << (7 * width)) - 2
            if value <= maxVal {
                var out = [UInt8](repeating: 0, count: width)
                var v = value
                for i in stride(from: width - 1, through: 0, by: -1) {
                    out[i] = UInt8(v & 0xFF)
                    v >>= 8
                }
                out[0] |= UInt8(0x80 >> (width - 1))
                return out
            }
        }
        return [0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]
    }

    public static func element(id: [UInt8], payload: [UInt8]) -> [UInt8] {
        id + encodeVintSize(UInt64(payload.count)) + payload
    }

    public static func uintBytes(_ value: UInt64) -> [UInt8] {
        if value == 0 { return [0] }
        var v = value
        var out: [UInt8] = []
        while v > 0 {
            out.append(UInt8(v & 0xFF))
            v >>= 8
        }
        return out.reversed()
    }

    public static func float64Bytes(_ value: Double) -> [UInt8] {
        var bits = value.bitPattern.bigEndian
        return withUnsafeBytes(of: &bits) { Array($0) }
    }

    public static func ebmlHeader(docType: String = "webm") -> [UInt8] {
        let payload =
            element(id: [0x42, 0x86], payload: [1]) + // EBMLVersion
            element(id: [0x42, 0xF7], payload: [1]) + // EBMLReadVersion
            element(id: [0x42, 0xF2], payload: [4]) + // EBMLMaxIDLength
            element(id: [0x42, 0xF3], payload: [8]) + // EBMLMaxSizeLength
            element(id: [0x42, 0x82], payload: Array(docType.utf8)) + // DocType
            element(id: [0x42, 0x87], payload: [4]) + // DocTypeVersion
            element(id: [0x42, 0x85], payload: [2])   // DocTypeReadVersion
        return element(id: [0x1A, 0x45, 0xDF, 0xA3], payload: payload)
    }

    public static func buildWebM(
        docType: String = "webm",
        timecodeScale: UInt64 = 1_000_000,
        duration: Double? = 1000.0,
        tracks: [TrackSpec] = [TrackSpec()],
        clusters: [ClusterSpec] = [ClusterSpec(timestamp: 0, blocks: [ClusterBlockSpec()])],
        includeCues: Bool = true,
        cueTrack: UInt64 = 1,
        extraCues: [(time: UInt64, position: UInt64)] = []
    ) -> Data {
        var infoPayload = element(id: [0x2A, 0xD7, 0xB1], payload: uintBytes(timecodeScale))
        if let duration {
            infoPayload += element(id: [0x44, 0x89], payload: float64Bytes(duration))
        }
        let infoElement = element(id: [0x15, 0x49, 0xA9, 0x66], payload: infoPayload)

        var tracksPayload: [UInt8] = []
        for t in tracks {
            var entry =
                element(id: [0xD7], payload: uintBytes(t.trackNumber)) +
                element(id: [0x83], payload: uintBytes(t.trackType)) +
                element(id: [0xB9], payload: uintBytes(t.flagEnabled)) +
                element(id: [0x88], payload: uintBytes(t.flagDefault)) +
                element(id: [0x86], payload: Array(t.codecID.utf8))
            if let cp = t.codecPrivate {
                entry += element(id: [0x63, 0xA2], payload: cp)
            }
            if t.trackType == 1 {
                var video =
                    element(id: [0xB0], payload: uintBytes(t.pixelWidth)) +
                    element(id: [0xBA], payload: uintBytes(t.pixelHeight))
                if let dw = t.displayWidth {
                    video += element(id: [0x54, 0xB0], payload: uintBytes(dw))
                }
                if let dh = t.displayHeight {
                    video += element(id: [0x54, 0xBA], payload: uintBytes(dh))
                }
                if let am = t.alphaMode {
                    video += element(id: [0x53, 0xC0], payload: uintBytes(am))
                }
                if let c = t.color {
                    var cp: [UInt8] = []
                    if let p = c.primaries { cp += element(id: [0x55, 0xBB], payload: uintBytes(p)) }
                    if let tr = c.transferCharacteristics { cp += element(id: [0x55, 0xBA], payload: uintBytes(tr)) }
                    if let mc = c.matrixCoefficients { cp += element(id: [0x55, 0xB1], payload: uintBytes(mc)) }
                    if let rg = c.range { cp += element(id: [0x55, 0xB9], payload: uintBytes(rg)) }
                    video += element(id: [0x55, 0xB0], payload: cp)
                }
                entry += element(id: [0xE0], payload: video)
            }
            if t.includeContentEncodings {
                let enc = element(id: [0x62, 0x40], payload: element(id: [0x50, 0x31], payload: [0]))
                entry += element(id: [0x6D, 0x80], payload: enc)
            }
            tracksPayload += element(id: [0xAE], payload: entry)
        }
        let tracksElement = element(id: [0x16, 0x54, 0xAE, 0x6B], payload: tracksPayload)

        var clusterBytes: [[UInt8]] = []
        for cluster in clusters {
            var cp = element(id: [0xE7], payload: uintBytes(cluster.timestamp))
            for block in cluster.blocks {
                let ts = block.relativeTimestamp
                let header = encodeVintSize(block.trackNumber) + [UInt8((ts >> 8) & 0xFF), UInt8(ts & 0xFF)]
                if let alpha = block.alphaPayload {
                    let blockData = header + [0x00] + block.payload
                    let more =
                        element(id: [0xEE], payload: uintBytes(block.blockAddID)) +
                        element(id: [0xA5], payload: alpha)
                    let additions = element(id: [0x75, 0xA1], payload: element(id: [0xA6], payload: more))
                    cp += element(id: [0xA0], payload: element(id: [0xA1], payload: blockData) + additions)
                } else {
                    let flags: UInt8 = block.isKeyframe ? 0x80 : 0x00
                    cp += element(id: [0xA3], payload: header + [flags] + block.payload)
                }
            }
            clusterBytes.append(element(id: [0x1F, 0x43, 0xB6, 0x75], payload: cp))
        }

        let headerAndTracks = infoElement + tracksElement
        var segmentPayload = headerAndTracks
        var cueEntries: [(time: UInt64, position: UInt64)] = extraCues
        if includeCues {
            var runningOffset = UInt64(headerAndTracks.count)
            for (idx, cb) in clusterBytes.enumerated() {
                cueEntries.append((time: clusters[idx].timestamp, position: runningOffset))
                runningOffset += UInt64(cb.count)
            }
        }

        var cuesElement: [UInt8] = []
        if includeCues || !extraCues.isEmpty {
            var cuesPayload: [UInt8] = []
            for cue in cueEntries {
                let pos = element(id: [0xF7], payload: uintBytes(cueTrack)) +
                    element(id: [0xF1], payload: uintBytes(cue.position))
                let point = element(id: [0xB3], payload: uintBytes(cue.time)) +
                    element(id: [0xB7], payload: pos)
                cuesPayload += element(id: [0xBB], payload: point)
            }
            cuesElement = element(id: [0x1C, 0x53, 0xBB, 0x6B], payload: cuesPayload)
            // Recompute CueClusterPosition after placing Cues right before Clusters.
            if includeCues {
                var newCuesPayload: [UInt8] = []
                var runningOffset = UInt64(headerAndTracks.count)
                for _ in 0..<2 {
                    newCuesPayload = []
                    let estLen = cuesElement.count
                    runningOffset = UInt64(headerAndTracks.count + estLen)
                    for (idx, cb) in clusterBytes.enumerated() {
                        let pos = element(id: [0xF7], payload: uintBytes(cueTrack)) +
                            element(id: [0xF1], payload: uintBytes(runningOffset))
                        let point = element(id: [0xB3], payload: uintBytes(clusters[idx].timestamp)) +
                            element(id: [0xB7], payload: pos)
                        newCuesPayload += element(id: [0xBB], payload: point)
                        runningOffset += UInt64(cb.count)
                    }
                    for cue in extraCues {
                        let pos = element(id: [0xF7], payload: uintBytes(cueTrack)) +
                            element(id: [0xF1], payload: uintBytes(cue.position))
                        let point = element(id: [0xB3], payload: uintBytes(cue.time)) +
                            element(id: [0xB7], payload: pos)
                        newCuesPayload += element(id: [0xBB], payload: point)
                    }
                    cuesElement = element(id: [0x1C, 0x53, 0xBB, 0x6B], payload: newCuesPayload)
                }
            }
        }

        segmentPayload += cuesElement
        for cb in clusterBytes {
            segmentPayload += cb
        }

        let header = ebmlHeader(docType: docType)
        let segment = element(id: [0x18, 0x53, 0x80, 0x67], payload: segmentPayload)
        return Data(header + segment)
    }

    public static func makeValidVP9(
        duration: Double? = 1000.0,
        includeCues: Bool = true,
        displayWidth: UInt64? = nil,
        displayHeight: UInt64? = nil,
        color: ColorSpec? = .bt709,
        hasAudioTrack: Bool = false
    ) -> Data {
        var tracks = [TrackSpec(
            trackNumber: 1,
            trackType: 1,
            codecID: "V_VP9",
            pixelWidth: 64,
            pixelHeight: 64,
            displayWidth: displayWidth,
            displayHeight: displayHeight,
            color: color
        )]
        if hasAudioTrack {
            tracks.append(TrackSpec(trackNumber: 2, trackType: 2, codecID: "A_OPUS"))
        }
        return buildWebM(duration: duration, tracks: tracks, includeCues: includeCues)
    }

    public static func makeValidVP9Alpha() -> Data {
        let track = TrackSpec(
            trackNumber: 1,
            trackType: 1,
            codecID: "V_VP9",
            pixelWidth: 64,
            pixelHeight: 64,
            alphaMode: 1,
            color: .bt709
        )
        let block = ClusterBlockSpec(
            trackNumber: 1,
            relativeTimestamp: 0,
            isKeyframe: true,
            payload: minimalVP9AlphaColorKeyframe,
            alphaPayload: minimalVP9AlphaPlaneKeyframe,
            blockAddID: 1
        )
        return buildWebM(tracks: [track], clusters: [ClusterSpec(timestamp: 0, blocks: [block])])
    }

    public static func makeValidAV1() -> Data {
        let track = TrackSpec(
            trackNumber: 1,
            trackType: 1,
            codecID: "V_AV1",
            codecPrivate: minimalAV1CodecPrivate,
            pixelWidth: 64,
            pixelHeight: 64,
            color: .bt709
        )
        let block = ClusterBlockSpec(
            trackNumber: 1,
            relativeTimestamp: 0,
            isKeyframe: true,
            payload: minimalAV1BlueKeyframe
        )
        return buildWebM(tracks: [track], clusters: [ClusterSpec(timestamp: 0, blocks: [block])])
    }

    public static func makeScriptablePayload(_ prefix: String) -> Data {
        Data(prefix.utf8)
    }

    public static func makeBadVintHeader() -> Data {
        // EBML header followed by Segment with illegal 0x00 VINT size marker.
        Data(ebmlHeader(docType: "webm") + [0x18, 0x53, 0x80, 0x67, 0x00, 0x01, 0x02])
    }

    public static func makeDeeplyNested(depth: Int) -> Data {
        var payload: [UInt8] = element(id: [0x2A, 0xD7, 0xB1], payload: uintBytes(1_000_000))
        for _ in 0..<depth {
            payload = element(id: [0x15, 0x49, 0xA9, 0x66], payload: payload)
        }
        return Data(ebmlHeader(docType: "webm") + element(id: [0x18, 0x53, 0x80, 0x67], payload: payload))
    }

    public static func writeTempFile(_ data: Data, ext: String = "webm") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("webm-fixture-\(UUID().uuidString).\(ext)")
        try data.write(to: url, options: .atomic)
        return url
    }
}
