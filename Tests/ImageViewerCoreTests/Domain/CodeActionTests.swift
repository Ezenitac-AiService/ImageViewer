import CoreGraphics
import Foundation
import Testing
@testable import ImageViewerCore

/// `019` T073 (contract C9, FR-016–FR-018, SC-008).
@Suite("019 What a QR code offers (T073)")
struct CodeActionTests {
    private func code(_ content: String) -> RecognizedCode { RecognizedCode(content: content, box: NormalizedQuad(x: 0.1, y: 0.1, width: 0.2, height: 0.2)) }

    @Test("Web addresses with a host can be opened, with the host in its encoded form", arguments: [
        ("https://example.com/a", "https://example.com/a", "example.com"),
        ("HTTP://EXAMPLE.COM", nil, "example.com"),
        ("https://example.com:8443/a?b=c#d", "https://example.com:8443/a?b=c#d", "example.com"),
        ("http://[::ffff:127.0.0.1]/", "http://[::ffff:127.0.0.1]/", "[::ffff:127.0.0.1]"),
        ("https://[::1]/a", "https://[::1]/a", "[::1]"),
        ("https://example.com/한글?q=값", "https://example.com/%ED%95%9C%EA%B8%80?q=%EA%B0%92", "example.com"),
        // Ordinary IPv4 addresses, and names that only look a little like numbers (T174).
        ("http://127.0.0.1/", "http://127.0.0.1/", "127.0.0.1"), ("http://255.255.255.255:80/a", nil, "255.255.255.255"),
        ("http://example.com./", "http://example.com./", "example.com."), ("http://1.example/", nil, "1.example"),
        ("http://0x7f.example.com/", nil, "0x7f.example.com"), ("http://1.2.3.4a/", nil, "1.2.3.4a"), ("http://0xg/", nil, "0xg"),
        ("http://[::ffff:7f00:1]/", nil, "[::ffff:7f00:1]"),
        // Cyrillic letters that look like Latin ones.
        ("https://аррӏе.com/", "https://xn--80ak6aa92e.com/", "xn--80ak6aa92e.com"),
    ] as [(String, String?, String)])
    func web(content: String, address: String?, host: String) throws {
        guard case .web(let url, let shown) = CodeAction.classify(content) else { return #expect(Bool(false), "\(content) is a web address") }
        #expect(shown.lowercased() == host)
        if let address { #expect(url.absoluteString == address) }
        #expect(url.absoluteString.allSatisfy { $0.isASCII })
    }

    @Test("Everything else is text only", arguments: [
        "", "hello", "example.com", "www.example.com", "https:///path", "https://", "http:", "https:example.com", "//example.com",
        "https://user:pw@example.com", "https://user@example.com", "https://@example.com", "https://good.com\\@evil.com", "https://example.com/a\\b", "https://evil.com\\.good.com",
        "https://%65vil.com", "https://good.com%2f.evil.com", "https://.", "javascript:alert(1)", "JavaScript:alert(1)", "file:///etc/passwd",
        "data:text/html,hi", "tel:112", "mailto:a@example.com", "imageviewer://open", "x-apple.systempreferences:", "WIFI:S:home;T:WPA;P:secret;;",
        // Not one valid address as a whole.
        " https://example.com", "https://example.com ", "https://example.com\n", "https://example.com/a b", "https://example.com\nhttps://evil.com",
        "https://example.com/\u{202E}moc.live", "https://exam\u{200B}ple.com", "https://example.com/\u{0}", "https://example.com/\t",
        // A number in disguise, which a browser reads as an address (T174).
        "http://2130706433/", "http://2130706433./", "http://0x7f000001", "http://0X7F000001/", "http://0177.0.0.1/", "http://127.1/", "http://127.1./",
        "http://127.0.0.1./", "http://127.0.0.01/", "http://127.0.0.256/", "http://127.0.0.0x1/", "http://1.2.3.4.5/", "http://example.1/",
        "http://example.0x/", "http://１２７.1/", "http://0/", "http://00.0.0.0/", "http://1.1.1.99999999999999999999/",
        "javascript://example.com/%0Aalert(1)", "view-source:https://example.com",
    ])
    func textOnly(content: String) {
        #expect(CodeAction.classify(content) == .textOnly)
    }

    @Test("Control and direction characters are visible on the screen; the content stays as it is")
    func display() {
        let content = "a\nb\r\nc\td\u{202E}e\u{200B}f\u{0}g\u{2066}h\u{7F}"
        #expect(code(content).displayContent == "a↵b↵c⇥d⟨U+202E⟩e⟨U+200B⟩f⟨U+0000⟩g⟨U+2066⟩h⟨U+007F⟩")
        #expect(code(content).content == content)
        #expect(code("한글 👩‍👩‍👧 ❤️ é").displayContent == "한글 👩‍👩‍👧 ❤️ é")
    }

    @Test("A very long content is shortened on the screen only, also when one character is endless")
    func long() {
        let content = String(repeating: "가", count: 10_000)
        #expect(code(content).displayContent.count == 4_096 && code(content).displayContent.hasSuffix("…") && code(content).content == content)
        #expect(code(String(repeating: "a", count: 4_096)).displayContent == String(repeating: "a", count: 4_096))
        #expect(code("a" + String(repeating: "\u{301}", count: 50_000)).displayContent.unicodeScalars.count <= 4_097)
        #expect(code(String(repeating: "\u{202E}", count: 5_000)).displayContent.count <= 4_096)
    }

    @Test("A reply with codes is checked as a whole")
    func reply() throws {
        let good = code("https://example.com")
        let box = good.box
        let reply = RecognizedCodesReply(generationID: 7, codes: [good, code("text\n")])
        let data = try reply.encoded()
        let read = try #require(RecognizedCodesReply(data: data))
        #expect(read.generationID == 7 && read.codes.map(\.content) == reply.codes.map(\.content))
        let bad: [[RecognizedCode]] = [
            [good, code("")], [good, RecognizedCode(content: "a", box: NormalizedQuad(x: 0.9, y: 0.1, width: 0.2, height: 0.1))],
            [good, code(String(repeating: "a", count: RecognizedCode.maxBytes + 1))], Array(repeating: good, count: RecognizedCode.maxCodes + 1),
        ]
        for codes in bad {
            let data = try RecognizedCodesReply(generationID: 7, codes: codes).encoded()
            #expect(RecognizedCodesReply(data: data) == nil)
        }
        #expect(RecognizedCodesReply(data: Data("{}".utf8)) == nil && box.isValid)
        let many = Array(repeating: good, count: RecognizedCode.maxCodes - 2)
        for (codes, unreadable, isGood) in [([], 1, true), ([good], 1, true), ([], 100, true), (many, 2, true), (many, 3, false), ([], 101, false), ([good], -1, false), ([], Int.max, false), ([good], Int.max, false)] {
            let data = try RecognizedCodesReply(generationID: 7, codes: codes, unreadableCount: unreadable).encoded()
            #expect(RecognizedCodesReply(data: data)?.unreadableCount == (isGood ? unreadable : nil), "\(codes.count) and \(unreadable)")
        }
        // An answer that says nothing about them is broken as well.
        #expect(RecognizedCodesReply(data: Data(#"{"generationID":7,"codes":[]}"#.utf8)) == nil)
        #expect(RecognizedCodesReply(data: Data(count: RecognizedCodesReply.maxBytes + 1)) == nil)
    }
}
