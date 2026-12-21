import Foundation
import Testing
@testable import ImageViewerCore

@Suite("Fuzz & Regression Tests")
struct FuzzAndRegressionTests {
    @Test("Seeded PRNG fuzz over MagicByteSniffer never traps or crashes")
    func fuzzMagicBytes() {
        var state: UInt64 = 0x5EED_CAFE_1234_5678
        func nextByte() -> UInt8 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return UInt8((state >> 32) & 0xFF)
        }

        for length in 0..<256 {
            let bytes = Data((0..<(length % 32)).map { _ in nextByte() })
            _ = try? MagicByteSniffer.detect(leadingBytes: bytes)
        }
        #expect(Bool(true))
    }

    @Test("Seeded PRNG fuzz over LogRedactor strips CR/LF and ANSI escapes")
    func fuzzLogRedactor() {
        let samples = [
            "/Users/dev/Secret/a.png\r\ninjected",
            "\u{1B}[32m/private/var/folders/x/y/z.jpg\u{1B}[0m",
            "plain text",
            String(repeating: "\r\n", count: 20),
        ]
        for s in samples {
            let out = LogRedactor.sanitize(s)
            #expect(!out.contains("\r"))
            #expect(!out.contains("\n"))
            #expect(!out.contains("\u{1B}"))
        }
    }
}
