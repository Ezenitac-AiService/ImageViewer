import CoreGraphics
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerDecoderService

/// What the helper answers for a file, in this process.
func reply(_ url: URL, source: RecognitionSource = .frame(0), limits: ResourceLimits = .default) async throws -> RecognitionReply {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    return try await InProcessRecognitionTransport().recognizeText(generationID: 9, fileHandle: handle, source: source, limits: limits)
}

func withFolder(_ body: (URL) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("iv-ocr-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(folder)
}

/// `019` T062 (FR-013, SC-006, research R10). What needs an answer of the accurate recognition is in `AccurateImageRecognizerTests`.
@Suite("019 Recognizing text (T062)", .serialized)
struct ImageRecognizerTests {
    private typealias Fixture = RecognitionFixtureBuilder
    private let recognizer = ImageRecognizer()

    @Test("Korean comes first in the fixed order: the other way round loses every Korean line without an error")
    func languageOrder() {
        #expect(ImageRecognizer.languages.map(\.minimalIdentifier) == ["ko", "en"])
    }

    @Test("Characters without a place of their own, such as spaces, get the one between their neighbors")
    func gaps() {
        let line = NormalizedQuad(x: 0.1, y: 0.5, width: 0.8, height: 0.1)
        let empty = NormalizedQuad(x: 0, y: 0, width: 0, height: 0)
        func box(_ x: Double, _ width: Double) -> NormalizedQuad { NormalizedQuad(x: x, y: 0.5, width: width, height: 0.1) }
        func rounded(_ value: CGFloat) -> Double { (Double(value) * 1_000).rounded() / 1_000 }
        func edges(_ boxes: [NormalizedQuad]) -> [[Double]] { boxes.map { [rounded($0.bounds.minX), rounded($0.bounds.maxX)] } }
        #expect(edges(ImageRecognizer.fillingGaps([box(0.1, 0.2), empty, box(0.4, 0.1)], in: line)) == [[0.1, 0.3], [0.3, 0.4], [0.4, 0.5]])
        #expect(edges(ImageRecognizer.fillingGaps([nil, box(0.3, 0.2), empty, nil], in: line)) == [[0.1, 0.3], [0.3, 0.5], [0.5, 0.7], [0.7, 0.9]])
        #expect(edges(ImageRecognizer.fillingGaps([nil, nil], in: line)) == [[0.1, 0.5], [0.5, 0.9]])
        #expect(ImageRecognizer.fillingGaps([], in: line).isEmpty)
    }

    // MARK: Through the call of the helper

    @Test("The limits for viewing hold, and a file that is no image gives an error")
    func limitsOfViewing() async throws {
        try await withFolder { folder in
            let url = try Fixture.write(Fixture.blank(CGSize(width: 4_000, height: 3_000)), to: folder.appendingPathComponent("a.png"))
            await #expect(throws: ViewerError.pixelLimitExceeded) { try await reply(url, limits: ResourceLimits(maxPixelCount: 10_000_000)) }
            await #expect(throws: ViewerError.fileTooLarge) { try await reply(url, limits: ResourceLimits(maxCompressedFileBytes: 100)) }
            let text = folder.appendingPathComponent("b.png")
            try Data("not an image at all, only some text".utf8).write(to: text)
            await #expect(throws: (any Error).self) { try await reply(text) }
        }
    }

    @Test("A cancelled recognition ends at once with an error")
    func cancelling() async throws {
        let image = Fixture.page((0..<38).map { Fixture.mixed[$0 % 3] }, size: CGSize(width: 4_000, height: 3_000), fontSize: 48)
        let recognizer = recognizer
        let work = Task { try await recognizer.text(in: image) }
        try await Task.sleep(for: .milliseconds(30))
        let start = ContinuousClock.now
        work.cancel()
        await #expect(throws: (any Error).self) { try await work.value }
        #expect(start.duration(to: .now) < .seconds(2))
    }

    @Test("A picture is read from a reduced copy only when it is very large")
    func sizeForReading() {
        #expect(ImageRecognizer.sizeForReading(width: 12_000, height: 3_000) == CGSize(width: 8_192, height: 2_048))
        #expect(ImageRecognizer.sizeForReading(width: 4_000, height: 3_000) == nil)
    }

    // MARK: Putting tiles together

    private func line(_ text: String, x: Double, y: Double, width: Double = 10, height: Double = 20) -> RecognizedTextLine {
        func quad(_ x: Double, _ width: Double) -> NormalizedQuad { NormalizedQuad(x: x / 1_000, y: y / 1_000, width: width / 1_000, height: height / 1_000) }
        return RecognizedTextLine(text: text, box: quad(x, width * Double(text.count)), characterBoxes: text.indices.map { quad(x + width * Double(text.distance(from: text.startIndex, to: $0)), width) })
    }

    @Test("Two halves of a line meet between words; a word that both cut meets in its middle")
    func stitching() {
        let size = CGSize(width: 1_000, height: 1_000)
        // The end of the first and the beginning of the second are cut words.
        let joined = RecognitionTiles.joined(line("alpha beta gamma del", x: 100, y: 50), line("ta gamma delta end", x: 180, y: 51), size: size)
        #expect(joined.text == "alpha beta gamma delta end" && joined.characterBoxes.count == joined.text.count)
        #expect(abs(joined.box.bounds.minX - 0.1) < 0.001 && abs(joined.box.bounds.maxX - 0.36) < 0.001)
        let word = RecognitionTiles.joined(line("abcdefghijkl", x: 100, y: 50), line("ghijklmnopqr", x: 160, y: 50), size: size)
        #expect(word.text == "abcdefghijklmnopqr")
        // One that contains the other wins.
        #expect(RecognitionTiles.joined(line("alpha beta", x: 100, y: 50), line("beta", x: 160, y: 50), size: size).text == "alpha beta")
        #expect(RecognitionTiles.joined(line("al", x: 100, y: 50), line("alpha beta", x: 100, y: 50), size: size).text == "alpha beta")
    }

    @Test("A line that two tiles, or a tile and the whole picture, have is in the text once, and separate columns stay apart")
    func merging() {
        let tiles = RecognitionTiles(width: 2_000, height: 1_000)  // 1,200 a side: two columns that share 856…1,144
        func at(_ text: String, _ x: Double, _ y: Double, height: Double = 20, slope: Double = 0, of total: Double = 1_000) -> RecognizedTextLine {
            func quad(_ x: Double, _ width: Double) -> NormalizedQuad {
                let (x, y, w, h) = (x / 2_000, y / total, width / 2_000, height / total)
                return NormalizedQuad(topLeft: CGPoint(x: x, y: y), topRight: CGPoint(x: x + w, y: y + slope), bottomRight: CGPoint(x: x + w, y: y + h + slope), bottomLeft: CGPoint(x: x, y: y + h))
            }
            return RecognizedTextLine(text: text, box: quad(x, 10 * Double(text.count)), characterBoxes: text.indices.map { quad(x + 10 * Double(text.distance(from: text.startIndex, to: $0)), 10) })
        }
        func texts(_ whole: [RecognizedTextLine], _ left: [RecognizedTextLine], _ right: [RecognizedTextLine]) -> [String] {
            RecognizedText(lines: tiles.merged(whole: whole, parts: [[left, right]])).lines.map(\.text)
        }
        let hours = "Opening hours: Monday to Friday"
        // The last word alone, a little higher and with an inexact slope.
        #expect(texts([at(hours, 800, 100)], [at(hours, 800, 100)], [at("Friday", 1_050, 97, slope: 0.015)]) == [hours])
        #expect(texts([], [at("alpha beta", 900, 100)], [at("beta go", 960, 98, slope: 0.015)]) == ["alpha beta go"])
        #expect(texts([], [at("left column", 500, 100)], [at("right column", 1_200, 100)]) == ["left column", "right column"])
        #expect(texts([at("only seen as a whole", 100, 300)], [at("tile", 100, 100)], []) == ["tile", "only seen as a whole"])
        // A headline comes from the whole picture; a tile has only a part of it.
        #expect(texts([at("HEADLINE", 900, 100, height: 200)], [at("HEAD", 900, 110, height: 180)], [at("LINE", 940, 110, height: 180)]) == ["HEADLINE"])
        // The lower edge of the upper tile cuts a line, which is whole in the tile below.
        let rows = RecognitionTiles(width: 2_000, height: 2_000)
        let found = rows.merged(whole: [], parts: [[[at("cut", 100, 1_118, height: 24, of: 2_000)], []], [[at("whole line", 100, 1_115, height: 40, of: 2_000)], []]])
        #expect(found.map(\.text) == ["whole line"])
    }

    @Test("Tiles cover the picture, overlap, and stay few", arguments: [(1_200, 800, 1), (1_920, 1_080, 2), (4_000, 3_000, 4), (8_192, 8_192, 25), (8_192, 40, 5)])
    func tiles(width: Int, height: Int, count: Int) {
        let tiles = RecognitionTiles(width: width, height: height)
        #expect(tiles.rows.flatMap(\.self).count == count)
        for row in tiles.rows {
            #expect(row.first?.area.minX == 0 && row.last?.area.maxX == CGFloat(width))
            #expect(Swift.zip(row, row.dropFirst()).allSatisfy { $0.area.maxX - $1.area.minX >= 200 })
        }
        #expect(tiles.rows.first?.first?.area.minY == 0 && tiles.rows.last?.first?.area.maxY == CGFloat(height))
        #expect(Swift.zip(tiles.rows, tiles.rows.dropFirst()).allSatisfy { $0[0].area.maxY - $1[0].area.minY >= 200 })
    }

    // MARK: QR codes (T074, SC-007)

    private static let contents = ["https://example.com/a?b=c&d=%20", "HTTP://EXAMPLE.COM", "javascript:alert(1)", "file:///etc/passwd",
                                   "WIFI:S:home;T:WPA;P:secret;;", "한글 내용입니다", "two\nlines\r\n", "a\u{202E}b\u{200B}c", "tel:112", String(repeating: "0123456789", count: 30)]

    /// Twenty images: turned, small, and with several codes.
    private static var codeImages: [[Fixture.Code]] {
        let angles: [CGFloat] = [0, 90, 180, 270, 30, 45, 75, 12, 5, 60]
        let single = contents.enumerated().map { index, content in [Fixture.Code(content: content, side: 300, degrees: angles[index])] }
        let small = [44, 50, 58, 70, 90].enumerated().map { index, side in [Fixture.Code(content: "https://example.com/\(index)", side: CGFloat(side), degrees: angles[index * 2])] }
        let several = (2...6).map { count in
            (0..<count).map { Fixture.Code(content: "code \($0) of \(count)", center: CGPoint(x: (Double($0 % 3) + 0.5) / 3, y: $0 < 3 ? 0.27 : 0.73), side: 200, degrees: angles[$0]) }
        }
        return single + small + several
    }

    @Test("Codes that are turned, small, or several are read, never with a wrong content")
    func codes() async throws {
        #expect(Self.codeImages.count == 20)
        var (read, all) = (0, 0)
        for codes in Self.codeImages {
            let found = try await ImageRecognizer().codes(in: Fixture.codes(codes)).codes
            all += codes.count
            read += Set(found.map(\.content)).intersection(codes.map(\.content)).count
            #expect(found.count <= codes.count && found.allSatisfy { code in codes.contains { $0.content == code.content } && code.isValid })
            // Each one is where it was drawn.
            for code in found {
                let middle = CGPoint(x: code.box.bounds.midX, y: code.box.bounds.midY)
                #expect(codes.contains { $0.content == code.content && abs($0.center.x - middle.x) < 0.02 && abs($0.center.y - middle.y) < 0.02 })
            }
        }
        #expect(Double(read) >= 0.95 * Double(all), "\(read) of \(all)")
    }

    @Test("Small codes in a large photo are all found, once each", arguments: [(CGFloat(100), CGFloat(30)), (70, 0), (50, 30)])
    func codesInLargePicture(side: CGFloat, degrees: CGFloat) async throws {
        // One lies where the tiles meet.
        let centers = [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.9, y: 0.8)]
        let codes = centers.enumerated().map { Fixture.Code(content: "https://example.com/\($0.offset)", center: $0.element, side: side, degrees: degrees) }
        let found = try await ImageRecognizer().codes(in: Fixture.codes(side == 50 ? [codes[1]] : codes, size: CGSize(width: 4_000, height: 3_000))).codes
        #expect(found.map(\.content).sorted() == (side == 50 ? [codes[1].content] : codes.map(\.content)))
    }

    @Test("Two codes with the same content stay two, from top to bottom; blank and extreme pictures have none")
    func equalAndNoCodes() async throws {
        let same = [CGPoint(x: 0.8, y: 0.3), CGPoint(x: 0.2, y: 0.3), CGPoint(x: 0.2, y: 0.75)].enumerated().map { Fixture.Code(content: $0.offset == 2 ? "last" : "same", center: $0.element, side: 180) }
        let found = try await ImageRecognizer().codes(in: Fixture.codes(same)).codes
        #expect(found.map(\.content) == ["same", "same", "last"] && found[0].box.bounds.midX < found[1].box.bounds.midX)
        for size in [CGSize(width: 640, height: 480), CGSize(width: 1, height: 1), CGSize(width: 9_000, height: 40)] {
            let none = try await ImageRecognizer().codes(in: Fixture.blank(size))
            #expect(none.codes.isEmpty && none.unreadable == 0)
        }
    }

    /// No text in any encoding that Vision knows.
    private static let bytes = Data([0xFF, 0xFE, 0x80, 0x00, 0x9C, 0x41])

    @Test("A code whose content is not text is counted once, alone, beside others, and in a large picture")
    func unreadableCodes() async throws {
        let alone = try await ImageRecognizer().codes(in: Fixture.codes([Fixture.Code(content: "", bytes: Self.bytes)]))
        #expect(alone.codes.isEmpty && alone.unreadable == 1)
        let pair = [Fixture.Code(content: "text", center: CGPoint(x: 0.25, y: 0.5)), Fixture.Code(content: "", center: CGPoint(x: 0.75, y: 0.5), bytes: Self.bytes)]
        let both = try await ImageRecognizer().codes(in: Fixture.codes(pair))
        #expect(both.codes.map(\.content) == ["text"] && both.unreadable == 1)
        // Seen in the whole picture and in several of its parts.
        let large = try await ImageRecognizer().codes(in: Fixture.codes(pair + [Fixture.Code(content: "", bytes: Self.bytes)], size: CGSize(width: 4_000, height: 3_000)))
        #expect(large.codes.map(\.content) == ["text"] && large.unreadable == 2)
    }

    @Test("Through the call of the helper codes arrive unchanged, under the limits for viewing")
    func codeReply() async throws {
        try await withFolder { folder in
            let url = try Fixture.write(Fixture.codes([Fixture.Code(content: Self.contents[7])]), to: folder.appendingPathComponent("code.png"))
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let reply = try await InProcessRecognitionTransport().readCodes(generationID: 5, fileHandle: handle, source: .frame(0), limits: .default)
            #expect(reply.generationID == 5 && reply.codes.map(\.content) == [Self.contents[7]])
            let other = try Fixture.write(Fixture.codes([Fixture.Code(content: "", bytes: Self.bytes)]), to: folder.appendingPathComponent("bytes.png"))
            let otherHandle = try FileHandle(forReadingFrom: other)
            defer { try? otherHandle.close() }
            let unreadable = try await InProcessRecognitionTransport().readCodes(generationID: 6, fileHandle: otherHandle, source: .frame(0), limits: .default)
            #expect(unreadable.codes.isEmpty && unreadable.unreadableCount == 1)
            await #expect(throws: ViewerError.fileTooLarge) {
                try await InProcessRecognitionTransport().readCodes(generationID: 5, fileHandle: handle, source: .frame(0), limits: ResourceLimits(maxCompressedFileBytes: 100))
            }
        }
    }
}
