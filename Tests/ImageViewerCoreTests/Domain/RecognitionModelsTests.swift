import Foundation
import Testing
@testable import ImageViewerCore

/// `019` T061 (data-model §4 `RecognizedTextLine`, `TextSelection`; FR-012–FR-014).
@Suite("019 Recognized text (T061)")
struct RecognitionModelsTests {
    private func line(_ text: String, x: Double, y: Double, width: Double = 0.2, height: Double = 0.05) -> RecognizedTextLine {
        let step = width / Double(max(text.count, 1))
        return RecognizedTextLine(
            text: text, box: NormalizedQuad(x: x, y: y, width: width, height: height),
            characterBoxes: text.indices.enumerated().map { NormalizedQuad(x: x + step * Double($0.offset), y: y, width: step, height: height) }
        )
    }

    private var page: RecognizedText {
        RecognizedText(lines: [line("안녕 하세요", x: 0.1, y: 0.1), line("Hello", x: 0.5, y: 0.11), line("끝", x: 0.1, y: 0.4)])
    }

    // MARK: Reading order

    @Test("Lines are read from top to bottom, and from left to right within a band")
    func readingOrder() {
        let lines = [line("d", x: 0.1, y: 0.50), line("b", x: 0.6, y: 0.10), line("a", x: 0.1, y: 0.115), line("c", x: 0.3, y: 0.30)]
        #expect(RecognizedText(lines: lines).lines.map(\.text) == ["a", "b", "c", "d"])
        #expect(RecognizedText(lines: lines.reversed()).lines.map(\.text) == ["a", "b", "c", "d"])
    }

    @Test("Lines that only touch are two bands, and a tall line does not swallow the lines beside it")
    func bands() {
        let stacked = [line("2", x: 0.1, y: 0.15), line("1", x: 0.5, y: 0.10)]
        #expect(RecognizedText(lines: stacked).lines.map(\.text) == ["1", "2"])
        // A headline over the height of three small lines at its right.
        let mixed = [line("3", x: 0.6, y: 0.22), line("1", x: 0.6, y: 0.10), line("BIG", x: 0.1, y: 0.1, height: 0.17), line("2", x: 0.6, y: 0.16)]
        let order = RecognizedText(lines: mixed).lines.map(\.text)
        #expect(order.filter { $0 != "BIG" } == ["1", "2", "3"])
    }

    // MARK: Selection

    @Test("A selection within a line and across lines gives its text with line breaks, in either direction")
    func selection() {
        let text = page
        let (a, b) = (TextPosition(line: 0, character: 3), TextPosition(line: 0, character: 5))
        #expect(TextSelection(anchor: a, focus: b).text(in: text) == "하세")
        #expect(TextSelection(anchor: b, focus: a).text(in: text) == "하세")
        let across = TextSelection(anchor: TextPosition(line: 0, character: 3), focus: TextPosition(line: 2, character: 1))
        #expect(across.text(in: text) == "하세요\nHello\n끝")
        #expect(across.ranges(in: text).map(\.line) == [0, 1, 2])
        #expect(across.ranges(in: text).map(\.characters) == [3..<6, 0..<5, 0..<1])
        // It ends at the start of a line: that line is not selected, and adds no line break.
        #expect(TextSelection(anchor: a, focus: TextPosition(line: 1, character: 0)).text(in: text) == "하세요")
    }

    @Test("Nothing selected copies everything; Select All selects everything")
    func everything() {
        let text = page
        let empty = TextSelection(anchor: TextPosition(line: 1, character: 2), focus: TextPosition(line: 1, character: 2))
        #expect(empty.isEmpty && empty.ranges(in: text).isEmpty)
        #expect(empty.text(in: text) == "안녕 하세요\nHello\n끝" && text.fullText == empty.text(in: text))
        let all = TextSelection.all(of: text)
        #expect(!all.isEmpty && all.text(in: text) == text.fullText)
        #expect(TextSelection.all(of: RecognizedText(lines: [])).text(in: RecognizedText(lines: [])) == "")
    }

    @Test("Characters of several code points stay whole, and positions outside the text are pulled in")
    func wholeCharacters() {
        let text = RecognizedText(lines: [line("👨‍👩‍👧e\u{301}가", x: 0.1, y: 0.1)])
        #expect(text.lines[0].text.count == 3)
        #expect(TextSelection(anchor: TextPosition(line: 0, character: 0), focus: TextPosition(line: 0, character: 1)).text(in: text) == "👨‍👩‍👧")
        let far = TextSelection(anchor: TextPosition(line: -3, character: -1), focus: TextPosition(line: 9, character: 99))
        #expect(far.text(in: text) == text.fullText)
    }

    @Test("A point selects the nearest character, also between and beside the lines")
    func hitTest() {
        let text = page
        // "안녕 하세요" has 6 characters over 0.1…0.3.
        #expect(text.position(at: CGPoint(x: 0.10, y: 0.12)) == TextPosition(line: 0, character: 0))
        #expect(text.position(at: CGPoint(x: 0.17, y: 0.12)) == TextPosition(line: 0, character: 2))
        #expect(text.position(at: CGPoint(x: 0.35, y: 0.12)) == TextPosition(line: 0, character: 6))
        #expect(text.position(at: CGPoint(x: 0.95, y: 0.12)) == TextPosition(line: 1, character: 5))
        #expect(text.position(at: CGPoint(x: 0.0, y: 0.95)) == TextPosition(line: 2, character: 0))
        #expect(RecognizedText(lines: []).position(at: .zero) == nil)
    }

    // MARK: Limits and untrusted replies

    @Test("Everything beyond the limits is cut, and the result says so")
    func limits() {
        let many = (0..<2_005).map { line("x", x: 0.1, y: Double($0) / 3_000, height: 0.0002) }
        let cut = RecognizedText(lines: many)
        #expect(cut.lines.count == 2_000 && cut.isShortened)
        let long = RecognizedText(lines: [line(String(repeating: "가", count: 1_200), x: 0, y: 0, width: 1)])
        #expect(long.lines[0].text.count == 1_000 && long.lines[0].characterBoxes.count == 1_000 && long.isShortened)
        // 400 lines of 1,000 three-byte characters are more than 256 KB.
        let heavy = RecognizedText(lines: (0..<400).map { line(String(repeating: "가", count: 1_000), x: 0, y: Double($0) / 500, width: 1, height: 0.001) })
        #expect(heavy.isShortened && heavy.fullText.utf8.count <= 256 * 1_024 && heavy.lines.count > 50)
        #expect(!page.isShortened)
    }

    @Test("A reply with a box that is not finite, outside the image, or without its characters is refused as a whole",
          arguments: [Double.nan, .infinity, -0.01, 1.01])
    func invalidBoxes(value: Double) {
        #expect(page.isValid)
        var bad = line("ab", x: 0.1, y: 0.1)
        bad.box.topLeft.x = value
        #expect(!RecognizedText(lines: [line("ok", x: 0.1, y: 0.3), bad]).isValid)
        var badCharacter = line("ab", x: 0.1, y: 0.1)
        badCharacter.characterBoxes[1].bottomRight.y = value
        #expect(!RecognizedText(lines: [badCharacter]).isValid)
    }

    @Test("A reply with a wrong number of character boxes, an empty line, or a line break is refused")
    func invalidLines() {
        var short = line("abc", x: 0.1, y: 0.1)
        short.characterBoxes.removeLast()
        #expect(!RecognizedText(lines: [short]).isValid)
        #expect(!RecognizedText(lines: [line("", x: 0.1, y: 0.1)]).isValid)
        #expect(!RecognizedText(lines: [line("a\nb", x: 0.1, y: 0.1)]).isValid)
    }

    @Test("Encoding and decoding keeps everything; a decoded reply above the limits is refused, not cut")
    func coding() throws {
        let copy = try JSONDecoder().decode(RecognizedText.self, from: JSONEncoder().encode(page))
        #expect(copy.fullText == page.fullText && copy.isValid && copy.lines.map(\.characterBoxes.count) == page.lines.map(\.characterBoxes.count))
        // Places keep six decimals, and a second time changes nothing.
        #expect(zip(copy.lines, page.lines).allSatisfy { abs($0.box.bounds.maxX - $1.box.bounds.maxX) < 0.000_002 })
        #expect(try JSONDecoder().decode(RecognizedText.self, from: JSONEncoder().encode(copy)) == copy)
        struct Raw: Encodable { let lines: [RecognizedTextLine]; let isShortened = false }
        let many = try JSONEncoder().encode(Raw(lines: (0..<2_001).map { _ in line("x", x: 0.1, y: 0.1) }))
        #expect(try !JSONDecoder().decode(RecognizedText.self, from: many).isValid)
        let long = try JSONEncoder().encode(Raw(lines: [line(String(repeating: "x", count: 1_001), x: 0, y: 0, width: 1)]))
        #expect(try !JSONDecoder().decode(RecognizedText.self, from: long).isValid)
    }
}
