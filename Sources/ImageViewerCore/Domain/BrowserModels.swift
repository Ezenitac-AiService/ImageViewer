import Foundation

/// Top-level presentation mode switching between single-image canvas and thumbnail browser (`013`).
public enum BrowserViewMode: String, Equatable, Sendable {
    case singleImage
    case browser
}

/// User-selectable Thumbnail Browser layout style (`013`, `Q1: A`).
public enum BrowserLayoutStyle: String, Codable, CaseIterable, Equatable, Sendable {
    case grid      // default uniform tile grid
    case waterfall // multi-column LazyVStack masonry
}

/// Clean-room pure masonry column distributor avoiding eager SwiftUI `Layout` passes (`P1`).
public enum MasonryColumnDistributor {
    public static func columnCount(forWidth width: Double, minCardWidth: Double = 180.0) -> Int {
        guard width.isFinite, width > 0, minCardWidth.isFinite, minCardWidth > 0 else {
            return 2
        }
        return max(1, min(8, Int(floor(width / minCardWidth))))
    }

    public static func distribute(
        entries: [ImageEntry],
        aspectRatios: [String: Double],
        columnCount: Int,
        columnWidth: Double,
        spacing: Double = 10.0
    ) -> [[ImageEntry]] {
        let count = max(1, min(8, columnCount))
        var columns = Array(repeating: [ImageEntry](), count: count)
        var heights = Array(repeating: 0.0, count: count)
        let safeWidth = max(40.0, columnWidth.isFinite ? columnWidth : 180.0)

        for entry in entries {
            var shortestIdx = 0
            for i in 1..<count where heights[i] < heights[shortestIdx] {
                shortestIdx = i
            }
            columns[shortestIdx].append(entry)
            let rawRatio = aspectRatios[entry.id] ?? 1.0
            let clampedRatio = (rawRatio.isFinite && rawRatio > 0.1) ? min(rawRatio, 10.0) : 1.0
            heights[shortestIdx] += (safeWidth / clampedRatio) + spacing
        }
        return columns
    }
}
