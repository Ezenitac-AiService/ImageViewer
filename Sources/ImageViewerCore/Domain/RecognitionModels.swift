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

// MARK: - QR codes

/// A QR code on the image (`019` FR-016). Its content is untrusted: it can hold anything.
public struct RecognizedCode: Codable, Equatable, Sendable {
    public static let maxCodes = 100
    /// Far more than the `2,953` bytes that a QR code can hold.
    public static let maxBytes = 16 * 1_024
    public static let maxDisplayCharacters = 4_096

    /// Complete and unchanged.
    public let content: String
    public let box: NormalizedQuad

    public init(content: String, box: NormalizedQuad) {
        self.content = content
        self.box = box
    }

    public var isValid: Bool { !content.isEmpty && content.utf8.count <= Self.maxBytes && box.isValid }

    /// For the screen: characters that cannot be seen, or that change the order of others, are written out, and a
    /// very long content is shortened.
    public var displayContent: String {
        var result = String.UnicodeScalarView()
        var previous: Unicode.Scalar?
        for scalar in content.unicodeScalars {
            // A character can carry any number of accents, so this counts code points.
            guard result.count <= Self.maxDisplayCharacters else { break }
            switch scalar {
            case "\n": if previous != "\r" { result.append("↵") }
            case "\r": result.append("↵")
            case "\t": result.append("⇥")
            case "\u{200D}" where previous?.isEmojiPart == true, "\u{FE0F}" where previous?.isEmojiPart == true: result.append(scalar)
            default:
                if scalar.isInvisible {
                    result.append(contentsOf: "⟨U+\(String(format: "%04X", scalar.value))⟩".unicodeScalars)
                } else {
                    result.append(scalar)
                }
            }
            previous = scalar
        }
        let text = String(result)
        return text.unicodeScalars.count > Self.maxDisplayCharacters ? String(text.unicodeScalars.prefix(Self.maxDisplayCharacters - 1)) + "…" : text
    }
}

extension Unicode.Scalar {
    fileprivate var isEmojiPart: Bool { properties.isEmoji && value > 0xFF || value == 0xFE0F }

    /// Control, format, and line separator characters, and others that are not drawn.
    fileprivate var isInvisible: Bool {
        switch properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: true
        default: properties.isDefaultIgnorableCodePoint
        }
    }
}

/// What the user can do with a code, besides copying it (`019` contract C9).
public enum CodeAction: Equatable, Sendable {
    /// `host` is in its encoded form, so that letters of other scripts that look like Latin ones show.
    case web(URL, host: String)
    case textOnly

    /// A web address only when the whole content is one, with a host and without a user name or password.
    public static func classify(_ content: String) -> CodeAction {
        guard content.utf8.count <= RecognizedCode.maxBytes, !content.contains("\\"),
              !content.unicodeScalars.contains(where: { $0.isInvisible || $0.properties.isWhitespace }),
              let parts = URLComponents(string: content), let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              // An empty user name counts as well: `https://@example.com`.
              parts.percentEncodedUser == nil, parts.percentEncodedPassword == nil,
              let url = parts.url, let host = url.host(percentEncoded: true), isPlain(host: host), !isNumberInDisguise(host), url.absoluteString.allSatisfy(\.isASCII)
        else { return .textOnly }
        return .web(url, host: host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host)
    }

    /// A browser reads a host that ends in a number as an IPv4 address in any notation: `2130706433`, `0x7f000001`, `0177.0.0.1`, and
    /// `127.1.` are all `127.0.0.1` ([WHATWG](https://url.spec.whatwg.org/#ends-in-a-number-checker)). Only the ordinary notation
    /// shows the user where it leads (`019` T174).
    private static func isNumberInDisguise(_ host: String) -> Bool {
        if host.contains(":") { return false }  // IPv6, which can end in an ordinary IPv4 address
        let written = host.split(separator: ".", omittingEmptySubsequences: false)
        let parts = written.count > 1 && written.last == "" ? written.dropLast() : written[...]
        guard let last = parts.last?.lowercased(), !last.isEmpty else { return false }
        let digits = Set("0123456789")
        guard last.allSatisfy(digits.contains) || last.hasPrefix("0x") && last.dropFirst(2).allSatisfy(Set("0123456789abcdef").contains) else { return false }
        return written.count != 4 || !written.allSatisfy { part in
            part.allSatisfy(digits.contains) && (part == "0" || !part.hasPrefix("0")) && Int(part).map { $0 <= 255 } == true
        }
    }

    private static func isPlain(host: String) -> Bool {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._:[]")
        return host.contains { $0.isLetter || $0.isNumber } && host.allSatisfy(allowed.contains)
    }
}
