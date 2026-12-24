import CoreGraphics
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerDecoderService

/// `019` T062 (FR-013, SC-006, research R10) with the real recognition of macOS.
@Suite("019 Recognizing text (T062)", .serialized)
struct ImageRecognizerTests {
    private typealias Fixture = RecognitionFixtureBuilder
    private let recognizer = ImageRecognizer()

    @Test("Korean, English, and both in one image are read without choosing a language",
          arguments: [Fixture.korean, Fixture.english, Fixture.mixed, Fixture.english + Fixture.korean])
    func languages(lines: [String]) async throws {
        let text = try await recognizer.text(in: Fixture.page(lines))
        #expect(text.isValid && !text.isShortened)
        #expect(Fixture.accuracy(text.fullText, lines.joined(separator: "\n")) >= 0.95, "\(text.fullText)")
    }

    @Test("Korean comes first in the fixed order: the other way round loses every Korean line without an error")
    func languageOrder() {
        #expect(ImageRecognizer.languages.map(\.minimalIdentifier) == ["ko", "en"])
    }

    @Test("Lines and characters are where they are on the image, from the top left corner")
    func places() async throws {
        let text = try await recognizer.text(in: Fixture.page(Fixture.english))
        try #require(text.lines.count == 3)
        for (index, line) in text.lines.enumerated() {
            // Baselines are at 1/4, 2/4, and 3/4 of the height; the text starts 60 of 1,400 pixels from the left.
            let bounds = line.box.bounds
            #expect(abs(bounds.maxY - Double(index + 1) / 4) < 0.05 && abs(bounds.minX - 60.0 / 1_400) < 0.02, "\(bounds)")
            #expect(line.characterBoxes.count == line.text.count)
            #expect(line.characterBoxes.first!.bounds.minX < line.characterBoxes.last!.bounds.minX)
            #expect(line.characterBoxes.allSatisfy { bounds.insetBy(dx: -0.02, dy: -0.02).contains($0.bounds) })
        }
    }

    @Test("Characters without a place of their own, such as spaces, get the one between their neighbors")
    func gaps() {
        let line = NormalizedQuad(x: 0.1, y: 0.5, width: 0.8, height: 0.1), empty = NormalizedQuad(x: 0, y: 0, width: 0, height: 0)
        func box(_ x: Double, _ width: Double) -> NormalizedQuad { NormalizedQuad(x: x, y: 0.5, width: width, height: 0.1) }
        func rounded(_ value: CGFloat) -> Double { (Double(value) * 1_000).rounded() / 1_000 }
        func edges(_ boxes: [NormalizedQuad]) -> [[Double]] { boxes.map { [rounded($0.bounds.minX), rounded($0.bounds.maxX)] } }
        #expect(edges(ImageRecognizer.fillingGaps([box(0.1, 0.2), empty, box(0.4, 0.1)], in: line)) == [[0.1, 0.3], [0.3, 0.4], [0.4, 0.5]])
        #expect(edges(ImageRecognizer.fillingGaps([nil, box(0.3, 0.2), empty, nil], in: line)) == [[0.1, 0.3], [0.3, 0.5], [0.5, 0.7], [0.7, 0.9]])
        #expect(edges(ImageRecognizer.fillingGaps([nil, nil], in: line)) == [[0.1, 0.5], [0.5, 0.9]])
        #expect(ImageRecognizer.fillingGaps([], in: line).isEmpty)
    }

    @Test("Blank images and extreme sizes give no text and do not crash",
          arguments: [CGSize(width: 640, height: 480), CGSize(width: 1, height: 1), CGSize(width: 2, height: 3_000), CGSize(width: 30_000, height: 40)])
    func nothingToRead(size: CGSize) async throws {
        let text = try await recognizer.text(in: Fixture.blank(size))
        #expect(text.lines.isEmpty && text.isValid)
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

    @Test("A very large picture is read from a reduced copy, with the text at its place")
    func reducedCopy() async throws {
        let size = CGSize(width: 12_000, height: 3_000)
        #expect(ImageRecognizer.sizeForReading(width: 12_000, height: 3_000) == CGSize(width: 8_192, height: 2_048))
        #expect(ImageRecognizer.sizeForReading(width: 4_000, height: 3_000) == nil)
        let text = try await recognizer.text(in: Fixture.page(["Reduced copy 축소"], size: size, fontSize: 300))
        #expect(Fixture.accuracy(text.fullText, "Reduced copy 축소") >= 0.9, "\(text.fullText)")
        #expect(text.lines.first.map { abs($0.box.bounds.minX - 60.0 / 12_000) < 0.02 } == true)
    }
}
