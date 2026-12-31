import Foundation

/// Seek index helpers for WebM `CuePoint` lists (`022`, `C2`, `FR-003`).
public enum WebMCueIndex {
    /// Direct timeline scrub snaps to the nearest preceding `CuePoint` (`<= targetNs`).
    public static func directScrubTarget(for targetNs: UInt64, cues: [WebMCuePoint]) -> WebMCuePoint? {
        guard !cues.isEmpty else { return nil }
        var best: WebMCuePoint = cues[0]
        for cue in cues {
            if cue.timeNanoseconds <= targetNs {
                best = cue
            } else {
                break
            }
        }
        return best
    }

    /// Directional monotonic keyboard seek (`Shift+Left` / `Shift+Right`, ±5 s).
    /// Guarantees forward progress on `> 5 s` GOPs when `deltaNs > 0`.
    public static func directionalSeekTarget(
        currentNs: UInt64,
        deltaNs: Int64,
        durationNs: UInt64?,
        cues: [WebMCuePoint]
    ) -> WebMCuePoint? {
        guard !cues.isEmpty else { return nil }
        if deltaNs > 0 {
            let add = UInt64(deltaNs)
            let (rawTarget, overflow) = currentNs.addingReportingOverflow(add)
            let targetNs: UInt64
            if overflow {
                targetNs = durationNs ?? UInt64.max
            } else if let durationNs {
                targetNs = min(rawTarget, durationNs)
            } else {
                targetNs = rawTarget
            }
            if let candidate = directScrubTarget(for: targetNs, cues: cues),
               candidate.timeNanoseconds > currentNs {
                return candidate
            }
            if let next = cues.first(where: { $0.timeNanoseconds > currentNs }) {
                return next
            }
            return cues.last
        } else if deltaNs < 0 {
            let absDelta = deltaNs == Int64.min ? UInt64(Int64.max) + 1 : UInt64(-deltaNs)
            let targetNs = currentNs > absDelta ? currentNs - absDelta : 0
            if let candidate = directScrubTarget(for: targetNs, cues: cues),
               candidate.timeNanoseconds < currentNs {
                return candidate
            }
            if let prev = cues.last(where: { $0.timeNanoseconds < currentNs }) {
                return prev
            }
            return cues.first
        }
        return directScrubTarget(for: currentNs, cues: cues)
    }
}

/// Pure-Swift bounded streaming EBML/WebM container parser (`022`, `FR-005`–`FR-009`, `C2`).
/// Designed to run inside `DecoderService.xpc` with zero external dependencies and CWE-190 checked math.
public enum WebMContainerParser {
    // EBML / Matroska / WebM element IDs
    private static let idEBMLHeader: UInt32 = 0x1A45_DFA3
    private static let idDocType: UInt32 = 0x4282
    private static let idSegment: UInt32 = 0x1853_8067
    private static let idInfo: UInt32 = 0x1549_A966
    private static let idTimecodeScale: UInt32 = 0x2AD7B1
    private static let idDuration: UInt32 = 0x4489
    private static let idTracks: UInt32 = 0x1654_AE6B
    private static let idTrackEntry: UInt32 = 0xAE
    private static let idTrackNumber: UInt32 = 0xD7
    private static let idTrackType: UInt32 = 0x83
    private static let idFlagEnabled: UInt32 = 0xB9
    private static let idFlagDefault: UInt32 = 0x88
    private static let idDefaultDuration: UInt32 = 0x23E383
    private static let idCodecID: UInt32 = 0x86
    private static let idCodecPrivate: UInt32 = 0x63A2
    private static let idVideo: UInt32 = 0xE0
    private static let idPixelWidth: UInt32 = 0xB0
    private static let idPixelHeight: UInt32 = 0xBA
    private static let idDisplayWidth: UInt32 = 0x54B0
    private static let idDisplayHeight: UInt32 = 0x54BA
    private static let idAlphaMode: UInt32 = 0x53C0
    private static let idColour: UInt32 = 0x55B0
    private static let idMatrixCoefficients: UInt32 = 0x55B1
    private static let idBitsPerChannel: UInt32 = 0x55B2
    private static let idRange: UInt32 = 0x55B9
    private static let idTransferCharacteristics: UInt32 = 0x55BA
    private static let idPrimaries: UInt32 = 0x55BB
    private static let idContentEncodings: UInt32 = 0x6D80
    private static let idCues: UInt32 = 0x1C53_BB6B
    private static let idCuePoint: UInt32 = 0xBB
    private static let idCueTime: UInt32 = 0xB3
    private static let idCueTrackPositions: UInt32 = 0xB7
    private static let idCueTrack: UInt32 = 0xF7
    private static let idCueClusterPosition: UInt32 = 0xF1
    public static let idCluster: UInt32 = 0x1F43_B675
    private static let idClusterTimestamp: UInt32 = 0xE7
    private static let idSimpleBlock: UInt32 = 0xA3
    private static let idBlockGroup: UInt32 = 0xA0
    private static let idBlock: UInt32 = 0xA1
    private static let idBlockAdditions: UInt32 = 0x75A1
    private static let idBlockMore: UInt32 = 0xA6
    private static let idBlockAddID: UInt32 = 0xEE
    private static let idBlockAdditional: UInt32 = 0xA5
    private static let idBlockDuration: UInt32 = 0x9B
    private static let idReferenceBlock: UInt32 = 0xFB

    private static let unknownSizeSentinel = UInt64.max

    /// Validates leading bytes for scriptable/document spoofing (fail closed before EBML parsing).
    public static func rejectScriptablePrefix(_ data: Data) throws {
        guard !data.isEmpty else {
            throw ViewerError.unsupportedFormat
        }
        let prefix = String(bytes: data.prefix(64), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        if prefix.hasPrefix("<svg")
            || prefix.hasPrefix("<?xml")
            || prefix.hasPrefix("%pdf-")
            || prefix.hasPrefix("%!ps")
            || prefix.hasPrefix("<!doctype html")
            || prefix.hasPrefix("<html")
            || prefix.hasPrefix("push graphic-context")
            || prefix.contains("<svg") {
            throw ViewerError.spoofedOrScriptablePayload
        }
    }

    public static func inspect(
        data: Data,
        maxFileSizeBytes: UInt64 = WebMParserLimits.maxFileSizeBytes,
        maxElements: Int = WebMParserLimits.maxElementsPerCall
    ) throws -> WebMContainerMetadata {
        let temp = _MemoryReader(data: data)
        return try inspect(
            reader: temp,
            fileSizeBytes: UInt64(data.count),
            maxFileSizeBytes: maxFileSizeBytes,
            maxElements: maxElements
        )
    }

    public static func inspect(
        fileHandle: FileHandle,
        maxFileSizeBytes: UInt64 = WebMParserLimits.maxFileSizeBytes,
        maxElements: Int = WebMParserLimits.maxElementsPerCall
    ) throws -> WebMContainerMetadata {
        let size = try fileHandle.seekToEnd()
        try fileHandle.seek(toOffset: 0)
        let reader = _FileHandleReader(handle: fileHandle, fileSize: size)
        return try inspect(
            reader: reader,
            fileSizeBytes: size,
            maxFileSizeBytes: maxFileSizeBytes,
            maxElements: maxElements
        )
    }

    public static func readClusterPackets(
        data: Data,
        clusterOffset: UInt64,
        videoTrackNumber: UInt64,
        alphaMode: Bool,
        timecodeScaleNanoseconds: UInt64,
        maxClusterBytes: Int = WebMParserLimits.maxClusterBufferBytes,
        maxFrameBytes: Int = WebMParserLimits.maxFrameBytes,
        maxElements: Int = WebMParserLimits.maxElementsPerCall
    ) throws -> WebMClusterPackets {
        let reader = _MemoryReader(data: data)
        return try readClusterPackets(
            reader: reader,
            fileSizeBytes: UInt64(data.count),
            clusterOffset: clusterOffset,
            videoTrackNumber: videoTrackNumber,
            alphaMode: alphaMode,
            timecodeScaleNanoseconds: timecodeScaleNanoseconds,
            maxClusterBytes: maxClusterBytes,
            maxFrameBytes: maxFrameBytes,
            maxElements: maxElements
        )
    }

    public static func readClusterPackets(
        fileHandle: FileHandle,
        clusterOffset: UInt64,
        videoTrackNumber: UInt64,
        alphaMode: Bool,
        timecodeScaleNanoseconds: UInt64,
        maxClusterBytes: Int = WebMParserLimits.maxClusterBufferBytes,
        maxFrameBytes: Int = WebMParserLimits.maxFrameBytes,
        maxElements: Int = WebMParserLimits.maxElementsPerCall
    ) throws -> WebMClusterPackets {
        let size = try fileHandle.seekToEnd()
        let reader = _FileHandleReader(handle: fileHandle, fileSize: size)
        return try readClusterPackets(
            reader: reader,
            fileSizeBytes: size,
            clusterOffset: clusterOffset,
            videoTrackNumber: videoTrackNumber,
            alphaMode: alphaMode,
            timecodeScaleNanoseconds: timecodeScaleNanoseconds,
            maxClusterBytes: maxClusterBytes,
            maxFrameBytes: maxFrameBytes,
            maxElements: maxElements
        )
    }

    // MARK: - Internal Inspect

    private struct _RawTrack {
        var trackNumber: UInt64 = 0
        var trackType: UInt64 = 0
        var flagEnabled: UInt64 = 1
        var flagDefault: UInt64 = 1
        var codecID: String = ""
        var codecPrivate: Data?
        var pixelWidth: Int = 0
        var pixelHeight: Int = 0
        var displayWidth: Int?
        var displayHeight: Int?
        var alphaMode: Bool = false
        var primaries: UInt64?
        var transferCharacteristics: UInt64?
        var matrixCoefficients: UInt64?
        var range: UInt64?
        var bitsPerChannel: UInt64?
        var hasContentEncodings: Bool = false
    }

    private final class _Counter {
        var count: Int = 0
        let limit: Int
        init(limit: Int) { self.limit = limit }
        func step() throws {
            count += 1
            if count > limit {
                throw ViewerError.decodeFailed
            }
        }
    }

    private static func inspect(
        reader: _ByteReader,
        fileSizeBytes: UInt64,
        maxFileSizeBytes: UInt64,
        maxElements: Int
    ) throws -> WebMContainerMetadata {
        let clampedMaxFile = min(maxFileSizeBytes, WebMParserLimits.maxFileSizeBytes)
        let clampedMaxElems = min(max(1, maxElements), WebMParserLimits.maxElementsPerCall)
        guard fileSizeBytes <= clampedMaxFile else {
            throw ViewerError.fileTooLarge
        }
        guard fileSizeBytes >= 4 else {
            throw ViewerError.unsupportedFormat
        }
        let sniff = try reader.read(at: 0, count: min(64, Int(fileSizeBytes)))
        try rejectScriptablePrefix(sniff)

        let counter = _Counter(limit: clampedMaxElems)
        var cursor: UInt64 = 0

        // 1. EBML Header
        let headerElem = try readElementHeader(reader: reader, at: cursor, end: fileSizeBytes, counter: counter)
        guard headerElem.id == idEBMLHeader,
              headerElem.size != unknownSizeSentinel,
              headerElem.dataEnd <= fileSizeBytes else {
            throw ViewerError.unsupportedFormat
        }
        var docType: String?
        try walkChildren(reader: reader, start: headerElem.dataStart, end: headerElem.dataEnd, depth: 1, counter: counter) { id, start, size, depth in
            guard depth <= WebMParserLimits.maxNestingDepth else { throw ViewerError.decodeFailed }
            if id == idDocType {
                guard size <= 64 else { throw ViewerError.unsupportedFormat }
                let bytes = try reader.read(at: start, count: Int(size))
                docType = String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))
            }
        }
        guard docType == "webm" else {
            throw ViewerError.unsupportedFormat
        }
        cursor = headerElem.dataEnd

        // 2. Segment
        guard cursor < fileSizeBytes else { throw ViewerError.unsupportedFormat }
        let segElem = try readElementHeader(reader: reader, at: cursor, end: fileSizeBytes, counter: counter)
        guard segElem.id == idSegment else {
            throw ViewerError.unsupportedFormat
        }
        let segmentDataOffset = segElem.dataStart
        let segmentEnd = segElem.size == unknownSizeSentinel ? fileSizeBytes : min(fileSizeBytes, segElem.dataEnd)

        var timecodeScale: UInt64 = 1_000_000
        var rawDuration: Double?
        var tracks: [_RawTrack] = []
        var hasAudioTrack = false
        var rawCues: [(time: UInt64, relPos: UInt64, track: UInt64?)] = []
        var firstClusterOffset: UInt64?

        // Scan top-level Segment elements; stop scanning Clusters once the first Cluster offset is known.
        var pos = segmentDataOffset
        while pos < segmentEnd {
            let elem = try readElementHeader(reader: reader, at: pos, end: segmentEnd, counter: counter)
            if elem.id == idCluster {
                guard elem.size != unknownSizeSentinel else {
                    throw ViewerError.decodeFailed
                }
                if firstClusterOffset == nil {
                    firstClusterOffset = pos
                }
                pos = elem.dataEnd
                continue
            }
            guard elem.size != unknownSizeSentinel, elem.dataEnd <= segmentEnd else {
                throw ViewerError.decodeFailed
            }
            switch elem.id {
            case idInfo:
                try parseInfo(reader: reader, start: elem.dataStart, end: elem.dataEnd, depth: 2, counter: counter, timecodeScale: &timecodeScale, duration: &rawDuration)
            case idTracks:
                try parseTracks(reader: reader, start: elem.dataStart, end: elem.dataEnd, depth: 2, counter: counter, tracks: &tracks, hasAudioTrack: &hasAudioTrack)
            case idCues:
                try parseCues(reader: reader, start: elem.dataStart, end: elem.dataEnd, depth: 2, counter: counter, rawCues: &rawCues)
            default:
                break
            }
            pos = elem.dataEnd
        }

        guard timecodeScale > 0 else {
            throw ViewerError.decodeFailed
        }
        guard let clusterOffset = firstClusterOffset else {
            throw ViewerError.decodeFailed
        }

        // Track selection: first enabled video track with FlagDefault == 1, else first enabled video track.
        let enabledVideos = tracks.filter { $0.trackType == 1 && $0.flagEnabled != 0 }
        guard let selected = enabledVideos.first(where: { $0.flagDefault == 1 }) ?? enabledVideos.first else {
            throw ViewerError.unsupportedFormat
        }
        guard !selected.hasContentEncodings else {
            throw ViewerError.unsupportedFormat
        }
        guard selected.trackNumber > 0 else {
            throw ViewerError.decodeFailed
        }
        guard selected.pixelWidth > 0, selected.pixelWidth <= WebMParserLimits.maxWidth,
              selected.pixelHeight > 0, selected.pixelHeight <= WebMParserLimits.maxHeight else {
            throw ViewerError.pixelLimitExceeded
        }

        let durationSeconds: Double?
        if let rawDuration {
            guard rawDuration.isFinite, rawDuration >= 0 else { throw ViewerError.decodeFailed }
            let scaled = (rawDuration * Double(timecodeScale)) / 1_000_000_000.0
            guard scaled.isFinite, scaled >= 0 else { throw ViewerError.decodeFailed }
            durationSeconds = scaled
        } else {
            durationSeconds = nil
        }

        // Convert & validate Cues with checked arithmetic (CWE-190).
        var cues: [WebMCuePoint] = []
        cues.reserveCapacity(min(rawCues.count, 1024))
        for raw in rawCues {
            if let track = raw.track, track != selected.trackNumber { continue }
            let (timeNs, tOverflow) = raw.time.multipliedReportingOverflow(by: timecodeScale)
            guard !tOverflow else { throw ViewerError.arithmeticOverflow }
            let (absOffset, oOverflow) = segmentDataOffset.addingReportingOverflow(raw.relPos)
            guard !oOverflow, absOffset < fileSizeBytes else { throw ViewerError.decodeFailed }
            cues.append(WebMCuePoint(timeNanoseconds: timeNs, clusterFileOffset: absOffset))
            if cues.count > WebMParserLimits.maxCuePoints {
                throw ViewerError.decodeFailed
            }
        }
        cues.sort { $0.timeNanoseconds < $1.timeNanoseconds }
        var dedupedCues: [WebMCuePoint] = []
        dedupedCues.reserveCapacity(cues.count)
        for cue in cues {
            if dedupedCues.last?.timeNanoseconds != cue.timeNanoseconds {
                dedupedCues.append(cue)
            }
        }

        let colorInfo = WebMColorInfo(
            primaries: selected.primaries,
            transferCharacteristics: selected.transferCharacteristics,
            matrixCoefficients: selected.matrixCoefficients,
            range: selected.range,
            bitsPerChannel: selected.bitsPerChannel
        )

        return WebMContainerMetadata(
            docType: "webm",
            fileSizeBytes: fileSizeBytes,
            timecodeScaleNanoseconds: timecodeScale,
            durationSeconds: durationSeconds,
            segmentDataOffset: segmentDataOffset,
            firstClusterOffset: clusterOffset,
            videoTrackNumber: selected.trackNumber,
            codec: WebMVideoCodec(codecID: selected.codecID),
            pixelWidth: selected.pixelWidth,
            pixelHeight: selected.pixelHeight,
            displayWidth: (selected.displayWidth ?? 0) > 0 ? selected.displayWidth : nil,
            displayHeight: (selected.displayHeight ?? 0) > 0 ? selected.displayHeight : nil,
            colorInfo: colorInfo,
            alphaMode: selected.alphaMode,
            hasAudioTrack: hasAudioTrack,
            codecPrivate: selected.codecPrivate,
            cues: dedupedCues
        )
    }

    private static func parseInfo(
        reader: _ByteReader,
        start: UInt64,
        end: UInt64,
        depth: Int,
        counter: _Counter,
        timecodeScale: inout UInt64,
        duration: inout Double?
    ) throws {
        try walkChildren(reader: reader, start: start, end: end, depth: depth, counter: counter) { id, s, sz, d in
            guard d <= WebMParserLimits.maxNestingDepth else { throw ViewerError.decodeFailed }
            if id == idTimecodeScale {
                let bytes = try reader.read(at: s, count: Int(sz))
                timecodeScale = try readUnsignedInt(bytes)
            } else if id == idDuration {
                let bytes = try reader.read(at: s, count: Int(sz))
                duration = try readFloat(bytes)
            }
        }
    }

    private static func parseTracks(
        reader: _ByteReader,
        start: UInt64,
        end: UInt64,
        depth: Int,
        counter: _Counter,
        tracks: inout [_RawTrack],
        hasAudioTrack: inout Bool
    ) throws {
        try walkChildren(reader: reader, start: start, end: end, depth: depth, counter: counter) { id, s, sz, d in
            guard d <= WebMParserLimits.maxNestingDepth else { throw ViewerError.decodeFailed }
            guard id == idTrackEntry else { return }
            var track = _RawTrack()
            try walkChildren(reader: reader, start: s, end: s + sz, depth: d + 1, counter: counter) { tid, ts, tsz, td in
                guard td <= WebMParserLimits.maxNestingDepth else { throw ViewerError.decodeFailed }
                switch tid {
                case idTrackNumber:
                    track.trackNumber = try readUnsignedInt(reader.read(at: ts, count: Int(tsz)))
                case idTrackType:
                    track.trackType = try readUnsignedInt(reader.read(at: ts, count: Int(tsz)))
                case idFlagEnabled:
                    track.flagEnabled = try readUnsignedInt(reader.read(at: ts, count: Int(tsz)))
                case idFlagDefault:
                    track.flagDefault = try readUnsignedInt(reader.read(at: ts, count: Int(tsz)))
                case idCodecID:
                    guard tsz <= 128 else { throw ViewerError.decodeFailed }
                    track.codecID = String(bytes: try reader.read(at: ts, count: Int(tsz)), encoding: .ascii) ?? ""
                case idCodecPrivate:
                    guard tsz <= UInt64(WebMParserLimits.maxCodecPrivateBytes) else { throw ViewerError.decodeFailed }
                    track.codecPrivate = try reader.read(at: ts, count: Int(tsz))
                case idContentEncodings:
                    track.hasContentEncodings = true
                case idVideo:
                    try parseVideo(reader: reader, start: ts, end: ts + tsz, depth: td + 1, counter: counter, track: &track)
                default:
                    break
                }
            }
            if track.trackType == 2 {
                hasAudioTrack = true
            }
            tracks.append(track)
        }
    }

    private static func parseVideo(
        reader: _ByteReader,
        start: UInt64,
        end: UInt64,
        depth: Int,
        counter: _Counter,
        track: inout _RawTrack
    ) throws {
        try walkChildren(reader: reader, start: start, end: end, depth: depth, counter: counter) { id, s, sz, d in
            guard d <= WebMParserLimits.maxNestingDepth else { throw ViewerError.decodeFailed }
            switch id {
            case idPixelWidth:
                let v = try readUnsignedInt(reader.read(at: s, count: Int(sz)))
                track.pixelWidth = Int(clamping: v)
            case idPixelHeight:
                let v = try readUnsignedInt(reader.read(at: s, count: Int(sz)))
                track.pixelHeight = Int(clamping: v)
            case idDisplayWidth:
                let v = try readUnsignedInt(reader.read(at: s, count: Int(sz)))
                track.displayWidth = v > 0 && v <= UInt64(Int.max) ? Int(v) : nil
            case idDisplayHeight:
                let v = try readUnsignedInt(reader.read(at: s, count: Int(sz)))
                track.displayHeight = v > 0 && v <= UInt64(Int.max) ? Int(v) : nil
            case idAlphaMode:
                let v = try readUnsignedInt(reader.read(at: s, count: Int(sz)))
                track.alphaMode = (v == 1)
            case idColour:
                try walkChildren(reader: reader, start: s, end: s + sz, depth: d + 1, counter: counter) { cid, cs, csz, cd in
                    guard cd <= WebMParserLimits.maxNestingDepth else { throw ViewerError.decodeFailed }
                    switch cid {
                    case idPrimaries:
                        track.primaries = try readUnsignedInt(reader.read(at: cs, count: Int(csz)))
                    case idTransferCharacteristics:
                        track.transferCharacteristics = try readUnsignedInt(reader.read(at: cs, count: Int(csz)))
                    case idMatrixCoefficients:
                        track.matrixCoefficients = try readUnsignedInt(reader.read(at: cs, count: Int(csz)))
                    case idBitsPerChannel:
                        let bits = try readUnsignedInt(reader.read(at: cs, count: Int(csz)))
                        track.bitsPerChannel = (8...12).contains(bits) ? bits : nil
                    case idRange:
                        track.range = try readUnsignedInt(reader.read(at: cs, count: Int(csz)))
                    default:
                        break
                    }
                }
            default:
                break
            }
        }
    }

    private static func parseCues(
        reader: _ByteReader,
        start: UInt64,
        end: UInt64,
        depth: Int,
        counter: _Counter,
        rawCues: inout [(time: UInt64, relPos: UInt64, track: UInt64?)]
    ) throws {
        try walkChildren(reader: reader, start: start, end: end, depth: depth, counter: counter) { id, s, sz, d in
            guard d <= WebMParserLimits.maxNestingDepth else { throw ViewerError.decodeFailed }
            guard id == idCuePoint else { return }
            var cueTime: UInt64?
            var relPos: UInt64?
            var trackNum: UInt64?
            try walkChildren(reader: reader, start: s, end: s + sz, depth: d + 1, counter: counter) { cid, cs, csz, cd in
                guard cd <= WebMParserLimits.maxNestingDepth else { throw ViewerError.decodeFailed }
                if cid == idCueTime {
                    cueTime = try readUnsignedInt(reader.read(at: cs, count: Int(csz)))
                } else if cid == idCueTrackPositions {
                    try walkChildren(reader: reader, start: cs, end: cs + csz, depth: cd + 1, counter: counter) { pid, ps, psz, pd in
                        guard pd <= WebMParserLimits.maxNestingDepth else { throw ViewerError.decodeFailed }
                        if pid == idCueTrack {
                            trackNum = try readUnsignedInt(reader.read(at: ps, count: Int(psz)))
                        } else if pid == idCueClusterPosition {
                            relPos = try readUnsignedInt(reader.read(at: ps, count: Int(psz)))
                        }
                    }
                }
            }
            if let cueTime, let relPos {
                rawCues.append((time: cueTime, relPos: relPos, track: trackNum))
                if rawCues.count > WebMParserLimits.maxCuePoints {
                    throw ViewerError.decodeFailed
                }
            }
        }
    }

    // MARK: - Internal Cluster Reading

    private static func readClusterPackets(
        reader: _ByteReader,
        fileSizeBytes: UInt64,
        clusterOffset: UInt64,
        videoTrackNumber: UInt64,
        alphaMode: Bool,
        timecodeScaleNanoseconds: UInt64,
        maxClusterBytes: Int,
        maxFrameBytes: Int,
        maxElements: Int
    ) throws -> WebMClusterPackets {
        let clampedCluster = min(max(1, maxClusterBytes), WebMParserLimits.maxClusterBufferBytes)
        let clampedFrame = min(max(1, maxFrameBytes), WebMParserLimits.maxFrameBytes)
        let clampedElems = min(max(1, maxElements), WebMParserLimits.maxElementsPerCall)
        guard timecodeScaleNanoseconds > 0 else {
            throw ViewerError.decodeFailed
        }
        guard clusterOffset < fileSizeBytes else {
            throw ViewerError.decodeFailed
        }

        let counter = _Counter(limit: clampedElems)
        let header = try readElementHeader(reader: reader, at: clusterOffset, end: fileSizeBytes, counter: counter)
        guard header.id == idCluster else {
            throw ViewerError.decodeFailed
        }
        guard header.size != unknownSizeSentinel else {
            throw ViewerError.decodeFailed
        }
        guard header.size <= UInt64(clampedCluster), header.dataEnd <= fileSizeBytes else {
            throw ViewerError.decodeFailed
        }

        let clusterData = try reader.read(at: header.dataStart, count: Int(header.size))
        let mem = _MemoryReader(data: clusterData)

        var clusterTimestamp: UInt64 = 0
        var packets: [WebMVideoFramePacket] = []
        var lastPTS: UInt64?

        try walkChildren(reader: mem, start: 0, end: UInt64(clusterData.count), depth: 1, counter: counter) { id, s, sz, d in
            guard d <= WebMParserLimits.maxNestingDepth else { throw ViewerError.decodeFailed }
            switch id {
            case idClusterTimestamp:
                clusterTimestamp = try readUnsignedInt(mem.read(at: s, count: Int(sz)))
            case idSimpleBlock:
                let blockBytes = try mem.read(at: s, count: Int(sz))
                let extracted = try parseBlock(
                    blockBytes,
                    videoTrackNumber: videoTrackNumber,
                    clusterTimestamp: clusterTimestamp,
                    timecodeScale: timecodeScaleNanoseconds,
                    isSimpleBlock: true,
                    hasReferenceBlock: false,
                    alphaMode: false,
                    alphaPayload: nil,
                    blockAddID: 1,
                    durationNs: nil,
                    maxFrameBytes: clampedFrame
                )
                for p in extracted {
                    if let prev = lastPTS, p.presentationTimeNanoseconds < prev {
                        throw ViewerError.decodeFailed
                    }
                    lastPTS = p.presentationTimeNanoseconds
                    packets.append(p)
                }
            case idBlockGroup:
                var blockBytes: Data?
                var alphaBytes: Data?
                var blockAddID: UInt64 = 1
                var blockDur: UInt64?
                var hasReferenceBlock = false
                try walkChildren(reader: mem, start: s, end: s + sz, depth: d + 1, counter: counter) { gid, gs, gsz, gd in
                    guard gd <= WebMParserLimits.maxNestingDepth else { throw ViewerError.decodeFailed }
                    switch gid {
                    case idBlock:
                        blockBytes = try mem.read(at: gs, count: Int(gsz))
                    case idReferenceBlock:
                        hasReferenceBlock = true
                    case idBlockDuration:
                        let ticks = try readUnsignedInt(mem.read(at: gs, count: Int(gsz)))
                        let (ns, ov) = ticks.multipliedReportingOverflow(by: timecodeScaleNanoseconds)
                        guard !ov else { throw ViewerError.arithmeticOverflow }
                        blockDur = ns
                    case idBlockAdditions:
                        try walkChildren(reader: mem, start: gs, end: gs + gsz, depth: gd + 1, counter: counter) { aid, asStart, asz, ad in
                            guard ad <= WebMParserLimits.maxNestingDepth else { throw ViewerError.decodeFailed }
                            guard aid == idBlockMore else { return }
                            var moreID: UInt64 = 1
                            var moreData: Data?
                            try walkChildren(reader: mem, start: asStart, end: asStart + asz, depth: ad + 1, counter: counter) { mid, ms, msz, md in
                                guard md <= WebMParserLimits.maxNestingDepth else { throw ViewerError.decodeFailed }
                                if mid == idBlockAddID {
                                    moreID = try readUnsignedInt(mem.read(at: ms, count: Int(msz)))
                                } else if mid == idBlockAdditional {
                                    guard msz <= UInt64(clampedFrame) else { throw ViewerError.decodeFailed }
                                    moreData = try mem.read(at: ms, count: Int(msz))
                                }
                            }
                            if moreID == 1 {
                                blockAddID = moreID
                                alphaBytes = moreData
                            }
                        }
                    default:
                        break
                    }
                }
                guard let blockBytes else { return }
                let extracted = try parseBlock(
                    blockBytes,
                    videoTrackNumber: videoTrackNumber,
                    clusterTimestamp: clusterTimestamp,
                    timecodeScale: timecodeScaleNanoseconds,
                    isSimpleBlock: false,
                    hasReferenceBlock: hasReferenceBlock,
                    alphaMode: alphaMode,
                    alphaPayload: alphaBytes,
                    blockAddID: blockAddID,
                    durationNs: blockDur,
                    maxFrameBytes: clampedFrame
                )
                for p in extracted {
                    if let prev = lastPTS, p.presentationTimeNanoseconds < prev {
                        throw ViewerError.decodeFailed
                    }
                    lastPTS = p.presentationTimeNanoseconds
                    packets.append(p)
                }
            default:
                break
            }
        }

        // Check whether another Cluster immediately follows.
        var nextOffset: UInt64?
        var isEOF = header.dataEnd >= fileSizeBytes
        if !isEOF {
            let peekPos = header.dataEnd
            if let nextHeader = try? readElementHeader(reader: reader, at: peekPos, end: fileSizeBytes, counter: counter),
               nextHeader.id == idCluster {
                nextOffset = peekPos
            } else {
                isEOF = true
            }
        }

        return WebMClusterPackets(
            clusterOffset: clusterOffset,
            nextClusterOffset: nextOffset,
            packets: packets,
            isEndOfStream: isEOF
        )
    }

    private static func parseBlock(
        _ data: Data,
        videoTrackNumber: UInt64,
        clusterTimestamp: UInt64,
        timecodeScale: UInt64,
        isSimpleBlock: Bool,
        hasReferenceBlock: Bool,
        alphaMode: Bool,
        alphaPayload: Data?,
        blockAddID: UInt64,
        durationNs: UInt64?,
        maxFrameBytes: Int
    ) throws -> [WebMVideoFramePacket] {
        let bytes = [UInt8](data)
        guard !bytes.isEmpty else { throw ViewerError.decodeFailed }
        let (trackNum, trackLen) = try readVintValue(bytes, at: 0)
        guard trackNum == videoTrackNumber else { return [] }
        let resolvedAlpha: Data?
        if alphaMode && !isSimpleBlock {
            guard blockAddID == 1, let alphaPayload, !alphaPayload.isEmpty else {
                throw ViewerError.decodeFailed
            }
            resolvedAlpha = alphaPayload
        } else {
            resolvedAlpha = nil
        }
        let headerEnd = trackLen + 3
        guard headerEnd <= bytes.count else { throw ViewerError.decodeFailed }
        let relRaw = (UInt16(bytes[trackLen]) << 8) | UInt16(bytes[trackLen + 1])
        let relTimestamp = Int16(bitPattern: relRaw)
        let flags = bytes[trackLen + 2]
        let isKeyframe = isSimpleBlock ? ((flags & 0x80) != 0) : !hasReferenceBlock
        let lacing = (flags >> 1) & 0x03

        // Checked signed-offset timestamp math (CWE-190).
        let signedBase = Int64(bitPattern: clusterTimestamp)
        guard clusterTimestamp <= UInt64(Int64.max) else { throw ViewerError.arithmeticOverflow }
        let (combinedTicks, addOv) = signedBase.addingReportingOverflow(Int64(relTimestamp))
        guard !addOv, combinedTicks >= 0 else { throw ViewerError.arithmeticOverflow }
        let (ptsNs, mulOv) = UInt64(combinedTicks).multipliedReportingOverflow(by: timecodeScale)
        guard !mulOv else { throw ViewerError.arithmeticOverflow }

        let bodyStart = headerEnd
        if lacing == 0 {
            let payloadLen = bytes.count - bodyStart
            guard payloadLen >= 1, payloadLen <= maxFrameBytes else { throw ViewerError.decodeFailed }
            let payload = Data(bytes[bodyStart..<bytes.count])
            return [WebMVideoFramePacket(
                presentationTimeNanoseconds: ptsNs,
                durationNanoseconds: durationNs,
                isKeyframe: isKeyframe,
                payload: payload,
                alphaPayload: resolvedAlpha
            )]
        }

        // Laced frames (1 = Xiph, 2 = fixed-size, 3 = EBML).
        guard bodyStart < bytes.count else { throw ViewerError.decodeFailed }
        let frameCount = Int(bytes[bodyStart]) + 1
        guard frameCount > 0, frameCount <= 256 else { throw ViewerError.decodeFailed }
        var p = bodyStart + 1
        var sizes: [Int] = []
        sizes.reserveCapacity(frameCount)

        if lacing == 1 {
            // Xiph lacing
            var sum = 0
            for _ in 0..<(frameCount - 1) {
                var size = 0
                var b: UInt8 = 255
                while b == 255 {
                    guard p < bytes.count else { throw ViewerError.decodeFailed }
                    b = bytes[p]; p += 1
                    size += Int(b)
                    guard size <= maxFrameBytes else { throw ViewerError.decodeFailed }
                }
                guard size >= 1, sum <= bytes.count - p - size else { throw ViewerError.decodeFailed }
                sizes.append(size)
                sum += size
            }
            let last = bytes.count - p - sum
            guard last >= 1, last <= maxFrameBytes else { throw ViewerError.decodeFailed }
            sizes.append(last)
        } else if lacing == 2 {
            // Fixed-size lacing
            let remaining = bytes.count - p
            guard remaining > 0, remaining % frameCount == 0 else { throw ViewerError.decodeFailed }
            let each = remaining / frameCount
            guard each >= 1, each <= maxFrameBytes else { throw ViewerError.decodeFailed }
            sizes = Array(repeating: each, count: frameCount)
        } else {
            // EBML lacing
            let (first, firstLen) = try readVintValue(bytes, at: p)
            p += firstLen
            guard first >= 1, first <= UInt64(maxFrameBytes), Int(first) <= bytes.count - p else {
                throw ViewerError.decodeFailed
            }
            var current = Int64(first)
            var sum = Int(first)
            sizes.append(Int(first))
            for _ in 1..<(frameCount - 1) {
                let (rawDelta, dLen) = try readVintValue(bytes, at: p)
                p += dLen
                let bias = Int64((UInt64(1) << (7 * dLen - 1)) - 1)
                current += Int64(rawDelta) - bias
                guard current >= 1, current <= Int64(maxFrameBytes), sum <= bytes.count - p - Int(current) else {
                    throw ViewerError.decodeFailed
                }
                sizes.append(Int(current))
                sum += Int(current)
            }
            let last = bytes.count - p - sum
            guard last >= 1, last <= maxFrameBytes else { throw ViewerError.decodeFailed }
            sizes.append(last)
        }

        var result: [WebMVideoFramePacket] = []
        result.reserveCapacity(frameCount)
        for (idx, size) in sizes.enumerated() {
            guard p <= bytes.count, size <= bytes.count - p else { throw ViewerError.decodeFailed }
            let payload = Data(bytes[p..<(p + size)])
            p += size
            result.append(WebMVideoFramePacket(
                presentationTimeNanoseconds: ptsNs,
                durationNanoseconds: durationNs,
                isKeyframe: idx == 0 ? isKeyframe : false,
                payload: payload,
                alphaPayload: idx == 0 ? resolvedAlpha : nil
            ))
        }
        return result
    }

    // MARK: - EBML Primitives

    private struct _ElementHeader {
        let id: UInt32
        let size: UInt64
        let dataStart: UInt64
        let dataEnd: UInt64
    }

    private static func walkChildren(
        reader: _ByteReader,
        start: UInt64,
        end: UInt64,
        depth: Int,
        counter: _Counter,
        body: (UInt32, UInt64, UInt64, Int) throws -> Void
    ) throws {
        guard depth <= WebMParserLimits.maxNestingDepth else {
            throw ViewerError.decodeFailed
        }
        var p = start
        while p < end {
            let elem = try readElementHeader(reader: reader, at: p, end: end, counter: counter)
            guard elem.size != unknownSizeSentinel, elem.dataEnd <= end else {
                throw ViewerError.decodeFailed
            }
            try body(elem.id, elem.dataStart, elem.size, depth)
            p = elem.dataEnd
        }
    }

    private static func readElementHeader(
        reader: _ByteReader,
        at offset: UInt64,
        end: UInt64,
        counter: _Counter
    ) throws -> _ElementHeader {
        try counter.step()
        guard offset < end else { throw ViewerError.decodeFailed }
        let peekLen = Int(min(16, end - offset))
        let buf = [UInt8](try reader.read(at: offset, count: peekLen))
        let (id, idLen) = try readElementID(buf, at: 0)
        guard idLen < buf.count else { throw ViewerError.decodeFailed }
        let (size, sizeLen, isUnknown) = try readVintSize(buf, at: idLen)
        let dataStart = offset + UInt64(idLen + sizeLen)
        if isUnknown {
            return _ElementHeader(id: id, size: unknownSizeSentinel, dataStart: dataStart, dataEnd: end)
        }
        let (dataEnd, overflow) = dataStart.addingReportingOverflow(size)
        guard !overflow else { throw ViewerError.arithmeticOverflow }
        return _ElementHeader(id: id, size: size, dataStart: dataStart, dataEnd: dataEnd)
    }

    private static func readElementID(_ bytes: [UInt8], at offset: Int) throws -> (UInt32, Int) {
        guard offset < bytes.count else { throw ViewerError.decodeFailed }
        let first = bytes[offset]
        guard first != 0 else { throw ViewerError.decodeFailed }
        var len = 1
        var mask: UInt8 = 0x80
        while len <= 4 && (first & mask) == 0 {
            len += 1
            mask >>= 1
        }
        guard len <= 4, offset + len <= bytes.count else { throw ViewerError.decodeFailed }
        var id: UInt32 = 0
        for i in 0..<len {
            id = (id << 8) | UInt32(bytes[offset + i])
        }
        return (id, len)
    }

    private static func readVintValue(_ bytes: [UInt8], at offset: Int) throws -> (UInt64, Int) {
        let (val, len, _) = try readVintSize(bytes, at: offset)
        return (val, len)
    }

    private static func readVintSize(_ bytes: [UInt8], at offset: Int) throws -> (UInt64, Int, Bool) {
        guard offset < bytes.count else { throw ViewerError.decodeFailed }
        let first = bytes[offset]
        guard first != 0 else { throw ViewerError.decodeFailed }
        var len = 1
        var mask: UInt8 = 0x80
        while len <= WebMParserLimits.maxVintWidth && (first & mask) == 0 {
            len += 1
            mask >>= 1
        }
        guard len <= WebMParserLimits.maxVintWidth, offset + len <= bytes.count else {
            throw ViewerError.decodeFailed
        }
        var value = UInt64(first & (mask - 1))
        for i in 1..<len {
            value = (value << 8) | UInt64(bytes[offset + i])
        }
        let allOnes = (len == 8) ? (UInt64(1) << 56) - 1 : (UInt64(1) << (7 * len)) - 1
        return (value, len, value == allOnes)
    }

    private static func readUnsignedInt(_ data: Data) throws -> UInt64 {
        guard data.count >= 1, data.count <= 8 else { throw ViewerError.decodeFailed }
        var v: UInt64 = 0
        for b in data {
            v = (v << 8) | UInt64(b)
        }
        return v
    }

    private static func readFloat(_ data: Data) throws -> Double {
        if data.count == 4 {
            var raw: UInt32 = 0
            for b in data { raw = (raw << 8) | UInt32(b) }
            return Double(Float(bitPattern: raw))
        } else if data.count == 8 {
            var raw: UInt64 = 0
            for b in data { raw = (raw << 8) | UInt64(b) }
            return Double(bitPattern: raw)
        }
        throw ViewerError.decodeFailed
    }
}

private protocol _ByteReader {
    func read(at offset: UInt64, count: Int) throws -> Data
}

private struct _MemoryReader: _ByteReader {
    let data: Data
    func read(at offset: UInt64, count: Int) throws -> Data {
        guard count >= 0, offset <= UInt64(data.count), UInt64(count) <= UInt64(data.count) - offset else {
            throw ViewerError.decodeFailed
        }
        let start = Int(offset)
        return data.subdata(in: start..<(start + count))
    }
}

private struct _FileHandleReader: _ByteReader {
    let handle: FileHandle
    let fileSize: UInt64
    func read(at offset: UInt64, count: Int) throws -> Data {
        guard count >= 0, offset <= fileSize, UInt64(count) <= fileSize - offset else {
            throw ViewerError.decodeFailed
        }
        try handle.seek(toOffset: offset)
        let data = try handle.read(upToCount: count) ?? Data()
        guard data.count == count else {
            throw ViewerError.fileReadFailed
        }
        return data
    }
}
