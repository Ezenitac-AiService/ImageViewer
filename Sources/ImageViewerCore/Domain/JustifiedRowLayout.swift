import CoreGraphics
import Foundation

/// One row of the Justified layout (`017`, data-model §3 `JustifiedRowLayout`).
public struct JustifiedRow: Equatable, Sendable {
    /// Indexes of the items in this row.
    public let range: Range<Int>
    public let originY: CGFloat
    public let height: CGFloat
    /// Frames in container coordinates, one per item in `range`.
    public let frames: [CGRect]
    /// `true` when the row is scaled to fill the container width exactly.
    public let isFull: Bool
    /// A single item too wide even at `0.7 × target`, scaled down to the width (the only
    /// row allowed below the `0.7×` height floor).
    public let isOversizeSingle: Bool
}

/// Greedy linear-partition justified rows (`017`, research R3, Q24). O(n) per width change.
///
/// Invariants: full rows fill the width within `0.5 pt` with a height in `[0.7, 1.3] × target`;
/// rows that cannot be filled within that range (and the last row) stay at the target height,
/// flush left; nothing exceeds the container width (SC-002).
public enum JustifiedRowLayout {
    public static let minScale: CGFloat = 0.7
    public static let maxScale: CGFloat = 1.3

    /// Same clamp as `MasonryColumnDistributor`: non-finite or non-positive → `1.0`, then `[0.1, 10]`.
    public static func sanitize(_ ratio: Double) -> Double {
        guard ratio.isFinite, ratio > 0 else { return 1 }
        return min(max(ratio, 0.1), 10)
    }

    public static func rows(
        aspectRatios: [Double],
        containerWidth: CGFloat,
        targetHeight: CGFloat,
        spacing: CGFloat
    ) -> [JustifiedRow] {
        guard !aspectRatios.isEmpty else { return [] }
        let width = max(containerWidth, 1)
        let target = max(targetHeight, 1)
        let gap = max(spacing, 0)
        let ratios = aspectRatios.map { CGFloat(sanitize($0)) }

        var rows: [JustifiedRow] = []
        var y: CGFloat = 0
        var start = 0
        var sum: CGFloat = 0

        func emit(_ range: Range<Int>, height: CGFloat, full: Bool, oversize: Bool = false) {
            var frames: [CGRect] = []
            frames.reserveCapacity(range.count)
            var x: CGFloat = 0
            for (offset, index) in range.enumerated() {
                var w = ratios[index] * height
                if full, offset == range.count - 1 {
                    w = max(width - x, 0.5)  // absorb floating-point drift into the last frame
                }
                w = min(w, max(width - x, 0.5))
                frames.append(CGRect(x: x, y: y, width: w, height: height))
                x += w + gap
            }
            rows.append(JustifiedRow(range: range, originY: y, height: height, frames: frames, isFull: full, isOversizeSingle: oversize))
            y += height + gap
        }

        /// Closes `start..<end` as a full row when it can stretch within `maxScale`, otherwise flush left.
        func flush(upTo end: Int) {
            guard end > start else { return }
            let count = CGFloat(end - start)
            let fillHeight = (width - gap * (count - 1)) / sum
            if fillHeight <= target * maxScale, fillHeight >= target * minScale {
                emit(start..<end, height: fillHeight, full: true)
            } else {
                emit(start..<end, height: target, full: false)
            }
            start = end
            sum = 0
        }

        for index in ratios.indices {
            let r = ratios[index]
            if r * target * minScale > width {
                flush(upTo: index)
                emit(index..<(index + 1), height: width / r, full: true, oversize: true)
                start = index + 1
                sum = 0
                continue
            }
            let count = CGFloat(index - start + 1)
            let natural = (sum + r) * target + gap * (count - 1)
            if natural >= width {
                let fillHeight = (width - gap * (count - 1)) / (sum + r)
                if fillHeight >= target * minScale {
                    sum += r
                    emit(start..<(index + 1), height: fillHeight, full: true)
                    start = index + 1
                    sum = 0
                } else {
                    flush(upTo: index)
                    if r * target >= width {
                        emit(index..<(index + 1), height: width / r, full: true)
                        start = index + 1
                    } else {
                        sum = r
                    }
                }
            } else {
                sum += r
            }
        }
        if start < ratios.count {
            emit(start..<ratios.count, height: target, full: false)
        }
        return rows
    }
}
