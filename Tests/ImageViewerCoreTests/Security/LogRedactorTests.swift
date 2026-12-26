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

    // MARK: `019` T144 (FR-027 (f), contract C4)

    @Test("No folder of a path stays, whatever its letters and whatever stands before it", arguments: [
        ("/Users/홍길동/a.png", "<redacted>/a.png"),
        ("/Users/alice/내 사진/a b.png", "<redacted>/a b.png"),
        ("Failed: /Volumes/외장 디스크/사진/a.png", "Failed: <redacted>/a.png"),
        ("“/Users/홍길동/a.png” is gone", "“<redacted>/a.png” is gone"),
        ("'/Users/홍길동/a.png'", "'<redacted>/a.png'"),
        ("(/Users/홍길동/a.png)", "(<redacted>/a.png)"),
        ("file:///Users/홍길동/a.png", "file:<redacted>/a.png"),
        ("/Users/홍길동/a.png and /Users/홍길동/b.png", "<redacted>/b.png"),
        ("x\n/Users/홍길동/a.png", "x<redacted>/a.png"),
        ("x\t/Users/홍길동/a.png", "x<redacted>/a.png"),
        ("x,/Users/홍길동/a.png", "x,<redacted>/a.png"),
        ("x—/Users/홍길동/a.png", "x—<redacted>/a.png"),
        ("x\u{1B}[31m/Users/홍길동/a.png\u{1B}[0m", "x<redacted>/a.png"),
        ("x\u{202E}/Users/홍길동/a.png", "x<redacted>/a.png"),
        ("/\nUsers/홍길동/a.png", "<redacted>/a.png"),
        ("Failed/Users/alice/a.png", "Failed<redacted>/a.png"),
        ("경로/Users/홍길동/비밀/a.png", "경로<redacted>/a.png"),
        ("Failed./Volumes/외장 디스크/a.png", "Failed.<redacted>/a.png"),
        ("(x)/private/var/홍길동/a.png", "(x)/private<redacted>/a.png"),
        ("x/Us\u{1B}[31mers/홍길동/a.png", "x<redacted>/a.png"),
        ("x/\u{1B}[0mUsers/홍길동/a.png", "x<redacted>/a.png"),
        ("x→/USERS/홍길동/a.png", "x→<redacted>/a.png"),
        ("x//Users/홍길동/a.png", "x/<redacted>/a.png"),
        ("x。/Us\u{202E}ers/홍길동/a.png", "x。<redacted>/a.png"),
        ("x\u{1B}[?25l/Users/홍길동/a.png", "x[?25l<redacted>/a.png"),
    ])
    func removesEveryFolder(message: String, expected: String) {
        let once = LogRedactor.sanitize(message)
        #expect(once == expected)
        #expect(LogRedactor.sanitize(once) == once)
    }

    @Test("Characters that break a line or turn the order around are removed", arguments: [
        0x00...0x1F, 0x7F...0x9F, 0x2028...0x2029, 0x202A...0x202E, 0x2066...0x2069,
    ])
    func removesCharacters(range: ClosedRange<UInt32>) throws {
        for value in range where value != 0x1B {
            let character = Character(try #require(Unicode.Scalar(value)))
            #expect(LogRedactor.sanitize("a\(character)b") == "ab", "U+\(String(value, radix: 16))")
        }
        #expect(LogRedactor.sanitize("a\u{1B}b") == "ab")
    }

    @Test("What is no path and belongs to a script or an emoji stays", arguments: [
        "3 / 10", "1/2", "사진/여름 휴가/a.png", "가족 👨‍👩‍👧/여름 ☀️/a.png", "한글 이름.png", "صورة\u{200F}.png", "a\u{200E}b", "/a.png",
        "The name can’t contain “/” or “:”.", "여행 (2024)/부산!/a.png", "사진/Users 모음/a.png", "여행/Home/여름/a.png", "사진/Library/가을/a.png",
    ])
    func keeps(message: String) { #expect(LogRedactor.sanitize(message) == message) }

    @Test("A long message of slashes ends soon", arguments: [" /가", "/a", "/", " /", "\u{1B}[", "a /b", "a/Users", "a/\n\n\n\n"])
    func isFast(part: String) {
        let message = String(repeating: part, count: 100_000 / part.utf8.count)
        #expect(ContinuousClock().measure { _ = LogRedactor.sanitize(message) } < .seconds(1))
    }
}
