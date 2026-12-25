import CoreGraphics
import Foundation

/// Page presentation layout mode for the reading canvas (`020-two-page-spread-view`, FR-001).
public enum PageLayoutMode: String, Codable, CaseIterable, Equatable, Sendable {
    /// Classic single-page canvas (default).
    case single
    /// Always attempt to pair eligible adjacent portrait images.
    case twoPage
    /// Pair automatically when `viewportWidth / viewportHeight >= 1.2`; otherwise show single page.
    case autoWhenWide
}

/// Horizontal reading flow direction inside a two-page spread (`020-two-page-spread-view`, FR-002).
public enum ReadingDirection: String, Codable, CaseIterable, Equatable, Sendable {
    /// Earlier page on the left, later page on the right (`[1 | 2]`).
    case leftToRight
    /// Later page on the left, earlier page on the right (`[2 | 1]`).
    case rightToLeft
}

/// Pairing alignment offset for two-page spreads (`020-two-page-spread-view`, FR-003).
public enum SpreadPairingOffset: String, Codable, CaseIterable, Equatable, Sendable {
    /// Offset 0: pairs start on odd 1-based pages `(1,2), (3,4), (5,6)`.
    case oddEven
    /// Offset 1: page 1 is shown solo as a cover, then `(2,3), (4,5), (6,7)`.
    case shiftedEvenOdd

    /// Returns the opposite pairing offset for single-page shift alignment (`FR-007`).
    public var toggled: SpreadPairingOffset {
        self == .oddEven ? .shiftedEvenOdd : .oddEven
    }
}

/// Combined configuration controlling spread layout, direction, and pairing offset.
public struct SpreadConfiguration: Equatable, Sendable {
    /// Minimum `viewportWidth / viewportHeight` ratio activating `autoWhenWide` mode (`FR-001`).
    public static let autoWideAspectThreshold: Double = 1.2
    /// Multiplier over the median portrait page aspect ratio indicating a merged double-page spread.
    public static let wideMergedAspectMultiplier: Double = 1.35

    public var layoutMode: PageLayoutMode
    public var readingDirection: ReadingDirection
    public var pairingOffset: SpreadPairingOffset

    public init(
        layoutMode: PageLayoutMode = .single,
        readingDirection: ReadingDirection = .leftToRight,
        pairingOffset: SpreadPairingOffset = .oddEven
    ) {
        self.layoutMode = layoutMode
        self.readingDirection = readingDirection
        self.pairingOffset = pairingOffset
    }
}

/// Lightweight immutable item descriptor used by `SpreadPlanner` (`data-model.md` §2).
public struct SpreadItemDescriptor: Equatable, Sendable {
    public let index: Int
    public let mediaKind: MediaKind
    public let frameCount: Int
    public let pixelWidth: Int?
    public let pixelHeight: Int?
    public let exifOrientation: ExifOrientation

    public init(
        index: Int,
        mediaKind: MediaKind = .image,
        frameCount: Int = 1,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        exifOrientation: ExifOrientation = .up
    ) {
        self.index = index
        self.mediaKind = mediaKind
        self.frameCount = max(1, frameCount)
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.exifOrientation = exifOrientation
    }

    /// Returns effective `width / height` after applying EXIF orientation and view-only `quarterTurns`.
    public func effectiveAspectRatio(extraQuarterTurns: Int = 0) -> Double? {
        guard let rawW = pixelWidth, let rawH = pixelHeight, rawW > 0, rawH > 0 else {
            return nil
        }
        let exifRotates90: Bool
        switch exifOrientation {
        case .leftMirrored, .right, .rightMirrored, .left:
            exifRotates90 = true
        case .up, .upMirrored, .down, .downMirrored:
            exifRotates90 = false
        }
        let normalizedTurns = ((extraQuarterTurns % 4) + 4) % 4
        let extraRotates90 = normalizedTurns == 1 || normalizedTurns == 3
        let swapAxes = exifRotates90 != extraRotates90
        let displayW = Double(swapAxes ? rawH : rawW)
        let displayH = Double(swapAxes ? rawW : rawH)
        guard displayH > 0 else { return nil }
        let ratio = displayW / displayH
        return ratio.isFinite && ratio > 0 ? ratio : nil
    }
}

/// Resolved spread currently displayed on the canvas (`data-model.md` §3).
public enum PageSpread: Equatable, Sendable {
    case solo(index: Int)
    case pair(leftIndex: Int, rightIndex: Int, anchorIndex: Int)

    public var anchorIndex: Int {
        switch self {
        case .solo(let index):
            return index
        case .pair(_, _, let anchorIndex):
            return anchorIndex
        }
    }

    /// Displayed item indices in visual left-to-right order.
    public var indices: [Int] {
        switch self {
        case .solo(let index):
            return [index]
        case .pair(let leftIndex, let rightIndex, _):
            return [leftIndex, rightIndex]
        }
    }

    public var isPaired: Bool {
        if case .pair = self { return true }
        return false
    }

    public func contains(_ index: Int) -> Bool {
        switch self {
        case .solo(let soloIndex):
            return soloIndex == index
        case .pair(let leftIndex, let rightIndex, _):
            return leftIndex == index || rightIndex == index
        }
    }

    /// Returns the partner index when paired and `index` is part of the spread.
    public func partner(of index: Int) -> Int? {
        switch self {
        case .solo:
            return nil
        case .pair(let leftIndex, let rightIndex, _):
            if leftIndex == index { return rightIndex }
            if rightIndex == index { return leftIndex }
            return nil
        }
    }
}

/// Pure, deterministic spread planner implementing contract C1 (`spread-layout-contract.md`).
public enum SpreadPlanner {
    /// Returns `true` when the viewport satisfies the `autoWhenWide` aspect-ratio threshold (`>= 1.2`).
    public static func isViewportWide(
        width: Double,
        height: Double,
        threshold: Double = SpreadConfiguration.autoWideAspectThreshold
    ) -> Bool {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return false }
        return (width / height) >= threshold
    }

    public static func isViewportWide(
        _ size: CGSize,
        threshold: Double = SpreadConfiguration.autoWideAspectThreshold
    ) -> Bool {
        isViewportWide(width: Double(size.width), height: Double(size.height), threshold: threshold)
    }

    /// Computes the median effective aspect ratio across known portrait/square items (`<= 1.0`).
    public static func baselinePortraitAspect(
        in items: [SpreadItemDescriptor],
        quarterTurns: Int = 0
    ) -> Double? {
        let portraitRatios = items
            .filter { $0.mediaKind == .image && $0.frameCount == 1 }
            .compactMap { $0.effectiveAspectRatio(extraQuarterTurns: quarterTurns) }
            .filter { $0 <= 1.0 }
            .sorted()
        guard !portraitRatios.isEmpty else { return nil }
        let mid = portraitRatios.count / 2
        if portraitRatios.count % 2 == 1 {
            return portraitRatios[mid]
        }
        return (portraitRatios[mid - 1] + portraitRatios[mid]) / 2.0
    }

    /// Detects unambiguous landscape / merged double-page scans (`research.md` D2).
    public static func isWideMergedSpread(
        _ item: SpreadItemDescriptor,
        baselinePortraitAspect: Double?,
        quarterTurns: Int = 0
    ) -> Bool {
        guard let aspect = item.effectiveAspectRatio(extraQuarterTurns: quarterTurns),
              aspect > 1.0 else {
            return false
        }
        guard let baseline = baselinePortraitAspect, baseline > 0 else {
            // Without any known portrait baseline yet, any landscape image (`aspect > 1.0`) is shown solo.
            return true
        }
        return aspect >= baseline * SpreadConfiguration.wideMergedAspectMultiplier
    }

    /// Whether an item must always be shown alone in two-page mode (`FR-009`).
    public static func isSoloRequired(
        _ item: SpreadItemDescriptor,
        baselinePortraitAspect: Double?,
        quarterTurns: Int = 0
    ) -> Bool {
        if item.mediaKind != .image { return true }
        if item.frameCount > 1 { return true }
        return isWideMergedSpread(item, baselinePortraitAspect: baselinePortraitAspect, quarterTurns: quarterTurns)
    }

    /// Builds the canonical partition of spreads for `items`.
    public static func buildSpreads(
        items: [SpreadItemDescriptor],
        configuration: SpreadConfiguration,
        viewportSize: CGSize,
        quarterTurns: Int = 0
    ) -> [PageSpread] {
        guard !items.isEmpty else { return [] }

        let shouldPair: Bool
        switch configuration.layoutMode {
        case .single:
            shouldPair = false
        case .twoPage:
            shouldPair = items.count > 1
        case .autoWhenWide:
            shouldPair = items.count > 1 && isViewportWide(viewportSize)
        }

        if !shouldPair {
            return items.map { .solo(index: $0.index) }
        }

        let baseline = baselinePortraitAspect(in: items, quarterTurns: quarterTurns)
        var spreads: [PageSpread] = []
        var cursor = 0

        if configuration.pairingOffset == .shiftedEvenOdd {
            // Page 1 (index 0) is shown alone as a cover.
            spreads.append(.solo(index: items[0].index))
            cursor = 1
        }

        while cursor < items.count {
            let current = items[cursor]
            if isSoloRequired(current, baselinePortraitAspect: baseline, quarterTurns: quarterTurns) {
                spreads.append(.solo(index: current.index))
                cursor += 1
                continue
            }

            if cursor + 1 < items.count {
                let partner = items[cursor + 1]
                if !isSoloRequired(partner, baselinePortraitAspect: baseline, quarterTurns: quarterTurns) {
                    let left: Int
                    let right: Int
                    switch configuration.readingDirection {
                    case .leftToRight:
                        left = current.index
                        right = partner.index
                    case .rightToLeft:
                        left = partner.index
                        right = current.index
                    }
                    spreads.append(.pair(leftIndex: left, rightIndex: right, anchorIndex: current.index))
                    cursor += 2
                    continue
                }
            }

            spreads.append(.solo(index: current.index))
            cursor += 1
        }

        return spreads
    }

    /// Resolves the spread containing `anchor` (setting `anchorIndex` to `anchor` when paired).
    public static func resolveSpread(
        forAnchor anchor: Int,
        items: [SpreadItemDescriptor],
        configuration: SpreadConfiguration,
        viewportSize: CGSize,
        quarterTurns: Int = 0
    ) -> PageSpread? {
        guard !items.isEmpty else { return nil }
        let spreads = buildSpreads(
            items: items,
            configuration: configuration,
            viewportSize: viewportSize,
            quarterTurns: quarterTurns
        )
        guard let found = spreads.first(where: { $0.contains(anchor) }) else {
            return spreads.first
        }
        switch found {
        case .solo:
            return found
        case .pair(let leftIndex, let rightIndex, _):
            return .pair(leftIndex: leftIndex, rightIndex: rightIndex, anchorIndex: anchor)
        }
    }

    /// Returns the anchor index of the next spread, or `nil` at the end.
    public static func nextAnchor(
        from anchor: Int,
        items: [SpreadItemDescriptor],
        configuration: SpreadConfiguration,
        viewportSize: CGSize,
        quarterTurns: Int = 0
    ) -> Int? {
        let spreads = buildSpreads(
            items: items,
            configuration: configuration,
            viewportSize: viewportSize,
            quarterTurns: quarterTurns
        )
        guard let pos = spreads.firstIndex(where: { $0.contains(anchor) }),
              pos + 1 < spreads.count else {
            return nil
        }
        return spreads[pos + 1].anchorIndex
    }

    /// Returns the anchor index of the previous spread, or `nil` at the start.
    public static func previousAnchor(
        from anchor: Int,
        items: [SpreadItemDescriptor],
        configuration: SpreadConfiguration,
        viewportSize: CGSize,
        quarterTurns: Int = 0
    ) -> Int? {
        let spreads = buildSpreads(
            items: items,
            configuration: configuration,
            viewportSize: viewportSize,
            quarterTurns: quarterTurns
        )
        guard let pos = spreads.firstIndex(where: { $0.contains(anchor) }),
              pos > 0 else {
            return nil
        }
        return spreads[pos - 1].anchorIndex
    }

    /// Human-readable page counter label in visual reading order (`FR-014`).
    public static func displayLabel(for spread: PageSpread, totalCount: Int) -> String {
        switch spread {
        case .solo(let index):
            return "\(index + 1) / \(totalCount)"
        case .pair(let leftIndex, let rightIndex, _):
            return "\(leftIndex + 1)–\(rightIndex + 1) / \(totalCount)"
        }
    }

    /// VoiceOver announcement string for the active spread (`FR-013`).
    public static func voiceOverLabel(
        for spread: PageSpread,
        totalCount: Int,
        soloFormat: String = "Page %d of %d",
        pairFormat: String = "Pages %d and %d of %d"
    ) -> String {
        switch spread {
        case .solo(let index):
            return String(format: soloFormat, index + 1, totalCount)
        case .pair(let leftIndex, let rightIndex, _):
            return String(format: pairFormat, leftIndex + 1, rightIndex + 1, totalCount)
        }
    }
}
