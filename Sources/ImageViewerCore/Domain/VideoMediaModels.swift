import Foundation

/// Distinguishes still/animated image entries from native video entries (`016-video-media`, `W3`).
public enum MediaKind: String, Codable, Equatable, Sendable {
    case image
    case video
}

/// Zero-dependency Apple native video container UTIs (`016`, `Q1: A`; `022` adds `webm`).
public enum VideoFormat: String, CaseIterable, Codable, Sendable {
    case mp4 = "public.mpeg-4"
    case mov = "com.apple.quicktime-movie"
    case m4v = "com.apple.m4v-video"
    case webm = "org.webmproject.webm"
}

/// Hard resource and security caps for bounded EBML/WebM parsing (`022`, `FR-007`, `data-model.md`).
public enum WebMParserLimits {
    public static let maxFileSizeBytes: UInt64 = 4_294_967_296
    public static let maxVintWidth: Int = 8
    public static let maxNestingDepth: Int = 8
    public static let maxClusterBufferBytes: Int = 33_554_432
    public static let maxFrameBytes: Int = 16_777_216
    public static let maxWidth: Int = 7_680
    public static let maxHeight: Int = 4_320
    public static let maxElementsPerCall: Int = 1_000_000
    public static let maxCuePoints: Int = 65_536
    public static let maxCodecPrivateBytes: Int = 65_536
    public static let xpcTimeoutSeconds: Int = 15
    public static let silentVolumeTimeoutSeconds: Int = 30
}

/// Recognized WebM video codec identifiers (`022`, `data-model.md` §2.1).
public enum WebMVideoCodec: Codable, Equatable, Sendable {
    case vp9
    case av1
    case vp8
    case unknown(String)

    public init(codecID: String) {
        switch codecID {
        case "V_VP9": self = .vp9
        case "V_AV1": self = .av1
        case "V_VP8": self = .vp8
        default: self = .unknown(codecID)
        }
    }

    public var codecID: String {
        switch self {
        case .vp9: return "V_VP9"
        case .av1: return "V_AV1"
        case .vp8: return "V_VP8"
        case .unknown(let id): return id
        }
    }
}

/// Parsed EBML `Colour` metadata (`022`, `data-model.md` §2.2).
public struct WebMColorInfo: Codable, Equatable, Sendable {
    public let primaries: UInt64?
    public let transferCharacteristics: UInt64?
    public let matrixCoefficients: UInt64?
    public let range: UInt64?
    public let bitsPerChannel: UInt64?

    public init(
        primaries: UInt64? = nil,
        transferCharacteristics: UInt64? = nil,
        matrixCoefficients: UInt64? = nil,
        range: UInt64? = nil,
        bitsPerChannel: UInt64? = nil
    ) {
        self.primaries = primaries
        self.transferCharacteristics = transferCharacteristics
        self.matrixCoefficients = matrixCoefficients
        self.range = range
        self.bitsPerChannel = bitsPerChannel
    }

    /// `true` for PQ (16) or HLG (18) transfer characteristics.
    public var isHDR: Bool {
        transferCharacteristics == 16 || transferCharacteristics == 18
    }
}

/// Single WebM `CuePoint` entry (`022`, `data-model.md` §2.3).
public struct WebMCuePoint: Codable, Equatable, Sendable {
    public let timeNanoseconds: UInt64
    public let clusterFileOffset: UInt64

    public init(timeNanoseconds: UInt64, clusterFileOffset: UInt64) {
        self.timeNanoseconds = timeNanoseconds
        self.clusterFileOffset = clusterFileOffset
    }
}

/// Validated WebM container header metadata (`022`, `data-model.md` §2.4).
public struct WebMContainerMetadata: Codable, Equatable, Sendable {
    public let docType: String
    public let fileSizeBytes: UInt64
    public let timecodeScaleNanoseconds: UInt64
    public let durationSeconds: Double?
    public let segmentDataOffset: UInt64
    public let firstClusterOffset: UInt64
    public let videoTrackNumber: UInt64
    public let codec: WebMVideoCodec
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let displayWidth: Int?
    public let displayHeight: Int?
    public let colorInfo: WebMColorInfo
    public let alphaMode: Bool
    public let hasAudioTrack: Bool
    public let codecPrivate: Data?
    public let cues: [WebMCuePoint]

    public init(
        docType: String,
        fileSizeBytes: UInt64,
        timecodeScaleNanoseconds: UInt64,
        durationSeconds: Double?,
        segmentDataOffset: UInt64,
        firstClusterOffset: UInt64,
        videoTrackNumber: UInt64,
        codec: WebMVideoCodec,
        pixelWidth: Int,
        pixelHeight: Int,
        displayWidth: Int?,
        displayHeight: Int?,
        colorInfo: WebMColorInfo,
        alphaMode: Bool,
        hasAudioTrack: Bool,
        codecPrivate: Data?,
        cues: [WebMCuePoint]
    ) {
        self.docType = docType
        self.fileSizeBytes = fileSizeBytes
        self.timecodeScaleNanoseconds = timecodeScaleNanoseconds
        self.durationSeconds = durationSeconds
        self.segmentDataOffset = segmentDataOffset
        self.firstClusterOffset = firstClusterOffset
        self.videoTrackNumber = videoTrackNumber
        self.codec = codec
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.displayWidth = displayWidth
        self.displayHeight = displayHeight
        self.colorInfo = colorInfo
        self.alphaMode = alphaMode
        self.hasAudioTrack = hasAudioTrack
        self.codecPrivate = codecPrivate
        self.cues = cues
    }

    /// Returns `(displayWidth, displayHeight)` when both are positive, else coded pixels.
    public var presentationAspectSize: CGSize {
        if let dw = displayWidth, let dh = displayHeight, dw > 0, dh > 0 {
            return CGSize(width: dw, height: dh)
        }
        return CGSize(width: pixelWidth, height: pixelHeight)
    }
}

/// Bounded encoded video frame packet extracted from a WebM Cluster (`022`, `data-model.md` §2.5).
public struct WebMVideoFramePacket: Codable, Equatable, Sendable {
    public let presentationTimeNanoseconds: UInt64
    public let durationNanoseconds: UInt64?
    public let isKeyframe: Bool
    public let payload: Data
    public let alphaPayload: Data?

    public init(
        presentationTimeNanoseconds: UInt64,
        durationNanoseconds: UInt64?,
        isKeyframe: Bool,
        payload: Data,
        alphaPayload: Data?
    ) {
        self.presentationTimeNanoseconds = presentationTimeNanoseconds
        self.durationNanoseconds = durationNanoseconds
        self.isKeyframe = isKeyframe
        self.payload = payload
        self.alphaPayload = alphaPayload
    }
}

/// Result of reading one WebM Cluster with compact binary XPC framing (`022`, `data-model.md` §2.6, `C1`).
/// Avoids Base64 JSON expansion on large clusters.
public struct WebMClusterPackets: Codable, Equatable, Sendable {
    private static let magic: [UInt8] = [0x57, 0x4D, 0x43, 0x31] // "WMC1"

    public let clusterOffset: UInt64
    public let nextClusterOffset: UInt64?
    public let packets: [WebMVideoFramePacket]
    public let isEndOfStream: Bool

    public init(
        clusterOffset: UInt64,
        nextClusterOffset: UInt64?,
        packets: [WebMVideoFramePacket],
        isEndOfStream: Bool
    ) {
        self.clusterOffset = clusterOffset
        self.nextClusterOffset = nextClusterOffset
        self.packets = packets
        self.isEndOfStream = isEndOfStream
    }

    public func encodeBinary() throws -> Data {
        var total = 4 + 8 + 1 + 8 + 1 + 4
        for p in packets {
            guard p.payload.count >= 1, p.payload.count <= WebMParserLimits.maxFrameBytes else {
                throw ViewerError.decodeFailed
            }
            if let a = p.alphaPayload, a.count > WebMParserLimits.maxFrameBytes {
                throw ViewerError.decodeFailed
            }
            total += 8 + 1 + 8 + 1 + 4 + p.payload.count + 4 + (p.alphaPayload?.count ?? 0)
            guard total <= WebMParserLimits.maxClusterBufferBytes + 1_048_576 else {
                throw ViewerError.decodeFailed
            }
        }
        var data = Data()
        data.reserveCapacity(total)
        data.append(contentsOf: Self.magic)
        Self.appendUInt64(clusterOffset, to: &data)
        data.append(nextClusterOffset != nil ? 1 : 0)
        Self.appendUInt64(nextClusterOffset ?? 0, to: &data)
        data.append(isEndOfStream ? 1 : 0)
        Self.appendUInt32(UInt32(packets.count), to: &data)
        for p in packets {
            Self.appendUInt64(p.presentationTimeNanoseconds, to: &data)
            data.append(p.durationNanoseconds != nil ? 1 : 0)
            Self.appendUInt64(p.durationNanoseconds ?? 0, to: &data)
            data.append(p.isKeyframe ? 1 : 0)
            Self.appendUInt32(UInt32(p.payload.count), to: &data)
            data.append(p.payload)
            if let a = p.alphaPayload {
                Self.appendUInt32(UInt32(a.count), to: &data)
                data.append(a)
            } else {
                Self.appendUInt32(0, to: &data)
            }
        }
        return data
    }

    public static func decodeBinary(_ data: Data) throws -> WebMClusterPackets {
        let maxTotal = WebMParserLimits.maxClusterBufferBytes + 1_048_576
        guard data.count >= 26, data.count <= maxTotal else {
            throw ViewerError.decodeFailed
        }
        let base = data.startIndex
        var cursor = base
        let end = data.endIndex
        guard data[base] == Self.magic[0],
              data[data.index(base, offsetBy: 1)] == Self.magic[1],
              data[data.index(base, offsetBy: 2)] == Self.magic[2],
              data[data.index(base, offsetBy: 3)] == Self.magic[3] else {
            throw ViewerError.decodeFailed
        }
        cursor = data.index(base, offsetBy: 4)
        let clusterOffset = try readUInt64(data, cursor: &cursor, end: end)
        let hasNext = try readUInt8(data, cursor: &cursor, end: end) != 0
        let nextRaw = try readUInt64(data, cursor: &cursor, end: end)
        let isEOF = try readUInt8(data, cursor: &cursor, end: end) != 0
        let count = Int(try readUInt32(data, cursor: &cursor, end: end))
        guard count >= 0, count <= WebMParserLimits.maxElementsPerCall else {
            throw ViewerError.decodeFailed
        }
        var packets: [WebMVideoFramePacket] = []
        packets.reserveCapacity(min(count, 256))
        for _ in 0..<count {
            let pts = try readUInt64(data, cursor: &cursor, end: end)
            let hasDur = try readUInt8(data, cursor: &cursor, end: end) != 0
            let durRaw = try readUInt64(data, cursor: &cursor, end: end)
            let isKey = try readUInt8(data, cursor: &cursor, end: end) != 0
            let payloadLen = Int(try readUInt32(data, cursor: &cursor, end: end))
            guard payloadLen >= 1, payloadLen <= WebMParserLimits.maxFrameBytes,
                  data.distance(from: cursor, to: end) >= payloadLen else {
                throw ViewerError.decodeFailed
            }
            let payloadEnd = data.index(cursor, offsetBy: payloadLen)
            let payload = Data(data[cursor..<payloadEnd])
            cursor = payloadEnd
            let alphaLen = Int(try readUInt32(data, cursor: &cursor, end: end))
            guard alphaLen >= 0, alphaLen <= WebMParserLimits.maxFrameBytes,
                  data.distance(from: cursor, to: end) >= alphaLen else {
                throw ViewerError.decodeFailed
            }
            let alphaEnd = data.index(cursor, offsetBy: alphaLen)
            let alpha: Data? = alphaLen > 0 ? Data(data[cursor..<alphaEnd]) : nil
            cursor = alphaEnd
            packets.append(WebMVideoFramePacket(
                presentationTimeNanoseconds: pts,
                durationNanoseconds: hasDur ? durRaw : nil,
                isKeyframe: isKey,
                payload: payload,
                alphaPayload: alpha
            ))
        }
        guard cursor == end else {
            throw ViewerError.decodeFailed
        }
        return WebMClusterPackets(
            clusterOffset: clusterOffset,
            nextClusterOffset: hasNext ? nextRaw : nil,
            packets: packets,
            isEndOfStream: isEOF
        )
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }

    private static func appendUInt64(_ value: UInt64, to data: inout Data) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }

    private static func readUInt8(_ data: Data, cursor: inout Data.Index, end: Data.Index) throws -> UInt8 {
        guard cursor < end else { throw ViewerError.decodeFailed }
        let v = data[cursor]
        cursor = data.index(after: cursor)
        return v
    }

    private static func readUInt32(_ data: Data, cursor: inout Data.Index, end: Data.Index) throws -> UInt32 {
        guard data.distance(from: cursor, to: end) >= 4 else { throw ViewerError.decodeFailed }
        let b0 = UInt32(data[cursor])
        let b1 = UInt32(data[data.index(cursor, offsetBy: 1)])
        let b2 = UInt32(data[data.index(cursor, offsetBy: 2)])
        let b3 = UInt32(data[data.index(cursor, offsetBy: 3)])
        cursor = data.index(cursor, offsetBy: 4)
        return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
    }

    private static func readUInt64(_ data: Data, cursor: inout Data.Index, end: Data.Index) throws -> UInt64 {
        guard data.distance(from: cursor, to: end) >= 8 else { throw ViewerError.decodeFailed }
        var v: UInt64 = 0
        for i in 0..<8 {
            v = (v << 8) | UInt64(data[data.index(cursor, offsetBy: i)])
        }
        cursor = data.index(cursor, offsetBy: 8)
        return v
    }
}

/// Hardware video decode capability snapshot for `.webm` codecs (`022`, `data-model.md` §2.7).
public struct WebMHardwareCapability: Equatable, Sendable {
    public let vp9HardwareSupported: Bool
    public let av1HardwareSupported: Bool

    public init(vp9HardwareSupported: Bool, av1HardwareSupported: Bool) {
        self.vp9HardwareSupported = vp9HardwareSupported
        self.av1HardwareSupported = av1HardwareSupported
    }

    public func supportsHardwareDecode(for codec: WebMVideoCodec) -> Bool {
        switch codec {
        case .vp9: return vp9HardwareSupported
        case .av1: return av1HardwareSupported
        case .vp8, .unknown: return false
        }
    }
}

/// UI-facing WebM playback failure taxonomy (`022`, `data-model.md` §2.9).
public enum WebMPlaybackFailure: Error, Equatable, Sendable {
    case unsupportedCodec(String)
    case invalidContainer
    case decodeFailed
    case spoofedOrScriptablePayload
    case symlinkRejected
    case fileReadFailed
    case sandboxAccessDenied
}

/// Explicit WebM playback session state (`022`, `data-model.md` §2.8).
public struct WebMPlaybackSessionState: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case idle
        case validating
        case readyPaused
        case playing
        case paused
        case ended
        case failed(WebMPlaybackFailure)
    }

    public var phase: Phase
    public var wantsPlay: Bool
    public var loopsAtEnd: Bool
    public var currentTimeSeconds: Double
    public var durationSeconds: Double?
    public var isSeekable: Bool
    public var hasAudioTrack: Bool
    public var isOverlayVisible: Bool
    public var showsNoCuesNotice: Bool
    public var generationID: UInt64

    public init(
        phase: Phase = .idle,
        wantsPlay: Bool = true,
        loopsAtEnd: Bool = true,
        currentTimeSeconds: Double = 0,
        durationSeconds: Double? = nil,
        isSeekable: Bool = false,
        hasAudioTrack: Bool = false,
        isOverlayVisible: Bool = false,
        showsNoCuesNotice: Bool = false,
        generationID: UInt64 = 0
    ) {
        self.phase = phase
        self.wantsPlay = wantsPlay
        self.loopsAtEnd = loopsAtEnd
        self.currentTimeSeconds = currentTimeSeconds
        self.durationSeconds = durationSeconds
        self.isSeekable = isSeekable
        self.hasAudioTrack = hasAudioTrack
        self.isOverlayVisible = isOverlayVisible
        self.showsNoCuesNotice = showsNoCuesNotice
        self.generationID = generationID
    }
}

/// Validates leading ISO BMFF / QuickTime `ftyp` magic bytes strictly for video containers (`V3`).
/// Rejects disguised scriptable payloads first and excludes image-only `ftyp` brands (`heic`/`avif`).
public enum VideoMagicByteSniffer {
    public static let sniffLength = 64

    public static let allowedVideoBrands: Set<String> = [
        "isom", "iso2", "iso6", "mp41", "mp42", "mmp4", "avc1",
        "qt  ",
        "M4V ", "M4VH", "M4VP",
        "3gp4", "3gp5",
    ]

    public static func detect(url: URL) throws -> VideoFormat {
        guard url.isFileURL else {
            throw ViewerError.unsupportedFormat
        }
        let handle = try OrdinaryFile.open(url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: sniffLength) ?? Data()
        return try detect(leadingBytes: data)
    }

    public static func detect(leadingBytes data: Data) throws -> VideoFormat {
        guard !data.isEmpty else {
            throw ViewerError.unsupportedFormat
        }
        let bytes = [UInt8](data)

        // Reject scriptable/document payloads first (fail closed).
        let textPrefix = String(bytes: bytes.prefix(64), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        if textPrefix.hasPrefix("<svg")
            || textPrefix.hasPrefix("<?xml")
            || textPrefix.hasPrefix("%pdf-")
            || textPrefix.hasPrefix("%!ps")
            || textPrefix.hasPrefix("<!doctype html")
            || textPrefix.hasPrefix("<html")
            || textPrefix.hasPrefix("push graphic-context")
            || textPrefix.contains("<svg")
        {
            throw ViewerError.spoofedOrScriptablePayload
        }

        // ISO BMFF / QuickTime: ....ftyp<brand>
        guard bytes.count >= 12,
              String(bytes: bytes[4..<8], encoding: .ascii) == "ftyp",
              let brand = String(bytes: bytes[8..<12], encoding: .ascii),
              allowedVideoBrands.contains(brand) else {
            throw ViewerError.unsupportedFormat
        }

        switch brand {
        case "qt  ":
            return .mov
        case "M4V ", "M4VH", "M4VP":
            return .m4v
        default:
            return .mp4
        }
    }
}
