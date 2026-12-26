import Foundation
import Testing
@testable import ImageViewerCore

@Suite("MagicByteSniffer — WebP Sub-Chunk Hardening (021)")
struct MagicByteSnifferWebPTests {
    @Test("Accepts valid RIFF/WEBP headers with VP8 , VP8L, and VP8X chunks")
    func acceptsLegalWebPChunks() throws {
        for chunk in ["VP8 ", "VP8L", "VP8X"] {
            let bytes = Data("RIFF\u{00}\u{00}\u{00}\u{00}WEBP\(chunk)".utf8)
            #expect(try MagicByteSniffer.detect(leadingBytes: bytes) == .webp)
        }
    }

    @Test("Rejects bare 12-byte RIFF/WEBP stubs and unknown or truncated chunks")
    func rejectsStubsAndUnknownChunks() {
        let bare = Data("RIFF\u{00}\u{00}\u{00}\u{00}WEBP".utf8)
        let truncated = Data("RIFF\u{00}\u{00}\u{00}\u{00}WEBPVP8".utf8)
        let unknownChunk = Data("RIFF\u{00}\u{00}\u{00}\u{00}WEBPJUNK".utf8)
        let aviChunk = Data("RIFF\u{00}\u{00}\u{00}\u{00}AVI LIST".utf8)

        for sample in [bare, truncated, unknownChunk, aviChunk] {
            #expect(throws: ViewerError.unsupportedFormat) {
                try MagicByteSniffer.detect(leadingBytes: sample)
            }
        }
    }

    @Test("Rejects scriptable payloads spoofed as WebP")
    func rejectsSpoofedScriptablePayloads() {
        let samples = [
            "<svg xmlns='http://www.w3.org/2000/svg'></svg>",
            "<?xml version='1.0'?><root/>",
            "<!DOCTYPE html><html></html>",
            "%PDF-1.7\n",
        ]
        for sample in samples {
            #expect(throws: ViewerError.spoofedOrScriptablePayload) {
                try MagicByteSniffer.detect(leadingBytes: Data(sample.utf8))
            }
        }
    }
}
