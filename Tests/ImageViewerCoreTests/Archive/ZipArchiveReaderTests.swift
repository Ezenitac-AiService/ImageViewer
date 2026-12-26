import Foundation
import Testing
@testable import ImageViewerCore

@Suite("012 ZipArchiveReader Security & Parsing Tests")
struct ZipArchiveReaderTests {
    private func buildMinimalStoreZip(entries: [(name: String, data: Data, lfhExtra: Data)]) -> Data {
        var archive = Data()
        var cd = Data()

        func appendU16(_ d: inout Data, _ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
        }
        func appendU32(_ d: inout Data, _ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
        }

        for entry in entries {
            let nameBytes = Data(entry.name.utf8)
            let offset = UInt32(archive.count)

            // Local File Header (`0x04034b50`) with arbitrary extra field (`Z1`)
            appendU32(&archive, 0x0403_4b50)
            appendU16(&archive, 20)
            appendU16(&archive, 0x0800) // UTF-8
            appendU16(&archive, 0)      // STORE
            appendU16(&archive, 0)
            appendU16(&archive, 0)
            appendU32(&archive, 0)      // crc32 unused for STORE test
            appendU32(&archive, UInt32(entry.data.count))
            appendU32(&archive, UInt32(entry.data.count))
            appendU16(&archive, UInt16(nameBytes.count))
            appendU16(&archive, UInt16(entry.lfhExtra.count))
            archive.append(nameBytes)
            archive.append(entry.lfhExtra)
            archive.append(entry.data)

            // Central Directory Header (`0x02014b50`) with 0 extra field bytes
            appendU32(&cd, 0x0201_4b50)
            appendU16(&cd, 20)
            appendU16(&cd, 20)
            appendU16(&cd, 0x0800)
            appendU16(&cd, 0)
            appendU16(&cd, 0)
            appendU16(&cd, 0)
            appendU32(&cd, 0)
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

        // End of Central Directory (`0x06054b50`)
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

    @Test("Indexes valid images in natural order, skips Zip Slip / __MACOSX / .txt, and honors LFH extra length (Z1)")
    func indexesAndExtractsSafely() throws {
        let img1 = Data([0x89, 0x50, 0x4E, 0x47, 0x01])
        let img2 = Data([0x89, 0x50, 0x4E, 0x47, 0x02])
        let zip = buildMinimalStoreZip(entries: [
            ("../evil.png", Data([1, 2, 3]), Data()),
            ("__MACOSX/._page1.png", Data([1, 2, 3]), Data()),
            ("notes.txt", Data("hello".utf8), Data()),
            ("page10.png", img2, Data([0xAA, 0xBB, 0xCC, 0xDD])),
            ("page2.png", img1, Data([0x11, 0x22])),
        ])

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("zip-test-\(UUID().uuidString).cbz")
        try zip.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let fh = try FileHandle(forReadingFrom: tmp)
        defer { try? fh.close() }

        let result = try ZipArchiveReader.indexArchive(fileHandle: fh)
        #expect(result.entries.map(\.id) == ["page2.png", "page10.png"])
        #expect(!result.hasEncryptedEntries)

        let extracted1 = try ZipArchiveReader.extractEntryData(fileHandle: fh, descriptor: result.entries[0])
        let extracted2 = try ZipArchiveReader.extractEntryData(fileHandle: fh, descriptor: result.entries[1])
        #expect(extracted1 == img1)
        #expect(extracted2 == img2)
    }

    @Test("Rejects corrupt/truncated archive safely")
    func rejectsCorruptArchive() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("bad-\(UUID().uuidString).zip")
        try Data([0x00, 0x01, 0x02, 0x03]).write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let fh = try FileHandle(forReadingFrom: tmp)
        defer { try? fh.close() }

        #expect(throws: ArchiveError.corruptArchive) {
            _ = try ZipArchiveReader.indexArchive(fileHandle: fh)
        }
    }
}
