import CommonCrypto
import Compression
import CoreFoundation
import Foundation

/// Zero-dependency, random-access `.zip` / `.cbz` archive reader (`012-archive-viewer`).
///
/// Security invariants:
/// - Reads only EOCD (+ ZIP64 locator/record) and Central Directory on index (`Q7: A`).
/// - Rejects `Zip Slip` (`..`, absolute paths, `\`), symlinks (`0o120000`), `__MACOSX/`, `._*`.
/// - Enforces `maxEntries <= 10,000` (`FR-002`).
/// - Always validates `0x04034b50` Local File Header signature and skips **LFH** extra length (`Z1`).
/// - Streams raw DEFLATE in `64 KB` chunks via `Compression` (`COMPRESSION_ZLIB`), enforcing
///   `totalOutputBytes <= min(100 MB, max(compressedSize * 100, 1 MB))` per chunk (`C2`, `C3`, `CWE-409`).
/// - Decodes legacy non-UTF-8 filenames: `UTF-8` -> `DOSKorean(CP949)` -> `DOSJapanese(CP932)` -> `Latin-1` (`A1`).
/// - Supports `ZipCrypto` (pure Swift) and WinZip `AES-128/192/256` `AE-2` (Apple `CommonCrypto`,
///   Encrypt-then-Authenticate `C1`, password `<= 1024` UTF-8 bytes `A2`, key buffer zeroing).
public enum ZipArchiveReader {
    public static let maxAllowedEntries = 10_000
    public static let maxEntryUncompressedBytes: Int64 = 100 * 1024 * 1024 // 100 MB
    public static let maxExpansionRatio: Int64 = 100
    public static let minRatioFloorBytes: Int64 = 1 * 1024 * 1024 // 1 MB floor (`C3`)
    public static let maxPasswordBytes = 1024 // `A2`
    public static let maxCentralDirectoryBytes = 32 * 1024 * 1024 // 32 MB

    private static let eocdSignature: UInt32 = 0x0605_4b50
    private static let zip64EOCDLocatorSignature: UInt32 = 0x0706_4b50
    private static let zip64EOCDSignature: UInt32 = 0x0606_4b50
    private static let cdHeaderSignature: UInt32 = 0x0201_4b50
    private static let localHeaderSignature: UInt32 = 0x0403_4b50

    public static func indexArchive(
        fileHandle: FileHandle,
        maxEntries: Int = maxAllowedEntries,
        sortMode: NaturalSortMode = .windowsCompatible
    ) throws -> ArchiveIndexResult {
        let clampedMaxEntries = max(1, min(maxEntries, maxAllowedEntries))
        let fileSize = try fileHandle.seekToEnd()
        guard fileSize >= 22 else { throw ArchiveError.corruptArchive }

        let searchLen = min(fileSize, 65_557)
        try fileHandle.seek(toOffset: fileSize - searchLen)
        let tail = try fileHandle.read(upToCount: Int(searchLen)) ?? Data()
        guard let eocdOffsetInTail = findEOCDOffset(in: tail) else {
            throw ArchiveError.corruptArchive
        }

        let eocdAbsOffset = (fileSize - searchLen) + UInt64(eocdOffsetInTail)
        var cdOffset = UInt64(readUInt32LE(tail, at: eocdOffsetInTail + 16))
        var cdSize = UInt64(readUInt32LE(tail, at: eocdOffsetInTail + 12))
        var totalEntries = UInt64(readUInt16LE(tail, at: eocdOffsetInTail + 10))

        // Check ZIP64 EOCD Locator if standard fields indicate overflow or ZIP64.
        if cdOffset == 0xFFFF_FFFF || cdSize == 0xFFFF_FFFF || totalEntries == 0xFFFF,
           eocdAbsOffset >= 20 {
            try fileHandle.seek(toOffset: eocdAbsOffset - 20)
            let locator = try fileHandle.read(upToCount: 20) ?? Data()
            if locator.count == 20 && readUInt32LE(locator, at: 0) == zip64EOCDLocatorSignature {
                let zip64Offset = readUInt64LE(locator, at: 8)
                guard zip64Offset < fileSize, fileSize - zip64Offset >= 56 else {
                    throw ArchiveError.corruptArchive
                }
                try fileHandle.seek(toOffset: zip64Offset)
                let z64 = try fileHandle.read(upToCount: 56) ?? Data()
                guard z64.count == 56, readUInt32LE(z64, at: 0) == zip64EOCDSignature else {
                    throw ArchiveError.corruptArchive
                }
                totalEntries = readUInt64LE(z64, at: 32)
                cdSize = readUInt64LE(z64, at: 40)
                cdOffset = readUInt64LE(z64, at: 48)
            }
        }

        guard cdSize <= UInt64(maxCentralDirectoryBytes),
              cdOffset <= fileSize,
              cdSize <= fileSize - cdOffset else {
            throw ArchiveError.corruptArchive
        }
        guard totalEntries <= UInt64(clampedMaxEntries) else {
            throw ArchiveError.tooManyEntries
        }

        try fileHandle.seek(toOffset: cdOffset)
        let cdData = try fileHandle.read(upToCount: Int(cdSize)) ?? Data()
        guard cdData.count == Int(cdSize) else {
            throw ArchiveError.corruptArchive
        }

        var cursor = 0
        var entries: [ArchiveEntryDescriptor] = []
        var hasEncrypted = false

        for _ in 0..<totalEntries {
            guard cursor + 46 <= cdData.count,
                  readUInt32LE(cdData, at: cursor) == cdHeaderSignature else {
                throw ArchiveError.corruptArchive
            }
            let flags = readUInt16LE(cdData, at: cursor + 8)
            let method = readUInt16LE(cdData, at: cursor + 10)
            let crc32 = readUInt32LE(cdData, at: cursor + 16)
            var compSize = UInt64(readUInt32LE(cdData, at: cursor + 20))
            var uncompSize = UInt64(readUInt32LE(cdData, at: cursor + 24))
            let nameLen = Int(readUInt16LE(cdData, at: cursor + 28))
            let extraLen = Int(readUInt16LE(cdData, at: cursor + 30))
            let commentLen = Int(readUInt16LE(cdData, at: cursor + 32))
            let extAttrs = readUInt32LE(cdData, at: cursor + 38)
            var localOffset = UInt64(readUInt32LE(cdData, at: cursor + 42))

            let headerEnd = cursor + 46 + nameLen + extraLen + commentLen
            guard headerEnd <= cdData.count else {
                throw ArchiveError.corruptArchive
            }

            let nameSlice = cdData[(cursor + 46)..<(cursor + 46 + nameLen)]
            let extraSlice = cdData[(cursor + 46 + nameLen)..<(cursor + 46 + nameLen + extraLen)]
            cursor = headerEnd

            // Parse ZIP64 extra field (0x0001) and WinZip AES extra field (0x9901).
            var aesStrength: UInt8? = nil
            var aesActualMethod: UInt16? = nil
            var aesVersion: UInt16? = nil
            parseExtraFields(
                Data(extraSlice),
                uncompSize: &uncompSize,
                compSize: &compSize,
                localOffset: &localOffset,
                aesVersion: &aesVersion,
                aesStrength: &aesStrength,
                aesActualMethod: &aesActualMethod
            )

            // Reject directory entries and Unix symlinks (mode 0o120000).
            let unixMode = (extAttrs >> 16) & 0o170000
            if unixMode == 0o120000 { continue }

            let isUTF8 = (flags & 0x0800) != 0
            let decodedRaw = decodeFilename(Data(nameSlice), isUTF8: isUTF8)
            let normalizedPath = NaturalFilenameComparator.normalize(decodedRaw)
            let sanitizedPath = sanitizeRelativePath(normalizedPath)
            guard let safePath = sanitizedPath,
                  !safePath.hasSuffix("/"),
                  !isIgnoredMetadataEntry(safePath) else {
                continue
            }

            let ext = (safePath as NSString).pathExtension.lowercased()
            guard DirectoryEnumerator.candidateExtensions.contains(ext) else {
                continue
            }

            let encrypted = (flags & 0x0001) != 0 || method == 99
            if encrypted { hasEncrypted = true }

            let baseName = LogRedactor.sanitize((safePath as NSString).lastPathComponent)
            entries.append(ArchiveEntryDescriptor(
                id: safePath,
                displayName: baseName,
                localHeaderOffset: localOffset,
                compressedSize: compSize,
                uncompressedSize: uncompSize,
                compressionMethod: method,
                generalPurposeFlags: flags,
                crc32: crc32,
                aesStrength: aesStrength,
                aesActualMethod: aesActualMethod,
                aesVersion: aesVersion,
                isEncrypted: encrypted
            ))
            if entries.count > clampedMaxEntries {
                throw ArchiveError.tooManyEntries
            }
        }

        if entries.isEmpty {
            throw ArchiveError.emptyArchive
        }

        entries = NaturalFilenameComparator.sorted(entries, mode: sortMode) { $0.id }
        return ArchiveIndexResult(entries: entries, hasEncryptedEntries: hasEncrypted)
    }

    public static func extractEntryData(
        fileHandle: FileHandle,
        descriptor: ArchiveEntryDescriptor,
        passwordData: Data? = nil,
        maxOutputBytes: Int64 = maxEntryUncompressedBytes
    ) throws -> Data {
        if let pw = passwordData, pw.count > maxPasswordBytes {
            throw ArchiveError.wrongPassword
        }

        let fileSize = try fileHandle.seekToEnd()
        guard descriptor.localHeaderOffset < fileSize,
              fileSize - descriptor.localHeaderOffset >= 30 else {
            throw ArchiveError.corruptArchive
        }

        // Validate Local File Header signature and skip LFH's OWN name + extra length (`Z1`).
        try fileHandle.seek(toOffset: descriptor.localHeaderOffset)
        let lfh = try fileHandle.read(upToCount: 30) ?? Data()
        guard lfh.count == 30, readUInt32LE(lfh, at: 0) == localHeaderSignature else {
            throw ArchiveError.corruptArchive
        }
        let lfhNameLen = UInt64(readUInt16LE(lfh, at: 26))
        let lfhExtraLen = UInt64(readUInt16LE(lfh, at: 28))
        let dataOffset = descriptor.localHeaderOffset + 30 + lfhNameLen + lfhExtraLen

        let capOutput = max(1, min(maxOutputBytes, maxEntryUncompressedBytes))
        guard dataOffset <= fileSize,
              descriptor.compressedSize <= fileSize - dataOffset else {
            throw ArchiveError.corruptArchive
        }
        guard descriptor.compressedSize <= UInt64(capOutput + 1024 * 1024) else {
            throw ArchiveError.zipBombExceeded
        }

        try fileHandle.seek(toOffset: dataOffset)
        let rawPayload = try fileHandle.read(upToCount: Int(descriptor.compressedSize)) ?? Data()
        guard rawPayload.count == Int(descriptor.compressedSize) else {
            throw ArchiveError.entryReadFailed
        }

        let decryptedPayload: Data
        let actualMethod: UInt16

        if descriptor.compressionMethod == 99 {
            guard let strength = descriptor.aesStrength,
                  let method = descriptor.aesActualMethod else {
                throw ArchiveError.unsupportedEncryption
            }
            guard let pw = passwordData, !pw.isEmpty else {
                throw ArchiveError.passwordRequired
            }
            decryptedPayload = try decryptWinZipAES(
                payload: rawPayload,
                password: pw,
                strength: strength
            )
            actualMethod = method
        } else if (descriptor.generalPurposeFlags & 0x0001) != 0 {
            guard let pw = passwordData, !pw.isEmpty else {
                throw ArchiveError.passwordRequired
            }
            decryptedPayload = try decryptZipCrypto(
                payload: rawPayload,
                password: pw,
                crc32: descriptor.crc32,
                flags: descriptor.generalPurposeFlags
            )
            actualMethod = descriptor.compressionMethod
        } else {
            decryptedPayload = rawPayload
            actualMethod = descriptor.compressionMethod
        }

        let dynamicLimit = min(
            capOutput,
            max(Int64(descriptor.compressedSize) * maxExpansionRatio, minRatioFloorBytes)
        )

        switch actualMethod {
        case 0: // STORE
            guard Int64(decryptedPayload.count) <= dynamicLimit else {
                throw ArchiveError.zipBombExceeded
            }
            return decryptedPayload
        case 8: // raw DEFLATE
            return try safeInflateRawDeflate(decryptedPayload, maxOutputBytes: dynamicLimit)
        default:
            throw ArchiveError.unsupportedCompression
        }
    }

    // MARK: - Chunked Streaming Raw DEFLATE (`C2`, `C3`, `CWE-409`)

    private static func safeInflateRawDeflate(_ input: Data, maxOutputBytes: Int64) throws -> Data {
        guard !input.isEmpty else { return Data() }
        let dummyStream = compression_stream(
            dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!,
            dst_size: 0,
            src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!,
            src_size: 0,
            state: nil
        )
        var stream = dummyStream
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) != COMPRESSION_STATUS_ERROR else {
            throw ArchiveError.entryReadFailed
        }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 64 * 1024
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuffer.deallocate() }

        var output = Data()
        var totalProduced: Int64 = 0

        try input.withUnsafeBytes { rawBuf in
            guard let srcBase = rawBuf.bindMemory(to: UInt8.self).baseAddress else {
                throw ArchiveError.entryReadFailed
            }
            stream.src_ptr = srcBase
            stream.src_size = input.count
            stream.dst_ptr = dstBuffer
            stream.dst_size = chunkSize

            while true {
                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    totalProduced += Int64(produced)
                    if totalProduced > maxOutputBytes {
                        throw ArchiveError.zipBombExceeded
                    }
                    output.append(dstBuffer, count: produced)
                    stream.dst_ptr = dstBuffer
                    stream.dst_size = chunkSize
                }
                if status == COMPRESSION_STATUS_END {
                    break
                } else if status == COMPRESSION_STATUS_ERROR {
                    throw ArchiveError.entryReadFailed
                } else if produced == 0 && stream.src_size == 0 {
                    throw ArchiveError.entryReadFailed
                }
            }
        }
        return output
    }

    // MARK: - WinZip AES AE-1 / AE-2 (Apple CommonCrypto, `C1`, `A2`)

    private static func decryptWinZipAES(payload: Data, password: Data, strength: UInt8) throws -> Data {
        let saltLen: Int
        let keyLen: Int
        switch strength {
        case 1: saltLen = 8; keyLen = 16  // AES-128
        case 2: saltLen = 12; keyLen = 24 // AES-192
        case 3: saltLen = 16; keyLen = 32 // AES-256
        default: throw ArchiveError.unsupportedEncryption
        }

        let authCodeLen = 10
        let verifierLen = 2
        guard payload.count >= saltLen + verifierLen + authCodeLen else {
            throw ArchiveError.corruptArchive
        }

        let salt = payload.prefix(saltLen)
        let verifierStart = payload.index(payload.startIndex, offsetBy: saltLen)
        let cipherStart = payload.index(verifierStart, offsetBy: verifierLen)
        let authStart = payload.index(payload.endIndex, offsetBy: -authCodeLen)

        let storedVerifier = Data(payload[verifierStart..<cipherStart])
        let ciphertext = Data(payload[cipherStart..<authStart])
        let storedHMAC = Data(payload[authStart..<payload.endIndex])

        let derivedLen = keyLen * 2 + verifierLen
        var derived = [UInt8](repeating: 0, count: derivedLen)
        defer {
            for i in derived.indices { derived[i] = 0 }
        }

        let status = password.withUnsafeBytes { pwBuf in
            salt.withUnsafeBytes { saltBuf in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    pwBuf.bindMemory(to: Int8.self).baseAddress,
                    password.count,
                    saltBuf.bindMemory(to: UInt8.self).baseAddress,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                    1000,
                    &derived,
                    derivedLen
                )
            }
        }
        guard status == kCCSuccess else {
            throw ArchiveError.entryReadFailed
        }

        let encKey = Array(derived[0..<keyLen])
        let authKey = Array(derived[keyLen..<(keyLen * 2)])
        let computedVerifier = Data(derived[(keyLen * 2)..<derivedLen])
        guard computedVerifier == storedVerifier else {
            throw ArchiveError.wrongPassword
        }

        // Encrypt-then-Authenticate: verify 10-byte truncated HMAC-SHA1 BEFORE decrypting (`C1`).
        var hmacOut = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        authKey.withUnsafeBytes { keyBuf in
            ciphertext.withUnsafeBytes { ctBuf in
                CCHmac(
                    CCHmacAlgorithm(kCCHmacAlgSHA1),
                    keyBuf.baseAddress,
                    keyLen,
                    ctBuf.baseAddress,
                    ciphertext.count,
                    &hmacOut
                )
            }
        }
        guard constantTimeEqual(Array(hmacOut.prefix(authCodeLen)), Array(storedHMAC)) else {
            throw ArchiveError.wrongPassword
        }

        // AES-CTR decryption with little-endian 16-byte counter starting at 1.
        var plaintext = [UInt8](repeating: 0, count: ciphertext.count)
        let blockSize = kCCBlockSizeAES128
        var counter: UInt64 = 1
        var keystream = [UInt8](repeating: 0, count: blockSize)
        var counterBlock = [UInt8](repeating: 0, count: blockSize)
        defer {
            for i in keystream.indices { keystream[i] = 0 }
        }

        var offset = 0
        let ctBytes = Array(ciphertext)
        while offset < ctBytes.count {
            var leCounter = counter.littleEndian
            withUnsafeBytes(of: &leCounter) { raw in
                for i in 0..<8 { counterBlock[i] = raw[i] }
            }
            for i in 8..<blockSize { counterBlock[i] = 0 }

            var moved = 0
            let cryptStatus = encKey.withUnsafeBytes { keyBuf in
                CCCrypt(
                    CCOperation(kCCEncrypt),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCOptions(kCCOptionECBMode),
                    keyBuf.baseAddress,
                    keyLen,
                    nil,
                    counterBlock,
                    blockSize,
                    &keystream,
                    blockSize,
                    &moved
                )
            }
            guard cryptStatus == kCCSuccess, moved == blockSize else {
                throw ArchiveError.entryReadFailed
            }

            let count = min(blockSize, ctBytes.count - offset)
            for i in 0..<count {
                plaintext[offset + i] = ctBytes[offset + i] ^ keystream[i]
            }
            offset += count
            counter &+= 1
        }
        return Data(plaintext)
    }

    // MARK: - Legacy ZipCrypto (pure Swift)

    private static func decryptZipCrypto(payload: Data, password: Data, crc32: UInt32, flags: UInt16) throws -> Data {
        guard payload.count >= 12 else { throw ArchiveError.corruptArchive }
        var keys: (UInt32, UInt32, UInt32) = (0x1234_5678, 0x2345_6789, 0x3456_7890)
        for byte in password {
            updateZipKeys(&keys, with: byte)
        }

        var header = [UInt8](repeating: 0, count: 12)
        for i in 0..<12 {
            let b = payload[payload.startIndex + i] ^ zipDecryptByte(keys.2)
            header[i] = b
            updateZipKeys(&keys, with: b)
        }

        // Fast check byte validation (standard PKWARE rule).
        let checkByte: UInt8 = (flags & 0x0008) != 0 ? UInt8((flags >> 8) & 0xFF) : UInt8((crc32 >> 24) & 0xFF)
        if header[11] != checkByte && (flags & 0x0008) == 0 {
            throw ArchiveError.wrongPassword
        }

        let bodyLen = payload.count - 12
        var out = Data(capacity: bodyLen)
        for i in 0..<bodyLen {
            let b = payload[payload.startIndex + 12 + i] ^ zipDecryptByte(keys.2)
            out.append(b)
            updateZipKeys(&keys, with: b)
        }
        return out
    }

    private static func zipDecryptByte(_ k2: UInt32) -> UInt8 {
        let temp = (k2 & 0xFFFF) | 2
        return UInt8(((temp &* (temp ^ 1)) >> 8) & 0xFF)
    }

    private static func updateZipKeys(_ keys: inout (UInt32, UInt32, UInt32), with byte: UInt8) {
        keys.0 = crc32Step(keys.0, byte)
        keys.1 = keys.1 &+ (keys.0 & 0xFF)
        keys.1 = (keys.1 &* 134_775_813) &+ 1
        keys.2 = crc32Step(keys.2, UInt8((keys.1 >> 24) & 0xFF))
    }

    private static let crc32Table: [UInt32] = {
        (0..<256).map { i -> UInt32 in
            var c = UInt32(i)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    private static func crc32Step(_ crc: UInt32, _ byte: UInt8) -> UInt32 {
        (crc >> 8) ^ crc32Table[Int((crc ^ UInt32(byte)) & 0xFF)]
    }

    // MARK: - Helpers (Filename Decoding `A1`, Path Safety, Binary Readers)

    private static func decodeFilename(_ data: Data, isUTF8: Bool) -> String {
        if isUTF8, let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        if let utf8 = String(data: data, encoding: .utf8) {
            return utf8
        }
        let cp949Raw = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue))
        if let cp949 = String(data: data, encoding: String.Encoding(rawValue: cp949Raw)) {
            return cp949
        }
        let cp932Raw = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosJapanese.rawValue))
        if let cp932 = String(data: data, encoding: String.Encoding(rawValue: cp932Raw)) {
            return cp932
        }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    private static func sanitizeRelativePath(_ raw: String) -> String? {
        let cleaned = raw
            .replacingOccurrences(of: "\\", with: "/")
            .unicodeScalars
            .filter { $0.value >= 0x20 && $0.value != 0x7F }
            .reduce(into: "") { $0.unicodeScalars.append($1) }
        guard !cleaned.isEmpty, !cleaned.hasPrefix("/") else { return nil }
        let components = cleaned.split(separator: "/", omittingEmptySubsequences: false)
        if components.contains("..") || components.contains(".") || components.contains("") && !cleaned.hasSuffix("/") {
            return nil
        }
        return cleaned
    }

    private static func isIgnoredMetadataEntry(_ path: String) -> Bool {
        if path.hasPrefix("__MACOSX/") || path.contains("/__MACOSX/") { return true }
        let base = (path as NSString).lastPathComponent
        return base.hasPrefix("._") || base == ".DS_Store"
    }

    private static func findEOCDOffset(in tail: Data) -> Int? {
        guard tail.count >= 22 else { return nil }
        var i = tail.count - 22
        while i >= 0 {
            if readUInt32LE(tail, at: i) == eocdSignature {
                let commentLen = Int(readUInt16LE(tail, at: i + 20))
                if i + 22 + commentLen == tail.count {
                    return i
                }
            }
            if i == 0 { break }
            i -= 1
        }
        return nil
    }

    private static func parseExtraFields(
        _ extra: Data,
        uncompSize: inout UInt64,
        compSize: inout UInt64,
        localOffset: inout UInt64,
        aesVersion: inout UInt16?,
        aesStrength: inout UInt8?,
        aesActualMethod: inout UInt16?
    ) {
        var idx = 0
        while idx + 4 <= extra.count {
            let headerID = readUInt16LE(extra, at: idx)
            let dataSize = Int(readUInt16LE(extra, at: idx + 2))
            let start = idx + 4
            let end = start + dataSize
            guard end <= extra.count else { break }

            if headerID == 0x0001 { // ZIP64 Extended Information
                var p = start
                if uncompSize == 0xFFFF_FFFF && p + 8 <= end {
                    uncompSize = readUInt64LE(extra, at: p); p += 8
                }
                if compSize == 0xFFFF_FFFF && p + 8 <= end {
                    compSize = readUInt64LE(extra, at: p); p += 8
                }
                if localOffset == 0xFFFF_FFFF && p + 8 <= end {
                    localOffset = readUInt64LE(extra, at: p); p += 8
                }
            } else if headerID == 0x9901 && dataSize >= 7 { // WinZip AES
                aesVersion = readUInt16LE(extra, at: start)
                aesStrength = extra[extra.startIndex + start + 4]
                aesActualMethod = readUInt16LE(extra, at: start + 5)
            }
            idx = end
        }
    }

    private static func constantTimeEqual(_ lhs: [UInt8], _ rhs: [UInt8]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for i in lhs.indices { diff |= lhs[i] ^ rhs[i] }
        return diff == 0
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        let base = data.startIndex + offset
        return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let base = data.startIndex + offset
        return UInt32(data[base])
            | (UInt32(data[base + 1]) << 8)
            | (UInt32(data[base + 2]) << 16)
            | (UInt32(data[base + 3]) << 24)
    }

    private static func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        let lo = UInt64(readUInt32LE(data, at: offset))
        let hi = UInt64(readUInt32LE(data, at: offset + 4))
        return lo | (hi << 32)
    }
}
