import CoreGraphics
import Foundation
import ImageViewerCore
import Vision

/// Reads text and QR codes from a decoded picture with the recognition of macOS (`019` R10, R12). It runs only in the isolated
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
        let areas = [whole] + tiles.areas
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
        return observations.compactMap(line).map { line in
            RecognizedTextLine(text: line.text, box: place(line.box, from: area, of: picture),
                               characterBoxes: line.characterBoxes.map { place($0, from: area, of: picture) })
        }
    }

    // MARK: QR codes

    /// How much a part of the picture is enlarged, and the largest long side after that (R11).
    private static let enlargement = 3.0, maxEnlargedSide = 4_096.0

    /// Every QR code with its unchanged content, from top to bottom (`019` R11). As with text, small codes in a large
    /// picture are only found in a part of it. When there is none at all, the picture is read once more, enlarged.
    /// Codes whose content is not text are only counted (contract C7).
    func codes(in image: CGImage) async throws -> (codes: [RecognizedCode], unreadable: Int) {
        guard min(image.width, image.height) > 2 else { return ([], 0) }
        let tiles = RecognitionTiles(width: image.width, height: image.height)
        let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        var found: [RecognizedCode] = []
        var withoutText: [NormalizedQuad] = []
        func read(_ area: CGRect, enlarged: Bool = false) async throws {
            let part = try await Self.codes(in: area, of: image, enlarged: enlarged)
            for code in part.codes where !found.contains(where: { $0.content == code.content && $0.box.bounds.intersects(code.box.bounds) }) {
                found.append(code)
            }
            for box in part.withoutText where !withoutText.contains(where: { $0.bounds.intersects(box.bounds) }) { withoutText.append(box) }
        }
        for area in [whole] + (tiles.isSingle ? [] : tiles.areas) { try await read(area) }
        if found.isEmpty, withoutText.isEmpty {
            // About twenty parts at most, so that a very large picture does not take too long.
            let side = max(1_100, (Double(image.width) * Double(image.height) / 16).squareRoot())
            for area in RecognitionTiles(width: image.width, height: image.height, side: side).areas { try await read(area, enlarged: true) }
        }
        let codes = Array(found.sorted { ($0.box.bounds.midY * 10).rounded() == ($1.box.bounds.midY * 10).rounded() ? $0.box.bounds.midX < $1.box.bounds.midX : $0.box.bounds.midY < $1.box.bounds.midY }
            .prefix(RecognizedCode.maxCodes))
        // A code that was read in one part of the picture is not counted again because of another.
        let unreadable = withoutText.count { box in !found.contains { $0.box.bounds.intersects(box.bounds) } }
        return (codes, min(unreadable, RecognizedCode.maxCodes - codes.count))
    }

    private static func codes(in area: CGRect, of picture: CGImage, enlarged: Bool) async throws -> (codes: [RecognizedCode], withoutText: [NormalizedQuad]) {
        guard var part = picture.cropping(to: area) else { return ([], []) }
        if enlarged {
            let scale = min(enlargement, maxEnlargedSide / Double(max(part.width, part.height)))
            guard scale > 1 else { return ([], []) }
            part = resized(part, to: CGSize(width: (Double(part.width) * scale).rounded(), height: (Double(part.height) * scale).rounded()))
        }
        var request = DetectBarcodesRequest()
        request.symbologies = [.qr]
        let observations = try await request.perform(on: part)
        try Task.checkCancellation()
        var codes: [RecognizedCode] = []
        var withoutText: [NormalizedQuad] = []
        for observation in observations {
            let box = place(quad(observation), from: area, of: picture)
            let code = RecognizedCode(content: observation.payloadString ?? "", box: box)
            if code.isValid {
                codes.append(code)
            } else if box.isValid, observation.payloadData != nil {
                // Read, but Vision knows no text for the bytes.
                withoutText.append(box)
            }
        }
        return (codes, withoutText)
    }

    // MARK: Places

    /// A place in a part of the picture, on the whole picture.
    private static func place(_ box: NormalizedQuad, from area: CGRect, of picture: CGImage) -> NormalizedQuad {
        func place(_ point: CGPoint) -> CGPoint {
            CGPoint(x: min((area.minX + point.x * area.width) / CGFloat(picture.width), 1), y: min((area.minY + point.y * area.height) / CGFloat(picture.height), 1))
        }
        return NormalizedQuad(topLeft: place(box.topLeft), topRight: place(box.topRight), bottomRight: place(box.bottomRight), bottomLeft: place(box.bottomLeft))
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
        sizeForReading(width: image.width, height: image.height).map { resized(image, to: $0) } ?? image
    }

    private static func resized(_ image: CGImage, to size: CGSize) -> CGImage {
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        return context.makeImage() ?? image
    }
}
