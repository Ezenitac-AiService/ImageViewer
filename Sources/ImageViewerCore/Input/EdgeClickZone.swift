import CoreGraphics
import Foundation

public enum EdgeClickAction: Equatable, Sendable {
    case previous
    case next
}

/// Click on the outer 15% of the image to go back or forward (`018`, FR-012; data-model §3
/// `EdgeClickZone`, contract C5). Single view and fit zoom only.
public enum EdgeClickZone {
    public static let edgeFraction: CGFloat = 0.15

    public static func action(
        for point: CGPoint,
        in imageRect: CGRect,
        isAtFit: Bool,
        isEnabled: Bool,
        viewMode: GalleryViewMode,
        readingDirection: ReadingDirection = .leftToRight
    ) -> EdgeClickAction? {
        guard isEnabled, isAtFit, viewMode == .single,
              imageRect.width > 0, imageRect.height > 0,
              (imageRect.minX...imageRect.maxX).contains(point.x),
              (imageRect.minY...imageRect.maxY).contains(point.y) else { return nil }
        let edge = imageRect.width * edgeFraction
        if point.x <= imageRect.minX + edge {
            return readingDirection == .rightToLeft ? .next : .previous
        }
        if point.x >= imageRect.maxX - edge {
            return readingDirection == .rightToLeft ? .previous : .next
        }
        return nil
    }
}
