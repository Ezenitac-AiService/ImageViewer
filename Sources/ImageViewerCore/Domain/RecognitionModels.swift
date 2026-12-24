import CoreGraphics
import Foundation

/// A place on an image: `0…1` in both directions, from its top left corner, as the image is shown without zoom
/// or rotation (`019` data-model §4).
public struct NormalizedQuad: Codable, Equatable, Sendable {
    public var topLeft: CGPoint
    public var topRight: CGPoint
    public var bottomRight: CGPoint
    public var bottomLeft: CGPoint

    public init(topLeft: CGPoint, topRight: CGPoint, bottomRight: CGPoint, bottomLeft: CGPoint) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.init(topLeft: CGPoint(x: x, y: y), topRight: CGPoint(x: x + width, y: y),
                  bottomRight: CGPoint(x: x + width, y: y + height), bottomLeft: CGPoint(x: x, y: y + height))
    }

    public var corners: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

    /// The smallest upright rectangle around it.
    public var bounds: CGRect {
        let (xs, ys) = (corners.map(\.x), corners.map(\.y))
        let (minX, minY) = (xs.min() ?? 0, ys.min() ?? 0)
        return CGRect(x: minX, y: minY, width: (xs.max() ?? 0) - minX, height: (ys.max() ?? 0) - minY)
    }

    /// Eight numbers, because a page can have thousands of these. Six decimals are finer than any pixel.
    public init(from decoder: any Decoder) throws {
        var values = try decoder.unkeyedContainer()
        func point() throws -> CGPoint { CGPoint(x: try values.decode(Double.self), y: try values.decode(Double.self)) }
        self.init(topLeft: try point(), topRight: try point(), bottomRight: try point(), bottomLeft: try point())
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.unkeyedContainer()
        for value in corners.flatMap({ [$0.x, $0.y] }) { try values.encode((Double(value) * 1_000_000).rounded() / 1_000_000) }
    }

    public var isValid: Bool {
        corners.allSatisfy { $0.x.isFinite && $0.y.isFinite && (0...1).contains($0.x) && (0...1).contains($0.y) }
    }
}

public struct RecognizedTextLine: Codable, Equatable, Sendable {
    public var text: String
    public var box: NormalizedQuad
    /// One for each `Character` of `text`.
    public var characterBoxes: [NormalizedQuad]

    public init(text: String, box: NormalizedQuad, characterBoxes: [NormalizedQuad]) {
        self.text = text
        self.box = box
        self.characterBoxes = characterBoxes
    }
}

/// A caret position: before the character with this number.
public struct TextPosition: Equatable, Comparable, Sendable {
    public var line: Int
    public var character: Int

    public init(line: Int, character: Int) {
        self.line = line
        self.character = character
    }

    public static func < (a: TextPosition, b: TextPosition) -> Bool { (a.line, a.character) < (b.line, b.character) }
}

/// The text of one image in reading order, within fixed limits. It is untrusted content (FR-018, FR-020): it is
/// only shown, and copied when the user asks.
public struct RecognizedText: Codable, Equatable, Sendable {
    public static let maxLines = 2_000
    public static let maxCharactersPerLine = 1_000
    public static let maxBytes = 256 * 1_024

    public let lines: [RecognizedTextLine]
    /// Something was beyond the limits and left out.
    public let isShortened: Bool

    /// Puts the lines in reading order and cuts what is beyond the limits.
    public init(lines found: [RecognizedTextLine]) {
        var (kept, bytes, isShortened): ([RecognizedTextLine], Int, Bool) = ([], 0, found.count > Self.maxLines)
        for var line in Self.inReadingOrder(found).prefix(Self.maxLines) {
            if line.text.count > Self.maxCharactersPerLine {
                line.text = String(line.text.prefix(Self.maxCharactersPerLine))
                line.characterBoxes = Array(line.characterBoxes.prefix(Self.maxCharactersPerLine))
                isShortened = true
            }
            bytes += line.text.utf8.count + 1  // with its line break
            guard bytes <= Self.maxBytes else {
                isShortened = true
                break
            }
            kept.append(line)
        }
        lines = kept
        self.isShortened = isShortened
    }

    public var fullText: String { lines.map(\.text).joined(separator: "\n") }

    /// Whether a reply of the helper keeps to the rules. One bad part refuses all of it.
    public var isValid: Bool {
        guard lines.count <= Self.maxLines, lines.reduce(0, { $0 + $1.text.utf8.count + 1 }) <= Self.maxBytes else { return false }
        return lines.allSatisfy { line in
            !line.text.isEmpty && line.text.count <= Self.maxCharactersPerLine && line.characterBoxes.count == line.text.count
                && !line.text.contains(where: \.isNewline) && line.box.isValid && line.characterBoxes.allSatisfy(\.isValid)
        }
    }

    // MARK: Reading order

    /// From top to bottom, and from left to right among lines at the same height. Lines are at the same height when
    /// they share at least half of the lower one.
    private static func inReadingOrder(_ lines: [RecognizedTextLine]) -> [RecognizedTextLine] {
        let sorted = lines.map { (line: $0, bounds: $0.box.bounds) }.sorted { ($0.bounds.midY, $0.bounds.minX) < ($1.bounds.midY, $1.bounds.minX) }
        var bands: [[(line: RecognizedTextLine, bounds: CGRect)]] = []
        for item in sorted {
            if let last = bands.last?.last?.bounds {
                let shared = min(last.maxY, item.bounds.maxY) - max(last.minY, item.bounds.minY)
                if shared > 0, shared >= min(last.height, item.bounds.height) / 2 {
                    bands[bands.count - 1].append(item)
                    continue
                }
            }
            bands.append([item])
        }
        return bands.flatMap { $0.sorted { $0.bounds.minX < $1.bounds.minX }.map(\.line) }
    }

    // MARK: Pointing at text

    /// The caret position nearest to a point of the image, or `nil` without any text.
    public func position(at point: CGPoint) -> TextPosition? {
        func distance(_ box: CGRect) -> Double {
            let (dx, dy) = (max(box.minX - point.x, 0, point.x - box.maxX), max(box.minY - point.y, 0, point.y - box.maxY))
            return dx * dx + dy * dy
        }
        guard let index = lines.indices.min(by: { distance(lines[$0].box.bounds) < distance(lines[$1].box.bounds) }) else { return nil }
        // Along the direction of the line, so that slanted lines work as well.
        let box = lines[index].box
        let (dx, dy) = (box.topRight.x - box.topLeft.x, box.topRight.y - box.topLeft.y)
        func along(_ p: CGPoint) -> Double { p.x * dx + p.y * dy }
        let place = along(point)
        let character = lines[index].characterBoxes.firstIndex { (along($0.topLeft) + along($0.topRight)) / 2 >= place }
        return TextPosition(line: index, character: character ?? lines[index].characterBoxes.count)
    }
}

/// What the user selected in a `RecognizedText`.
public struct TextSelection: Equatable, Sendable {
    public var anchor: TextPosition
    public var focus: TextPosition

    public init(anchor: TextPosition, focus: TextPosition) {
        self.anchor = anchor
        self.focus = focus
    }

    public static func all(of text: RecognizedText) -> TextSelection {
        TextSelection(anchor: TextPosition(line: 0, character: 0),
                      focus: TextPosition(line: max(0, text.lines.count - 1), character: text.lines.last?.text.count ?? 0))
    }

    public var isEmpty: Bool { anchor == focus }

    /// The selected characters of each line. A line of which nothing is selected is left out.
    public func ranges(in text: RecognizedText) -> [(line: Int, characters: Range<Int>)] {
        let (start, end) = (min(anchor, focus), max(anchor, focus))
        guard start < end, !text.lines.isEmpty else { return [] }
        return (max(0, start.line)...max(0, min(end.line, text.lines.count - 1))).compactMap { index in
            guard text.lines.indices.contains(index) else { return nil }
            let count = text.lines[index].text.count
            let from = index == start.line ? min(max(0, start.character), count) : 0
            let to = index == end.line ? min(max(0, end.character), count) : count
            return from < to ? (index, from..<to) : nil
        }
    }

    /// The selected text with line breaks, or all of it when nothing is selected (US3/AC2).
    public func text(in text: RecognizedText) -> String {
        guard !isEmpty else { return text.fullText }
        return ranges(in: text).map { part in String(text.lines[part.line].text.dropFirst(part.characters.lowerBound).prefix(part.characters.count)) }
            .joined(separator: "\n")
    }
}
