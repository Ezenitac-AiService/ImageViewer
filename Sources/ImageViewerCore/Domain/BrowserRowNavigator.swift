import CoreGraphics
import Foundation

public enum BrowserVerticalDirection: Sendable {
    case up
    case down
}

/// `↑`/`↓` selection over the frames a browser layout produced (`017`, FR-012, Q19).
/// Grid / Justified: the adjacent row, nearest horizontal center. Waterfall: the next item in the
/// same column, falling back to the nearest center. The first and last rows clamp.
public enum BrowserRowNavigator {
    private static let epsilon: CGFloat = 0.5

    public static func target(
        from index: Int,
        frames: [CGRect],
        direction: BrowserVerticalDirection,
        layout: BrowserLayoutStyle
    ) -> Int {
        guard frames.indices.contains(index) else { return index }
        let current = frames[index]

        let candidates: [Int] = frames.indices.filter { i in
            guard i != index else { return false }
            switch direction {
            case .down: return frames[i].minY >= current.maxY - epsilon
            case .up: return frames[i].maxY <= current.minY + epsilon
            }
        }
        guard !candidates.isEmpty else { return index }

        if layout == .waterfall {
            let sameColumn = candidates.filter {
                frames[$0].minX < current.maxX - epsilon && frames[$0].maxX > current.minX + epsilon
            }
            if let next = closestVertically(sameColumn, frames: frames, direction: direction) {
                return next
            }
        }

        // Adjacent row band: the candidates whose top (or bottom) is nearest the current row.
        let edge: CGFloat
        switch direction {
        case .down: edge = candidates.map { frames[$0].minY }.min()!
        case .up: edge = candidates.map { frames[$0].maxY }.max()!
        }
        let band = candidates.filter {
            direction == .down ? frames[$0].minY <= edge + epsilon : frames[$0].maxY >= edge - epsilon
        }
        return band.min { abs(frames[$0].midX - current.midX) < abs(frames[$1].midX - current.midX) } ?? index
    }

    private static func closestVertically(_ indices: [Int], frames: [CGRect], direction: BrowserVerticalDirection) -> Int? {
        switch direction {
        case .down: return indices.min { frames[$0].minY < frames[$1].minY }
        case .up: return indices.max { frames[$0].maxY < frames[$1].maxY }
        }
    }
}
