import CoreGraphics
import Foundation
import IOSurface
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ImageViewerCore
@testable import ImageViewerDecoderService
@testable import ImageViewerMacApp

/// Minimal self-contained uncompressed (STORE) ZIP writer for disposable test archives.
private enum TestZipBuilder {
    static func write(entries: [(name: String, data: Data)], to url: URL) throws {
        var archive = Data()
        var centralDir = Data()
        var offset: UInt32 = 0

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let crc = crc32(entry.data)
            let size = UInt32(entry.data.count)

            // Local file header
            archive.appendLE(UInt32(0x0403_4B50))
            archive.appendLE(UInt16(20)) // version needed
            archive.appendLE(UInt16(0))  // flags
            archive.appendLE(UInt16(0))  // method: STORE
            archive.appendLE(UInt16(0))  // mod time
            archive.appendLE(UInt16(0))  // mod date
            archive.appendLE(crc)
            archive.appendLE(size)
            archive.appendLE(size)
            archive.appendLE(UInt16(nameData.count))
            archive.appendLE(UInt16(0))  // extra len
            archive.append(nameData)
            archive.append(entry.data)

            // Central directory header
            centralDir.appendLE(UInt32(0x0201_4B50))
            centralDir.appendLE(UInt16(20)) // version made by
            centralDir.appendLE(UInt16(20)) // version needed
            centralDir.appendLE(UInt16(0))  // flags
            centralDir.appendLE(UInt16(0))  // method: STORE
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(crc)
            centralDir.appendLE(size)
            centralDir.appendLE(size)
            centralDir.appendLE(UInt16(nameData.count))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt16(0))
            centralDir.appendLE(UInt32(0))
            centralDir.appendLE(offset)
            centralDir.append(nameData)

            offset = UInt32(archive.count)
        }

        let cdOffset = UInt32(archive.count)
        archive.append(centralDir)

        // End of central directory
        archive.appendLE(UInt32(0x0605_4B50))
        archive.appendLE(UInt16(0))
        archive.appendLE(UInt16(0))
        archive.appendLE(UInt16(entries.count))
        archive.appendLE(UInt16(entries.count))
        archive.appendLE(UInt32(centralDir.count))
        archive.appendLE(cdOffset)
        archive.appendLE(UInt16(0))

        try archive.write(to: url, options: [.atomic])
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : (crc >> 1)
            }
        }
        return ~crc
    }
}

extension Data {
    fileprivate mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
}

/// Generates an in-memory multi-frame GIF using Apple `ImageIO` (`zero` external fixtures).
private func makeAnimatedGIF(frameCount: Int, delaySeconds: Double = 0.05) throws -> Data {
    let mutable = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(mutable, UTType.gif.identifier as CFString, frameCount, nil) else {
        throw ViewerError.decodeFailed
    }
    let fileProps: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]]
    CGImageDestinationSetProperties(dest, fileProps as CFDictionary)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    for i in 0..<frameCount {
        guard let ctx = CGContext(
            data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw ViewerError.decodeFailed }
        ctx.setFillColor(red: CGFloat(i) / CGFloat(max(1, frameCount)), green: 0.4, blue: 0.8, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        guard let img = ctx.makeImage() else { throw ViewerError.decodeFailed }
        let frameProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFUnclampedDelayTime: delaySeconds,
                kCGImagePropertyGIFDelayTime: delaySeconds,
            ]
        ]
        CGImageDestinationAddImage(dest, img, frameProps as CFDictionary)
    }
    guard CGImageDestinationFinalize(dest) else { throw ViewerError.decodeFailed }
    return mutable as Data
}

/// Real helper-backed test transport recording requested archive `frameIndex` values.
private final class RecordingArchiveDecoderTransport: DecoderXPCTransport, @unchecked Sendable {
    private let base = InProcessArchiveTransport()
    private let decoder = IsolatedImageDecoder()
    private let lock = NSLock()
    private var recordedArchiveFrames: [Int] = []
    private var recordedPasswords: [Data?] = []
    private var looseFrameCalls = 0
    var failAtFrameIndex: Int?

    func archiveFrames() -> [Int] { lock.withLock { recordedArchiveFrames } }
    func archivePasswords() -> [Data?] { lock.withLock { recordedPasswords } }
    func looseCalls() -> Int { lock.withLock { looseFrameCalls } }

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
        throw ViewerError.helperUnavailable
    }

    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        lock.withLock { looseFrameCalls += 1 }
        throw ViewerError.unsupportedFormat
    }

    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }

    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
        try await base.indexArchive(generationID: generationID, fileHandle: fileHandle, maxEntries: maxEntries, sortMode: sortMode)
    }

    func decodeArchiveEntry(
        generationID: UInt64,
        fileHandle: FileHandle,
        descriptor: ArchiveEntryDescriptor,
        passwordData: Data?,
        frameIndex: Int,
        limits: ResourceLimits
    ) async throws -> IsolatedDecodedFrame {
        lock.withLock {
            recordedArchiveFrames.append(frameIndex)
            recordedPasswords.append(passwordData)
        }
        if let failAtFrameIndex, frameIndex == failAtFrameIndex {
            throw ViewerError.decodeFailed
        }
        let data = try JSONEncoder().encode(descriptor)
        return try await withCheckedThrowingContinuation { continuation in
            decoder.decodeArchiveEntry(
                generationID: generationID,
                fileHandle: fileHandle,
                descriptorData: data,
                passwordData: passwordData,
                frameIndex: frameIndex,
                maxPixelCount: limits.maxPixelCount,
                maxOutputBytes: limits.maxAnimationStreamBytes
            ) { surface, metadataData, errorCode in
                if let surface, let metadataData,
                   let metadata = try? JSONDecoder().decode(DecodedFrameMetadata.self, from: metadataData) {
                    continuation.resume(returning: IsolatedDecodedFrame(surface: surface, metadata: metadata))
                } else {
                    let err = errorCode.flatMap { ViewerError(rawValue: $0.intValue) } ?? .decodeFailed
                    continuation.resume(throwing: err)
                }
            }
        }
    }

    func decodeArchiveThumbnail(
        generationID: UInt64,
        fileHandle: FileHandle,
        descriptor: ArchiveEntryDescriptor,
        passwordData: Data?,
        maxPixelSize: Int,
        limits: ResourceLimits
    ) async throws -> IsolatedDecodedFrame {
        throw ViewerError.helperUnavailable
    }

    func invalidate() async {}
}

@Suite("021 Archive Animated Image Playback & Failure Retention")
@MainActor
struct ArchiveAnimationFlowTests {
    @Test("Multi-frame GIF inside ZIP plays multiple loops from archive without calling loose decodeFrame")
    func archiveGifMultiLoop() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("archive-gif-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let zipURL = dir.appendingPathComponent("anim.zip")
        let gifData = try makeAnimatedGIF(frameCount: 3, delaySeconds: 0.05)
        try TestZipBuilder.write(entries: [("01.gif", gifData)], to: zipURL)

        let transport = RecordingArchiveDecoderTransport()
        let model = MacViewerModel(
            settingsStore: SettingsStore(fileURL: dir.appendingPathComponent("settings.json")),
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { transport })
        )
        model.openArchive(url: zipURL)
        #expect(await waitUntil { model.session.entries.count == 1 })

        // Wait long enough for > 2 loops (0 -> 1 -> 2 -> 0 -> 1 -> 2).
        #expect(await waitUntil(timeout: .seconds(3)) { transport.archiveFrames().count >= 6 })
        #expect(transport.looseCalls() == 0)
        #expect(model.currentSurface != nil)
        #expect(model.diagnostic == nil)
        #expect(transport.archiveFrames().prefix(6) == [0, 1, 2, 0, 1, 2])
        model.endSession()
    }

    @Test("Mid-animation frame failure retains last valid frame and stops loop with error notice")
    func midAnimationFailureRetainsLastValidFrame() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("archive-gif-fail-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let zipURL = dir.appendingPathComponent("anim.zip")
        let gifData = try makeAnimatedGIF(frameCount: 3, delaySeconds: 0.05)
        try TestZipBuilder.write(entries: [("01.gif", gifData)], to: zipURL)

        let transport = RecordingArchiveDecoderTransport()
        transport.failAtFrameIndex = 1
        let model = MacViewerModel(
            settingsStore: SettingsStore(fileURL: dir.appendingPathComponent("settings.json")),
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { transport })
        )
        model.openArchive(url: zipURL)
        #expect(await waitUntil { model.session.entries.count == 1 })
        model.selectEntry(at: 0)

        #expect(await waitUntil(timeout: .seconds(2)) { model.diagnostic != nil })
        #expect(model.currentSurface != nil)
        #expect(model.currentSurface?.frameIndex == 0)
        let countAfterStop = transport.archiveFrames().count
        try await Task.sleep(for: .milliseconds(250))
        #expect(transport.archiveFrames().count == countAfterStop)
        model.endSession()
    }

    @Test("IsolatedImageDecoder clamps negative frameIndex to 0 and fails closed for >= frameCount")
    func archiveFrameIndexBoundaries() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("archive-bounds-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let zipURL = dir.appendingPathComponent("anim.zip")
        let gifData = try makeAnimatedGIF(frameCount: 2, delaySeconds: 0.1)
        try TestZipBuilder.write(entries: [("01.gif", gifData)], to: zipURL)

        let handle = try FileHandle(forReadingFrom: zipURL)
        defer { try? handle.close() }
        let index = try ZipArchiveReader.indexArchive(fileHandle: handle, maxEntries: 10, sortMode: .windowsCompatible)
        let desc = try #require(index.entries.first)
        let encoded = try JSONEncoder().encode(desc)
        let decoder = IsolatedImageDecoder()

        let negError: ViewerError? = await withCheckedContinuation { c in
            decoder.decodeArchiveEntry(
                generationID: 1, fileHandle: handle, descriptorData: encoded, passwordData: nil,
                frameIndex: -5, maxPixelCount: ResourceLimits.defaultPixelCount, maxOutputBytes: ResourceLimits.defaultMaxAnimationStreamBytes
            ) { surface, _, err in
                c.resume(returning: surface != nil ? nil : (err.flatMap { ViewerError(rawValue: $0.intValue) } ?? .decodeFailed))
            }
        }
        #expect(negError == nil)

        let oobError: ViewerError? = await withCheckedContinuation { c in
            decoder.decodeArchiveEntry(
                generationID: 2, fileHandle: handle, descriptorData: encoded, passwordData: nil,
                frameIndex: 99, maxPixelCount: ResourceLimits.defaultPixelCount, maxOutputBytes: ResourceLimits.defaultMaxAnimationStreamBytes
            ) { surface, _, err in
                c.resume(returning: surface != nil ? nil : (err.flatMap { ViewerError(rawValue: $0.intValue) } ?? .decodeFailed))
            }
        }
        #expect(oobError == .decodeFailed)
    }

    @Test("Single-frame GIF inside archive decodes only frame 0 and does not loop")
    func singleFrameDoesNotLoop() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("archive-single-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let zipURL = dir.appendingPathComponent("single.zip")
        let gifData = try makeAnimatedGIF(frameCount: 1, delaySeconds: 0.05)
        try TestZipBuilder.write(entries: [("01.gif", gifData)], to: zipURL)

        let transport = RecordingArchiveDecoderTransport()
        let model = MacViewerModel(
            settingsStore: SettingsStore(fileURL: dir.appendingPathComponent("settings.json")),
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { transport })
        )
        model.openArchive(url: zipURL)
        #expect(await waitUntil { model.session.entries.count == 1 })

        #expect(await waitUntil { model.currentSurface != nil })
        try await Task.sleep(for: .milliseconds(250))
        #expect(transport.archiveFrames() == [0])
        model.endSession()
    }

    @Test("Post-unlock mid-animation decodeFailed reports decode error honestly, not wrong password")
    func postUnlockMidAnimationDoesNotPromptPassword() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("archive-honest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let zipURL = dir.appendingPathComponent("anim.zip")
        let gifData = try makeAnimatedGIF(frameCount: 3, delaySeconds: 0.05)
        try TestZipBuilder.write(entries: [("01.gif", gifData)], to: zipURL)

        let transport = RecordingArchiveDecoderTransport()
        transport.failAtFrameIndex = 1
        let model = MacViewerModel(
            settingsStore: SettingsStore(fileURL: dir.appendingPathComponent("settings.json")),
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { transport })
        )
        model.openArchive(url: zipURL)
        #expect(await waitUntil { model.session.entries.count == 1 })

        #expect(await waitUntil(timeout: .seconds(2)) { model.diagnostic != nil })
        #expect(model.diagnostic == .error(.decodeFailed))
        #expect(model.pendingEncryptedArchiveURL == nil)
        #expect(model.archivePasswordFailure == nil)
        #expect(model.currentSurface != nil)
        model.endSession()
    }

    @Test("The error of a later frame does not take away the message of a file action, and appears when that is closed (T020)")
    func laterFailureWaitsBehindMessage() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("archive-message-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let zipURL = dir.appendingPathComponent("anim.zip")
        try TestZipBuilder.write(entries: [("01.gif", try makeAnimatedGIF(frameCount: 3, delaySeconds: 0.5))], to: zipURL)
        let transport = RecordingArchiveDecoderTransport()
        transport.failAtFrameIndex = 1
        let model = MacViewerModel(
            settingsStore: SettingsStore(fileURL: dir.appendingPathComponent("settings.json")),
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { transport })
        )
        defer { model.endSession() }
        model.openArchive(url: zipURL)
        #expect(await waitUntil { model.currentSurface != nil })
        try #require(model.diagnostic == nil)
        model.diagnostic = .key("error.organizeFailed")
        #expect(await waitUntil { model.messageBar.waiting != nil })
        #expect(model.diagnostic == .key("error.organizeFailed") && model.currentSurface?.frameIndex == 0)
        model.closeMessage()
        #expect(model.diagnostic == .error(.decodeFailed) && model.currentSurface != nil)
    }

    @Test("Switching entries cancels prior animation loop cleanly with no stale frame overwrite")
    func switchingEntriesCancelsAnimationLoop() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("archive-cancel-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let zipURL = dir.appendingPathComponent("two.zip")
        let animGIF = try makeAnimatedGIF(frameCount: 3, delaySeconds: 0.05)
        let stillGIF = try makeAnimatedGIF(frameCount: 1, delaySeconds: 0.1)
        try TestZipBuilder.write(entries: [("01_anim.gif", animGIF), ("02_still.gif", stillGIF)], to: zipURL)

        let transport = RecordingArchiveDecoderTransport()
        let model = MacViewerModel(
            settingsStore: SettingsStore(fileURL: dir.appendingPathComponent("settings.json")),
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { transport })
        )
        model.openArchive(url: zipURL)
        #expect(await waitUntil { model.session.entries.count == 2 })
        #expect(await waitUntil(timeout: .seconds(2)) { transport.archiveFrames().count >= 2 })

        model.selectEntry(at: 1)
        #expect(await waitUntil { model.currentSurface?.metadata.frameCount == 1 })
        let countAfterSwitch = transport.archiveFrames().count
        try await Task.sleep(for: .milliseconds(250))
        #expect(transport.archiveFrames().count == countAfterSwitch)
        #expect(model.currentSurface?.metadata.frameCount == 1)
        model.endSession()
    }

    // MARK: Animated WebP and real encrypted archives (T014)

    enum Format: String, CaseIterable, Sendable { case gif, webp }

    /// An archive with one image of three frames, made by Info-ZIP of macOS, so that a password really encrypts it.
    private func movingArchive(_ format: Format, in dir: URL, password: String?) throws -> URL {
        let name = "01.\(format.rawValue)"
        let data = format == .gif ? try makeAnimatedGIF(frameCount: 3) : WebPFixture.animated
        try data.write(to: dir.appendingPathComponent(name))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = dir
        process.arguments = ["-q"] + (password.map { ["-P", $0] } ?? []) + ["anim.zip", name]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        return dir.appendingPathComponent("anim.zip")
    }

    private func withModel(failAt failing: Int? = nil, _ body: (URL, MacViewerModel, RecordingArchiveDecoderTransport) async throws -> Void) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("archive-moving-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let transport = RecordingArchiveDecoderTransport()
        transport.failAtFrameIndex = failing
        let model = MacViewerModel(
            settingsStore: SettingsStore(fileURL: dir.appendingPathComponent("settings.json")),
            isolatedDecoderClient: IsolatedDecoderClient(transportFactory: { transport })
        )
        defer { model.endSession() }
        try await body(dir, model, transport)
    }

    @Test("An animated WebP in a ZIP plays two full loops, and each frame has its own picture")
    func archiveWebPMultiLoop() async throws {
        try await withModel { dir, model, transport in
            model.openArchive(url: try movingArchive(.webp, in: dir, password: nil))
            var shown: [Int: [UInt8]] = [:]
            #expect(await waitUntil {
                if let frame = model.currentSurface { shown[frame.frameIndex] = frame.pixel(x: 8, y: 8) }
                return (transport.archiveFrames().count >= 6 && shown.count == 3) || model.diagnostic != nil
            })
            #expect(transport.archiveFrames().prefix(6) == [0, 1, 2, 0, 1, 2])
            #expect(transport.looseCalls() == 0 && model.diagnostic == nil)
            for (index, color) in WebPFixture.frameColors.enumerated() { #expect(isClose(shown[index], color), "frame \(index): \(shown[index] ?? [])") }
        }
    }

    @Test("An animated image in an encrypted archive plays two full loops, each frame with the password that opened it", arguments: Format.allCases)
    func encryptedArchiveMultiLoop(format: Format) async throws {
        try await withModel { dir, model, transport in
            model.openArchive(url: try movingArchive(format, in: dir, password: "pass 1"))
            #expect(await waitUntil { model.isArchivePasswordPresented })
            #expect(model.session.currentEntry?.archiveDescriptor?.isEncrypted == true && model.currentSurface == nil)
            let before = transport.archiveFrames().count
            model.submitArchivePassword("pass 1")
            #expect(await waitUntil { transport.archiveFrames().count >= before + 6 || model.diagnostic != nil })
            #expect(transport.archiveFrames().dropFirst(before).prefix(6) == [0, 1, 2, 0, 1, 2])
            #expect(transport.archivePasswords().dropFirst(before).allSatisfy { $0 == Data("pass 1".utf8) })
            #expect(model.currentSurface != nil && model.diagnostic == nil)
            #expect(!model.isArchivePasswordPresented && transport.looseCalls() == 0)
        }
    }

    @Test("A later frame of an unlocked encrypted archive that fails is a decode error; the password is not asked for again", arguments: Format.allCases)
    func encryptedArchiveFailure(format: Format) async throws {
        try await withModel(failAt: 1) { dir, model, transport in
            model.openArchive(url: try movingArchive(format, in: dir, password: "pass 1"))
            #expect(await waitUntil { model.isArchivePasswordPresented })
            model.submitArchivePassword("pass 1")
            #expect(await waitUntil { model.diagnostic != nil || model.isArchivePasswordPresented })
            #expect(model.session.currentEntry?.archiveDescriptor?.isEncrypted == true)
            #expect(model.diagnostic == .error(.decodeFailed))
            #expect(!model.isArchivePasswordPresented && model.archivePasswordFailure == nil)
            #expect(model.currentSurface?.frameIndex == 0)
            let count = transport.archiveFrames().count
            try await Task.sleep(for: .milliseconds(250))
            #expect(transport.archiveFrames().count == count)
        }
    }

    @Test("A wrong password for an animated image is asked for again, and nothing plays")
    func encryptedArchiveWrongPassword() async throws {
        try await withModel { dir, model, transport in
            model.openArchive(url: try movingArchive(.webp, in: dir, password: "pass 1"))
            #expect(await waitUntil { model.isArchivePasswordPresented })
            model.submitArchivePassword("wrong")
            #expect(await waitUntil { model.isArchivePasswordPresented })
            #expect(model.archivePasswordFailure == .key("error.archiveWrongPassword") && model.currentSurface == nil)
            #expect(transport.archiveFrames().allSatisfy { $0 == 0 })
        }
    }

    @Test("Truncated ZIP during playback reports decodeFailed instead of pixelLimitExceeded (021 T021)")
    func truncatedZipReportsDecodeFailed() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("archive-trunc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let zipURL = dir.appendingPathComponent("trunc.zip")
        let gifData = try makeAnimatedGIF(frameCount: 2, delaySeconds: 0.05)
        try TestZipBuilder.write(entries: [("01.gif", gifData)], to: zipURL)

        let indexHandle = try FileHandle(forReadingFrom: zipURL)
        let index = try ZipArchiveReader.indexArchive(fileHandle: indexHandle, maxEntries: 10, sortMode: .windowsCompatible)
        try indexHandle.close()
        let desc = try #require(index.entries.first)

        // Truncate the ZIP so `compressedSize > fileSize - dataOffset`.
        let fullData = try Data(contentsOf: zipURL)
        let truncated = fullData.prefix(Int(desc.localHeaderOffset) + 32)
        try truncated.write(to: zipURL, options: [.atomic])

        let readHandle = try FileHandle(forReadingFrom: zipURL)
        defer { try? readHandle.close() }
        let encoded = try JSONEncoder().encode(desc)
        let decoder = IsolatedImageDecoder()
        let err: ViewerError? = await withCheckedContinuation { c in
            decoder.decodeArchiveEntry(
                generationID: 1, fileHandle: readHandle, descriptorData: encoded, passwordData: nil,
                frameIndex: 0, maxPixelCount: ResourceLimits.defaultPixelCount, maxOutputBytes: ResourceLimits.defaultMaxAnimationStreamBytes
            ) { surface, _, code in
                c.resume(returning: surface != nil ? nil : code.flatMap { ViewerError(rawValue: $0.intValue) })
            }
        }
        #expect(err == .decodeFailed)
    }
}
