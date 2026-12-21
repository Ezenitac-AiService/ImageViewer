import CoreGraphics
import Foundation

/// Card frames for every browser layout, in content coordinates (`017`, Q24, SC-002).
/// One pure source of truth for rendering, `↑`/`↓` navigation (`BrowserRowNavigator`) and tests.
/// `cardSize` (`AppSettings.thumbnailCardSize`) means: Grid → cell width, Waterfall → column
/// width target, Justified → row target height.
public enum BrowserLayoutFrames {
    public static func columnCount(containerWidth: CGFloat, cardSize: CGFloat, spacing: CGFloat) -> Int {
        let width = max(containerWidth, 1)
        let size = max(cardSize, 1)
        return max(1, Int(((width + spacing) / (size + spacing)).rounded(.down)))
    }

    public static func columnWidth(containerWidth: CGFloat, columns: Int, spacing: CGFloat) -> CGFloat {
        let n = CGFloat(max(columns, 1))
        return max(1, (max(containerWidth, 1) - spacing * (n - 1)) / n)
    }

    /// Waterfall card height for a column width and ratio (same bounds as `013`).
    public static func waterfallHeight(columnWidth: CGFloat, aspectRatio: Double) -> CGFloat {
        let ratio = CGFloat(JustifiedRowLayout.sanitize(aspectRatio))
        return max(60, min(columnWidth * 2.5, columnWidth / max(0.25, ratio)))
    }

    public static func frames(
        style: BrowserLayoutStyle,
        aspectRatios: [Double],
        containerWidth: CGFloat,
        cardSize: CGFloat,
        spacing: CGFloat
    ) -> [CGRect] {
        guard !aspectRatios.isEmpty else { return [] }
        switch style {
        case .justified:
            return JustifiedRowLayout.rows(
                aspectRatios: aspectRatios,
                containerWidth: containerWidth,
                targetHeight: cardSize,
                spacing: spacing
            ).flatMap(\.frames)
        case .grid:
            let n = columnCount(containerWidth: containerWidth, cardSize: cardSize, spacing: spacing)
            let w = columnWidth(containerWidth: containerWidth, columns: n, spacing: spacing)
            return aspectRatios.indices.map { i in
                CGRect(x: CGFloat(i % n) * (w + spacing), y: CGFloat(i / n) * (w + spacing), width: w, height: w)
            }
        case .waterfall:
            let n = columnCount(containerWidth: containerWidth, cardSize: cardSize, spacing: spacing)
            let w = columnWidth(containerWidth: containerWidth, columns: n, spacing: spacing)
            var heights = [CGFloat](repeating: 0, count: n)
            return aspectRatios.map { ratio in
                let column = heights.indices.min { heights[$0] < heights[$1] } ?? 0
                let h = waterfallHeight(columnWidth: w, aspectRatio: ratio)
                let frame = CGRect(x: CGFloat(column) * (w + spacing), y: heights[column], width: w, height: h)
                heights[column] += h + spacing
                return frame
            }
        }
    }

    /// Item indexes per waterfall column, in top-to-bottom order.
    public static func waterfallColumns(frames: [CGRect], columnCount: Int, spacing: CGFloat) -> [[Int]] {
        var columns = [[Int]](repeating: [], count: max(columnCount, 1))
        for (i, frame) in frames.enumerated() {
            let stride = max(frame.width + spacing, 1)
            let column = min(max(Int((frame.minX / stride).rounded()), 0), columns.count - 1)
            columns[column].append(i)
        }
        return columns
    }
}
