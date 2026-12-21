import Foundation
import Testing
@testable import ImageViewerCore

@Suite("LogRedactor Security Tests")
struct LogRedactorTests {
    @Test("Redacts full host paths and keeps only basename")
    func redactsHostPaths() {
        let message = "Failed reading /Users/alice/Private/Photos/vacation.png"
        let redacted = LogRedactor.sanitize(message)
        #expect(!redacted.contains("/Users/alice"))
        #expect(redacted.contains("<redacted>/vacation.png"))
    }

    @Test("Strips CR/LF and ANSI control characters against log injection")
    func stripsControlChars() {
        let raw = "ok\r\nFAKE_LOG: admin\u{1B}[31mALERT\u{1B}[0m\n"
        let sanitized = LogRedactor.sanitize(raw)
        #expect(!sanitized.contains("\r"))
        #expect(!sanitized.contains("\n"))
        #expect(!sanitized.contains("\u{1B}"))
    }
}
