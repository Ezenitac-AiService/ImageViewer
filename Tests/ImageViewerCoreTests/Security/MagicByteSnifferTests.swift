import Foundation
import Testing
@testable import ImageViewerCore

@Suite("MagicByteSniffer Security Tests")
struct MagicByteSnifferTests {
    @Test("Detects valid raster magic signatures")
    func detectsValidSignatures() throws {
        #expect(try MagicByteSniffer.detect(leadingBytes: Data([0xFF, 0xD8, 0xFF, 0xE0])) == .jpeg)
        #expect(try MagicByteSniffer.detect(leadingBytes: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) == .png)
        #expect(try MagicByteSniffer.detect(leadingBytes: Data("GIF89a".utf8)) == .gif)
        #expect(try MagicByteSniffer.detect(leadingBytes: Data([0x42, 0x4D, 0x00, 0x00])) == .bmp)
        #expect(try MagicByteSniffer.detect(leadingBytes: Data([0x49, 0x49, 0x2A, 0x00])) == .tiff)
        #expect(try MagicByteSniffer.detect(leadingBytes: Data([0x4D, 0x4D, 0x00, 0x2A])) == .tiff)
        #expect(try MagicByteSniffer.detect(leadingBytes: Data([0x00, 0x00, 0x01, 0x00])) == .ico)

        let webp = Data("RIFF\u{00}\u{00}\u{00}\u{00}WEBPVP8 ".utf8)
        #expect(try MagicByteSniffer.detect(leadingBytes: webp) == .webp)

        let heic = Data([0x00, 0x00, 0x00, 0x18] + Array("ftypheic".utf8))
        #expect(try MagicByteSniffer.detect(leadingBytes: heic) == .heic)

        let heics = Data([0x00, 0x00, 0x00, 0x18] + Array("ftypheix".utf8))
        #expect(try MagicByteSniffer.detect(leadingBytes: heics) == .heic)

        let heisSeq = Data([0x00, 0x00, 0x00, 0x18] + Array("ftypmsf1".utf8))
        #expect(try MagicByteSniffer.detect(leadingBytes: heisSeq) == .heics)

        let avif = Data([0x00, 0x00, 0x00, 0x1C] + Array("ftypavif".utf8))
        #expect(try MagicByteSniffer.detect(leadingBytes: avif) == .avif)
    }

    @Test("Rejects disguised scriptable and document payloads", arguments: [
        "<svg xmlns='http://www.w3.org/2000/svg'></svg>",
        "<?xml version='1.0'?><svg></svg>",
        "%PDF-1.7\n1 0 obj",
        "%!PS-Adobe-3.0",
        "<!DOCTYPE html><html><body>hi</body></html>",
        "<html><script>alert(1)</script></html>",
        "push graphic-context\nviewbox 0 0 100 100",
    ])
    func rejectsScriptablePayloads(payload: String) {
        #expect(throws: ViewerError.spoofedOrScriptablePayload) {
            _ = try MagicByteSniffer.detect(leadingBytes: Data(payload.utf8))
        }
    }

    @Test("Fails closed on empty or truncated headers")
    func rejectsEmptyOrUnknownHeaders() {
        #expect(throws: ViewerError.unsupportedFormat) {
            _ = try MagicByteSniffer.detect(leadingBytes: Data())
        }
        #expect(throws: ViewerError.unsupportedFormat) {
            _ = try MagicByteSniffer.detect(leadingBytes: Data([0x01, 0x02, 0x03]))
        }
    }
}
