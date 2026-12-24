import CoreGraphics
import Foundation
import ImageViewerCore
import Vision

/// Reads text from a decoded picture with the recognition of macOS (`019` R10, R12). It runs only in the isolated
/// helper, because pictures are untrusted, and it needs neither a network nor a file.
struct ImageRecognizer: Sendable {
    /// Korean has to be first. In the other order every Korean line is lost without an error (R10).
    static let languages = [Locale.Language(identifier: "ko-KR"), Locale.Language(identifier: "en-US")]
    /// The long side of the copy that is read from a larger picture.
    static let maxSide = 8_192

    func text(in image: CGImage) async throws -> ImageViewerCore.RecognizedText {
        // Vision refuses pictures that are too small for a single character.
        guard min(image.width, image.height) > 2 else { return ImageViewerCore.RecognizedText(lines: []) }
        let picture = Self.reduced(image)
        let tiles = RecognitionTiles(width: picture.width, height: picture.height)
        let whole = CGRect(x: 0, y: 0, width: picture.width, height: picture.height)
        guard !tiles.isSingle else { return ImageViewerCore.RecognizedText(lines: try await Self.lines(in: whole, of: picture)) }
        // Two at a time: more are hardly faster and need more memory.
        let areas = [whole] + tiles.rows.flatMap { $0.map(\.area) }
        var found = Array(repeating: [RecognizedTextLine](), count: areas.count)
        try await withThrowingTaskGroup(of: (Int, [RecognizedTextLine]).self) { group in
            for index in areas.indices {
                if index >= 2, let (done, lines) = try await group.next() { found[done] = lines }
                group.addTask { (index, try await Self.lines(in: areas[index], of: picture)) }
            }
            for try await (done, lines) in group { found[done] = lines }
        }
        var next = 1
        let parts = tiles.rows.map { row in row.map { _ in defer { next += 1 }; return found[next] } }
        return ImageViewerCore.RecognizedText(lines: tiles.merged(whole: found[0], parts: parts))
    }

    /// The lines in a part of the picture, with their places on the whole picture.
    private static func lines(in area: CGRect, of picture: CGImage) async throws -> [RecognizedTextLine] {
        guard let part = picture.cropping(to: area) else { return [] }
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = languages
        request.usesLanguageCorrection = true
        let observations = try await request.perform(on: part)
        try Task.checkCancellation()
        let (width, height) = (CGFloat(picture.width), CGFloat(picture.height))
        func place(_ point: CGPoint) -> CGPoint {
            CGPoint(x: min((area.minX + point.x * area.width) / width, 1), y: min((area.minY + point.y * area.height) / height, 1))
        }
        func place(_ box: NormalizedQuad) -> NormalizedQuad {
            NormalizedQuad(topLeft: place(box.topLeft), topRight: place(box.topRight), bottomRight: place(box.bottomRight), bottomLeft: place(box.bottomLeft))
        }
        return observations.compactMap(line).map {
            RecognizedTextLine(text: $0.text, box: place($0.box), characterBoxes: $0.characterBoxes.map(place))
        }
    }

    private static func line(_ observation: RecognizedTextObservation) -> RecognizedTextLine? {
        guard let candidate = observation.topCandidates(1).first else { return nil }
        let text = candidate.string.components(separatedBy: .newlines).joined(separator: " ")
        guard !text.isEmpty else { return nil }
        let box = quad(observation)
        let characters = text == candidate.string ? text.indices.map { index in
            candidate.boundingBox(for: index..<text.index(after: index)).map(quad)
        } : Array(repeating: nil, count: text.count)
        return RecognizedTextLine(text: text, box: box, characterBoxes: fillingGaps(characters, in: box))
    }

    /// Vision gives a space an empty box in the corner of the picture. It gets the place between its neighbors, so
    /// that a selection can cover it. A line without any box shares its width evenly.
    static func fillingGaps(_ boxes: [NormalizedQuad?], in line: NormalizedQuad) -> [NormalizedQuad] {
        let known = boxes.map { box in box.flatMap { $0.bounds.width > 0 && $0.bounds.height > 0 ? $0 : nil } }
        var result: [NormalizedQuad] = []
        var index = 0
        while index < known.count {
            if let box = known[index] {
                result.append(box)
                index += 1
                continue
            }
            let end = known[index...].firstIndex { $0 != nil } ?? known.count
            let (top, bottom) = (result.last?.topRight ?? line.topLeft, result.last?.bottomRight ?? line.bottomLeft)
            let next = end < known.count ? known[end] : nil
            let (nextTop, nextBottom) = (next?.topLeft ?? line.topRight, next?.bottomLeft ?? line.bottomRight)
            func between(_ a: CGPoint, _ b: CGPoint, _ part: Int) -> CGPoint {
                let share = Double(part) / Double(end - index)
                return CGPoint(x: a.x + (b.x - a.x) * share, y: a.y + (b.y - a.y) * share)
            }
            for part in 0..<(end - index) {
                result.append(NormalizedQuad(topLeft: between(top, nextTop, part), topRight: between(top, nextTop, part + 1),
                                             bottomRight: between(bottom, nextBottom, part + 1), bottomLeft: between(bottom, nextBottom, part)))
            }
            index = end
        }
        return result
    }

    /// Vision counts from the bottom left corner, and can be a little outside of the picture.
    private static func quad(_ place: some QuadrilateralProviding) -> NormalizedQuad {
        func point(_ p: NormalizedPoint) -> CGPoint { CGPoint(x: min(max(p.x, 0), 1), y: min(max(1 - p.y, 0), 1)) }
        return NormalizedQuad(topLeft: point(place.topLeft), topRight: point(place.topRight),
                              bottomRight: point(place.bottomRight), bottomLeft: point(place.bottomLeft))
    }

    /// The size to read a picture in, or `nil` for its own.
    static func sizeForReading(width: Int, height: Int) -> CGSize? {
        let side = max(width, height)
        guard side > maxSide else { return nil }
        let scale = Double(maxSide) / Double(side)
        return CGSize(width: max(1, (Double(width) * scale).rounded()), height: max(1, (Double(height) * scale).rounded()))
    }

    private static func reduced(_ image: CGImage) -> CGImage {
        guard let size = sizeForReading(width: image.width, height: image.height),
              let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        return context.makeImage() ?? image
    }
}
