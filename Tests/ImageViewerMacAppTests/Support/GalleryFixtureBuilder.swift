import AVFoundation
import Foundation
@testable import ImageViewerCore

/// Runtime fixture builder for `017` MacApp flow tests (mirror of the Core test target helper, `T002`).
/// Creates real files, real symlinks, and real `.zip`/`.cbz` byte streams in a temp directory.
/// No binary blobs are committed; every archive is assembled byte-for-byte here.
enum GalleryFixtureBuilder {
    /// A genuine 1x1 RGBA PNG.
    static let pngBytes: Data = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
    )!

    /// Minimal ISO-BMFF `ftyp` header accepted by `VideoMagicByteSniffer` (`isom`).
    static let mp4Bytes: Data = {
        var d = Data([0x00, 0x00, 0x00, 0x18])
        d.append(contentsOf: Array("ftypisom".utf8))
        d.append(contentsOf: [0x00, 0x00, 0x02, 0x00])
        d.append(contentsOf: Array("isomiso2".utf8))
        return d
    }()

    static func makeTempRoot(_ prefix: String = "iv-017") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath().standardizedFileURL
    }

    @discardableResult
    static func makeFolder(_ name: String, in parent: URL) throws -> URL {
        let url = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    static func writeImage(_ name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try pngBytes.write(to: url)
        return url
    }

    @discardableResult
    static func writeVideo(_ name: String, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try mp4Bytes.write(to: url)
        return url
    }

    /// A short clip that really plays, made at run time so no binary file is added: 30 frames for each second.
    @discardableResult
    static func writeClip(_ name: String, in folder: URL, frames: Int = 15) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 96,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 160, 96, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
            memset(CVPixelBufferGetBaseAddress(buffer), Int32(40 + frame % 200), CVPixelBufferGetDataSize(buffer))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        return url
    }

    @discardableResult
    static func writeArchive(_ name: String, in folder: URL, data: Data) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    // MARK: - ZIP assembly (STORE method)

    static func zip(entries: [(name: String, data: Data)], encrypted: Bool = false) -> Data {
        var archive = Data()
        var cd = Data()
        let flags: UInt16 = 0x0800 | (encrypted ? 0x0001 : 0)

        for entry in entries {
            let nameBytes = Data(entry.name.utf8)
            let offset = UInt32(archive.count)
            let crc = crc32(entry.data)
            appendU32(&archive, 0x0403_4b50)
            appendU16(&archive, 20)
            appendU16(&archive, flags)
            appendU16(&archive, 0)
            appendU16(&archive, 0)
            appendU16(&archive, 0)
            appendU32(&archive, crc)
            appendU32(&archive, UInt32(entry.data.count))
            appendU32(&archive, UInt32(entry.data.count))
            appendU16(&archive, UInt16(nameBytes.count))
            appendU16(&archive, 0)
            archive.append(nameBytes)
            archive.append(entry.data)

            appendU32(&cd, 0x0201_4b50)
            appendU16(&cd, 20)
            appendU16(&cd, 20)
            appendU16(&cd, flags)
            appendU16(&cd, 0)
            appendU16(&cd, 0)
            appendU16(&cd, 0)
            appendU32(&cd, crc)
            appendU32(&cd, UInt32(entry.data.count))
            appendU32(&cd, UInt32(entry.data.count))
            appendU16(&cd, UInt16(nameBytes.count))
            appendU16(&cd, 0)
            appendU16(&cd, 0)
            appendU16(&cd, 0)
            appendU16(&cd, 0)
            appendU32(&cd, 0)
            appendU32(&cd, offset)
            cd.append(nameBytes)
        }

        let cdOffset = UInt32(archive.count)
        archive.append(cd)
        appendU32(&archive, 0x0605_4b50)
        appendU16(&archive, 0)
        appendU16(&archive, 0)
        appendU16(&archive, UInt16(entries.count))
        appendU16(&archive, UInt16(entries.count))
        appendU32(&archive, UInt32(cd.count))
        appendU32(&archive, cdOffset)
        appendU16(&archive, 0)
        return archive
    }

    static func imageZip(pages: [String] = ["p1.png", "p2.png", "p10.png"], encrypted: Bool = false) -> Data {
        zip(entries: pages.map { ($0, pngBytes) }, encrypted: encrypted)
    }

    /// A structurally valid archive with no supported image inside.
    static func emptyZip() -> Data {
        zip(entries: [("readme.txt", Data("hello".utf8))])
    }

    /// A truncated archive whose central directory cannot be located.
    static func corruptZip() -> Data {
        let full = imageZip()
        return full.prefix(full.count / 2)
    }

    // MARK: - Canonical sibling tree

    struct SiblingTree {
        let root: URL
        let parent: URL
        let folderA: URL
        let archiveB: URL
        let archiveC: URL
        let folderD: URL
        let archiveE: URL
        let folderF: URL
        let symlinkS: URL
    }

    /// `root/parent/{A/, B.zip, C.cbz (encrypted), D/ (empty), E.zip (corrupt), F/, S -> A}`
    static func buildSiblingTree() throws -> SiblingTree {
        let root = try makeTempRoot("iv-017-tree")
        let parent = try makeFolder("parent", in: root)
        let a = try makeFolder("A", in: parent)
        try writeImage("a1.png", in: a)
        try writeImage("a2.png", in: a)
        let b = try writeArchive("B.zip", in: parent, data: imageZip())
        let c = try writeArchive("C.cbz", in: parent, data: imageZip(encrypted: true))
        let d = try makeFolder("D", in: parent)
        let e = try writeArchive("E.zip", in: parent, data: corruptZip())
        let f = try makeFolder("F", in: parent)
        try writeVideo("clip.mp4", in: f)
        let s = parent.appendingPathComponent("S")
        try FileManager.default.createSymbolicLink(at: s, withDestinationURL: a)
        return SiblingTree(
            root: root, parent: parent, folderA: a, archiveB: b, archiveC: c,
            folderD: d, archiveE: e, folderF: f, symlinkS: s
        )
    }

    // MARK: - Byte helpers

    private static func appendU16(_ d: inout Data, _ v: UInt16) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
    }

    private static func appendU32(_ d: inout Data, _ v: UInt32) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
            }
        }
        return ~crc
    }
}
