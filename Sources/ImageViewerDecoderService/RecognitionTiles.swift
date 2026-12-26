import CoreGraphics
import ImageViewerCore

/// The overlapping parts in which a large picture is read, and how their lines become one text (`019` R10). Vision
/// returns nothing at all, or only some of the lines, when all text is lower than about one percent of the picture:
/// for example a 1,920 × 1,080 screenshot with text of 13 pixels. In a part of the picture the same text is large
/// enough.
struct RecognitionTiles {
    struct Tile {
        /// What is read, in pixels from the top left corner.
        let area: CGRect
        /// The part of `area` that belongs to no other tile.
        let own: CGRect
    }

    /// From top to bottom, each from left to right.
    let rows: [[Tile]]
    let size: CGSize
    /// How far a tile reaches into its neighbors.
    private let margin: CGFloat

    init(width: Int, height: Int) {
        self.init(width: width, height: height, side: min(max(Double(max(width, height)) / 2, 1_200), 2_000))
    }

    /// Tiles of at most `side` pixels, without what they share.
    init(width: Int, height: Int, side: Double) {
        size = CGSize(width: width, height: height)
        let columns = max(1, Int((Double(width) / side - 0.001).rounded(.up)))
        let lines = max(1, Int((Double(height) / side - 0.001).rounded(.up)))
        let margin = (side * 0.12).rounded(.up)
        let whole = CGRect(origin: .zero, size: size)
        let (w, h) = (size.width / CGFloat(columns), size.height / CGFloat(lines))
        rows = (0..<lines).map { y in
            (0..<columns).map { x in
                let own = CGRect(x: CGFloat(x) * w, y: CGFloat(y) * h, width: w, height: h)
                return Tile(area: own.insetBy(dx: -margin, dy: -margin).intersection(whole).integral.intersection(whole), own: own)
            }
        }
        self.margin = margin
    }

    var isSingle: Bool { rows.count == 1 && rows[0].count == 1 }
    var areas: [CGRect] { rows.flatMap { $0.map(\.area) } }

    /// One text from the lines of the whole picture and those of every tile, in the order of `rows`. All places are on
    /// the whole picture. Large text and text that is not level comes from the whole picture, because a tile cuts it.
    func merged(whole: [RecognizedTextLine], parts: [[[RecognizedTextLine]]]) -> [RecognizedTextLine] {
        let large = whole.filter { height($0) > margin / 2 || !isLevel($0) }
        var result = large
        func add(_ line: RecognizedTextLine) {
            if !result.contains(where: { covers($0, line) || covers(line, $0) }) { result.append(line) }
        }
        for (row, tiles) in zip(rows, parts) {
            var open: [RecognizedTextLine] = []
            for lines in tiles {
                for line in lines {
                    let middle = pixels(line).midY
                    // A line near the edge is whole in the tile on the other side as well.
                    guard middle > row[0].own.minY - margin / 2, middle < row[0].own.maxY + margin / 2, !large.contains(where: { covers($0, line) }) else { continue }
                    if isLevel(line), let index = open.firstIndex(where: { isLevel($0) && continues($0, line) }) {
                        open[index] = Self.joined(open[index], line, size: size)
                    } else {
                        open.append(line)
                    }
                }
            }
            open.forEach(add)
        }
        whole.forEach(add)
        return result
    }

    // MARK: Lines

    private func pixels(_ line: RecognizedTextLine) -> CGRect { Self.pixels(line.box, size) }

    private static func pixels(_ box: NormalizedQuad, _ size: CGSize) -> CGRect {
        let bounds = box.bounds
        return CGRect(x: bounds.minX * size.width, y: bounds.minY * size.height, width: bounds.width * size.width, height: bounds.height * size.height)
    }

    private func height(_ line: RecognizedTextLine) -> CGFloat {
        hypot((line.box.topLeft.x - line.box.bottomLeft.x) * size.width, (line.box.topLeft.y - line.box.bottomLeft.y) * size.height)
    }

    private func isLevel(_ line: RecognizedTextLine) -> Bool {
        let (dx, dy) = ((line.box.topRight.x - line.box.topLeft.x) * size.width, (line.box.topRight.y - line.box.topLeft.y) * size.height)
        return dx > 0 && abs(dy) <= dx * 0.35  // about 20°; the slope of a short word is not exact
    }

    /// Whether most of `line` lies in `other`.
    private func covers(_ other: RecognizedTextLine, _ line: RecognizedTextLine) -> Bool {
        let (a, b) = (pixels(other), pixels(line))
        let shared = a.intersection(b)
        return !shared.isNull && shared.width * shared.height > b.width * b.height / 2
    }

    /// Whether `next`, from the tile to the right, shows a part of the same line: tiles overlap, so both do.
    private func continues(_ line: RecognizedTextLine, _ next: RecognizedTextLine) -> Bool {
        let (a, b) = (pixels(line), pixels(next))
        return min(a.maxY, b.maxY) - max(a.minY, b.minY) > min(a.height, b.height) / 2 && min(a.maxX, b.maxX) > max(a.minX, b.minX)
    }

    /// One line from two that overlap. They meet at a space that both have, near the middle of the overlap, because
    /// the words at the ends may be cut. Without one they meet in the middle.
    static func joined(_ left: RecognizedTextLine, _ right: RecognizedTextLine, size: CGSize) -> RecognizedTextLine {
        let (a, b) = (pixels(left.box, size), pixels(right.box, size))
        let near = min(a.height, b.height) / 2
        if b.maxX <= a.maxX + near { return left }
        if b.minX <= a.minX + near { return right }
        func spaces(_ line: RecognizedTextLine) -> [(index: Int, x: CGFloat)] {
            line.text.enumerated().compactMap { index, character in character == " " ? (index, pixels(line.characterBoxes[index], size).midX) : nil }
        }
        let middle = (b.minX + a.maxX) / 2
        let others = spaces(right)
        let pairs = spaces(left).compactMap { space -> (left: Int, right: Int, distance: CGFloat)? in
            guard let match = others.min(by: { abs($0.x - space.x) < abs($1.x - space.x) }), abs(match.x - space.x) < near else { return nil }
            return (space.index, match.index, abs(space.x - middle))
        }
        let (end, start): (Int, Int)
        if let pair = pairs.min(by: { $0.distance < $1.distance }) {
            (end, start) = (pair.left, pair.right)
        } else {
            end = left.characterBoxes.firstIndex { pixels($0, size).midX >= middle } ?? left.characterBoxes.count
            start = right.characterBoxes.firstIndex { pixels($0, size).midX >= middle } ?? right.characterBoxes.count
        }
        return RecognizedTextLine(
            text: String(left.text.prefix(end)) + String(right.text.dropFirst(start)),
            box: NormalizedQuad(topLeft: left.box.topLeft, topRight: right.box.topRight, bottomRight: right.box.bottomRight, bottomLeft: left.box.bottomLeft),
            characterBoxes: Array(left.characterBoxes.prefix(end)) + Array(right.characterBoxes.dropFirst(start))
        )
    }
}
