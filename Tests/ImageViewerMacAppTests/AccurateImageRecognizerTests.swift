import CoreGraphics
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerDecoderService

/// `019` T062 (FR-013, SC-006, research R10) with the real recognition of macOS.
/// GitHub leaves this suite out, because macOS cannot prepare the accurate recognition on its image (T135, R17, Constitution
/// "Tests of the real text recognition"). The local full run needs all of them. The governance check names each test, so a
/// test that needs no answer of the recognition belongs in `ImageRecognizerTests`.
@Suite("019 Recognizing text with the accurate recognition of macOS (T062)", .serialized)
struct AccurateImageRecognizerTests {
    private typealias Fixture = RecognitionFixtureBuilder
    private let recognizer = ImageRecognizer()

    @Test("Korean, English, and both in one image are read without choosing a language",
          arguments: [Fixture.korean, Fixture.english, Fixture.mixed, Fixture.english + Fixture.korean])
    func languages(lines: [String]) async throws {
        let text = try await recognizer.text(in: Fixture.page(lines))
        #expect(text.isValid && !text.isShortened)
        #expect(Fixture.accuracy(text.fullText, lines.joined(separator: "\n")) >= 0.95, "\(text.fullText)")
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

    @Test("A photo that the camera stored turned is read upright, with places on the picture as it is shown")
    func turnedPhoto() async throws {
        try await withFolder { folder in
            let page = Fixture.page(Fixture.english)
            let url = try Fixture.write(Fixture.turnedLeft(page), to: folder.appendingPathComponent("turned.jpg"), orientation: .right)
            let reply = try await reply(url)
            #expect(reply.generationID == 9)
            #expect(Fixture.accuracy(reply.text.fullText, Fixture.english.joined(separator: "\n")) >= 0.95, "\(reply.text.fullText)")
            #expect(reply.text.lines.map { ($0.box.bounds.maxY * 4).rounded() } == [1, 2, 3])
        }
    }

    @Test("Images in a plain and an encrypted archive are read as well")
    func archives() async throws {
        try await withFolder { folder in
            try Fixture.write(Fixture.page(Fixture.mixed), to: folder.appendingPathComponent("a.png"))
            for password in [nil, "pass 1"] as [String?] {
                let archive = folder.appendingPathComponent(password == nil ? "plain.zip" : "locked.zip")
                try Self.zip("a.png", in: folder, to: archive, password: password)
                let handle = try FileHandle(forReadingFrom: archive)
                defer { try? handle.close() }
                let entry = try #require(try ZipArchiveReader.indexArchive(fileHandle: handle, maxEntries: 10, sortMode: .windowsCompatible).entries.first)
                let reply = try await reply(archive, source: .archiveEntry(entry, password: password.map { Data($0.utf8) }))
                #expect(Fixture.accuracy(reply.text.fullText, Fixture.mixed.joined(separator: "\n")) >= 0.95, "\(reply.text.fullText)")
            }
        }
    }

    /// Info-ZIP of macOS, as it makes real encrypted archives.
    private static func zip(_ name: String, in folder: URL, to archive: URL, password: String?) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = folder
        process.arguments = ["-q"] + (password.map { ["-P", $0] } ?? []) + [archive.path, name]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
    }

    @Test("Blank images and extreme sizes give no text and do not crash",
          arguments: [CGSize(width: 640, height: 480), CGSize(width: 1, height: 1), CGSize(width: 2, height: 3_000), CGSize(width: 30_000, height: 40)])
    func nothingToRead(size: CGSize) async throws {
        let text = try await recognizer.text(in: Fixture.blank(size))
        #expect(text.lines.isEmpty && text.isValid)
    }

    @Test("A very large picture is read from a reduced copy, with the text at its place")
    func reducedCopy() async throws {
        let size = CGSize(width: 12_000, height: 3_000)
        let text = try await recognizer.text(in: Fixture.page(["Reduced copy 축소"], size: size, fontSize: 300))
        #expect(Fixture.accuracy(text.fullText, "Reduced copy 축소") >= 0.9, "\(text.fullText)")
        #expect(text.lines.first.map { abs($0.box.bounds.minX - 60.0 / 12_000) < 0.02 } == true)
    }

    // MARK: Small text in large pictures (R10)

    /// Vision returns nothing at all, or only some lines, when all text is lower than about one percent of the picture.
    @Test("Small text is found completely, each line once, in screenshots and scans", arguments: [
        (CGSize(width: 1_920, height: 1_080), 50, 13.0), (CGSize(width: 4_000, height: 3_000), 60, 34.0), (CGSize(width: 5_120, height: 2_880), 90, 24.0),
    ])
    func smallText(size: CGSize, count: Int, fontSize: Double) async throws {
        let sentences = [RecognitionFixtureBuilder.korean[1], RecognitionFixtureBuilder.english[0], RecognitionFixtureBuilder.mixed[1]]
        let lines = (0..<count).map { "\($0 + 100) \(sentences[$0 % 3]) \(sentences[($0 + 1) % 3]) \(sentences[($0 + 2) % 3])" }
        let text = try await ImageRecognizer().text(in: RecognitionFixtureBuilder.page(lines, size: size, fontSize: fontSize))
        #expect(text.isValid && text.lines.count == count)
        for (found, expected) in Swift.zip(text.lines, lines) {
            #expect(RecognitionFixtureBuilder.accuracy(found.text, expected) > 0.93, "\(found.text) instead of \(expected)")
        }
        // Each line is where it was drawn, over its whole width.
        for (index, line) in text.lines.enumerated() {
            let bounds = line.box.bounds, step = 1 / Double(count + 1)
            #expect(abs(bounds.minX - 60 / size.width) < 0.01 && abs(bounds.midY - (step * Double(index + 1) - fontSize * 0.5 / size.height)) < step * 0.6)
            #expect(Swift.zip(line.characterBoxes, line.characterBoxes.dropFirst()).allSatisfy { $0.bounds.midX <= $1.bounds.midX + 0.004 })
        }
    }

    @Test("A headline that is larger than a tile stays whole beside small text")
    func headline() async throws {
        let size = CGSize(width: 4_000, height: 3_000)
        let page = RecognitionFixtureBuilder.page(RecognitionFixtureBuilder.english, size: size, fontSize: 420)
        let text = try await ImageRecognizer().text(in: page)
        #expect(text.lines.count <= 3 && text.lines.first.map { $0.text.hasPrefix("The quick") } == true)
    }
}
