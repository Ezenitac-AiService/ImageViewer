import CoreGraphics
import ImageViewerCore
import Testing

@Suite("SpreadPlanner — 4 Combinations, Navigation, Auto-Wide & Solo Rules")
struct SpreadPlannerTests {
    private static let wideViewport = CGSize(width: 1600, height: 1000)   // 1.6 >= 1.2
    private static let narrowViewport = CGSize(width: 1000, height: 1000) // 1.0 < 1.2

    private func portraitItems(count: Int) -> [SpreadItemDescriptor] {
        (0..<count).map { index in
            SpreadItemDescriptor(index: index, mediaKind: .image, frameCount: 1, pixelWidth: 800, pixelHeight: 1200)
        }
    }

    @Test("All 4 combinations match exact [Left | Right] and [Solo] ordering on 6 and 7 portrait pages")
    func fourCombinations() {
        let items6 = portraitItems(count: 6)
        let items7 = portraitItems(count: 7)

        // Case 1: LTR + Odd+Even
        let c1 = SpreadConfiguration(layoutMode: .twoPage, readingDirection: .leftToRight, pairingOffset: .oddEven)
        #expect(SpreadPlanner.buildSpreads(items: items6, configuration: c1, viewportSize: Self.wideViewport) == [
            .pair(leftIndex: 0, rightIndex: 1, anchorIndex: 0),
            .pair(leftIndex: 2, rightIndex: 3, anchorIndex: 2),
            .pair(leftIndex: 4, rightIndex: 5, anchorIndex: 4),
        ])

        // Case 2: LTR + Shifted Even+Odd (cover first)
        let c2 = SpreadConfiguration(layoutMode: .twoPage, readingDirection: .leftToRight, pairingOffset: .shiftedEvenOdd)
        #expect(SpreadPlanner.buildSpreads(items: items7, configuration: c2, viewportSize: Self.wideViewport) == [
            .solo(index: 0),
            .pair(leftIndex: 1, rightIndex: 2, anchorIndex: 1),
            .pair(leftIndex: 3, rightIndex: 4, anchorIndex: 3),
            .pair(leftIndex: 5, rightIndex: 6, anchorIndex: 5),
        ])

        // Case 3: RTL + Odd+Even
        let c3 = SpreadConfiguration(layoutMode: .twoPage, readingDirection: .rightToLeft, pairingOffset: .oddEven)
        #expect(SpreadPlanner.buildSpreads(items: items6, configuration: c3, viewportSize: Self.wideViewport) == [
            .pair(leftIndex: 1, rightIndex: 0, anchorIndex: 0),
            .pair(leftIndex: 3, rightIndex: 2, anchorIndex: 2),
            .pair(leftIndex: 5, rightIndex: 4, anchorIndex: 4),
        ])

        // Case 4: RTL + Shifted Even+Odd (cover first)
        let c4 = SpreadConfiguration(layoutMode: .twoPage, readingDirection: .rightToLeft, pairingOffset: .shiftedEvenOdd)
        #expect(SpreadPlanner.buildSpreads(items: items7, configuration: c4, viewportSize: Self.wideViewport) == [
            .solo(index: 0),
            .pair(leftIndex: 2, rightIndex: 1, anchorIndex: 1),
            .pair(leftIndex: 4, rightIndex: 3, anchorIndex: 3),
            .pair(leftIndex: 6, rightIndex: 5, anchorIndex: 5),
        ])
    }

    @Test("Odd trailing page and single-item folder degrade to solo")
    func oddAndSingleItem() {
        let config = SpreadConfiguration(layoutMode: .twoPage, readingDirection: .leftToRight, pairingOffset: .oddEven)
        #expect(SpreadPlanner.buildSpreads(items: portraitItems(count: 1), configuration: config, viewportSize: Self.wideViewport) == [
            .solo(index: 0),
        ])
        #expect(SpreadPlanner.buildSpreads(items: portraitItems(count: 5), configuration: config, viewportSize: Self.wideViewport) == [
            .pair(leftIndex: 0, rightIndex: 1, anchorIndex: 0),
            .pair(leftIndex: 2, rightIndex: 3, anchorIndex: 2),
            .solo(index: 4),
        ])

        let shifted = SpreadConfiguration(layoutMode: .twoPage, readingDirection: .leftToRight, pairingOffset: .shiftedEvenOdd)
        #expect(SpreadPlanner.buildSpreads(items: portraitItems(count: 4), configuration: shifted, viewportSize: Self.wideViewport) == [
            .solo(index: 0),
            .pair(leftIndex: 1, rightIndex: 2, anchorIndex: 1),
            .solo(index: 3),
        ])
    }

    @Test("Toggling direction and pairing offset keeps anchor page visible")
    func anchorPreservation() {
        let items = portraitItems(count: 7)
        let anchor = 3
        let ltr = SpreadConfiguration(layoutMode: .twoPage, readingDirection: .leftToRight, pairingOffset: .oddEven)
        let rtl = SpreadConfiguration(layoutMode: .twoPage, readingDirection: .rightToLeft, pairingOffset: .oddEven)
        let shifted = SpreadConfiguration(layoutMode: .twoPage, readingDirection: .leftToRight, pairingOffset: .shiftedEvenOdd)

        let sLTR = SpreadPlanner.resolveSpread(forAnchor: anchor, items: items, configuration: ltr, viewportSize: Self.wideViewport)
        let sRTL = SpreadPlanner.resolveSpread(forAnchor: anchor, items: items, configuration: rtl, viewportSize: Self.wideViewport)
        let sShifted = SpreadPlanner.resolveSpread(forAnchor: anchor, items: items, configuration: shifted, viewportSize: Self.wideViewport)

        #expect(sLTR == .pair(leftIndex: 2, rightIndex: 3, anchorIndex: 3))
        #expect(sRTL == .pair(leftIndex: 3, rightIndex: 2, anchorIndex: 3))
        #expect(sShifted == .pair(leftIndex: 3, rightIndex: 4, anchorIndex: 3))
        #expect(sLTR?.contains(anchor) == true)
        #expect(sRTL?.contains(anchor) == true)
        #expect(sShifted?.contains(anchor) == true)
    }

    @Test("displayLabel and voiceOverLabel format reading order accurately")
    func labels() {
        #expect(SpreadPlanner.displayLabel(for: .solo(index: 0), totalCount: 10) == "1 / 10")
        #expect(SpreadPlanner.displayLabel(for: .pair(leftIndex: 0, rightIndex: 1, anchorIndex: 0), totalCount: 10) == "1–2 / 10")
        #expect(SpreadPlanner.displayLabel(for: .pair(leftIndex: 1, rightIndex: 0, anchorIndex: 0), totalCount: 10) == "2–1 / 10")

        #expect(SpreadPlanner.voiceOverLabel(for: .solo(index: 0), totalCount: 10) == "Page 1 of 10")
        #expect(SpreadPlanner.voiceOverLabel(for: .pair(leftIndex: 1, rightIndex: 2, anchorIndex: 1), totalCount: 10) == "Pages 2 and 3 of 10")
    }

    @Test("Forward and backward navigation are exact inverses across all 4 cases")
    func navigationRoundTrip() {
        let items = portraitItems(count: 7)
        for direction in ReadingDirection.allCases {
            for offset in SpreadPairingOffset.allCases {
                let config = SpreadConfiguration(layoutMode: .twoPage, readingDirection: direction, pairingOffset: offset)
                let spreads = SpreadPlanner.buildSpreads(items: items, configuration: config, viewportSize: Self.wideViewport)

                var visitedForward: [Int] = []
                var current: Int? = spreads.first?.anchorIndex
                while let idx = current {
                    visitedForward.append(idx)
                    current = SpreadPlanner.nextAnchor(from: idx, items: items, configuration: config, viewportSize: Self.wideViewport)
                }
                #expect(visitedForward == spreads.map(\.anchorIndex))

                var visitedBackward: [Int] = []
                current = spreads.last?.anchorIndex
                while let idx = current {
                    visitedBackward.append(idx)
                    current = SpreadPlanner.previousAnchor(from: idx, items: items, configuration: config, viewportSize: Self.wideViewport)
                }
                #expect(visitedBackward.reversed() == spreads.map(\.anchorIndex))
            }
        }
    }

    @Test("isViewportWide enforces 1.2 ratio threshold and rejects invalid dimensions")
    func viewportThreshold() {
        #expect(!SpreadPlanner.isViewportWide(width: 1190, height: 1000))
        #expect(SpreadPlanner.isViewportWide(width: 1200, height: 1000))
        #expect(SpreadPlanner.isViewportWide(width: 1500, height: 1000))
        #expect(!SpreadPlanner.isViewportWide(width: 1200, height: 0))
        #expect(!SpreadPlanner.isViewportWide(width: .nan, height: 1000))
        #expect(!SpreadPlanner.isViewportWide(width: 1200, height: .infinity))

        let auto = SpreadConfiguration(layoutMode: .autoWhenWide, readingDirection: .leftToRight, pairingOffset: .oddEven)
        let items = portraitItems(count: 4)
        #expect(SpreadPlanner.buildSpreads(items: items, configuration: auto, viewportSize: Self.narrowViewport).allSatisfy { !$0.isPaired })
        #expect(SpreadPlanner.buildSpreads(items: items, configuration: auto, viewportSize: Self.wideViewport).count == 2)
    }

    @Test("Wide merged double-page spread displays solo and resumes pairing right after")
    func wideMergedSpreadAndResume() {
        let items = [
            SpreadItemDescriptor(index: 0, pixelWidth: 800, pixelHeight: 1200),  // portrait
            SpreadItemDescriptor(index: 1, pixelWidth: 1600, pixelHeight: 1200), // wide merged spread (1.33 vs ~0.67*1.35=0.90)
            SpreadItemDescriptor(index: 2, pixelWidth: 800, pixelHeight: 1200),  // portrait
            SpreadItemDescriptor(index: 3, pixelWidth: 800, pixelHeight: 1200),  // portrait
        ]
        let config = SpreadConfiguration(layoutMode: .twoPage, readingDirection: .leftToRight, pairingOffset: .oddEven)
        #expect(SpreadPlanner.buildSpreads(items: items, configuration: config, viewportSize: Self.wideViewport) == [
            .solo(index: 0),
            .solo(index: 1),
            .pair(leftIndex: 2, rightIndex: 3, anchorIndex: 2),
        ])
    }

    @Test("Wide detection handles no portrait baseline, near-square pages, and EXIF/view rotation")
    func wideDetectionEdgeCases() {
        // No portrait baseline yet: landscape image (> 1.0) is solo.
        let singleLandscape = SpreadItemDescriptor(index: 0, pixelWidth: 1200, pixelHeight: 1000)
        #expect(SpreadPlanner.isWideMergedSpread(singleLandscape, baselinePortraitAspect: nil))

        // Near-square page (1.02) relative to near-square portrait baseline (0.95): 0.95 * 1.35 = 1.2825 -> NOT false positive.
        let nearSquare = SpreadItemDescriptor(index: 1, pixelWidth: 1020, pixelHeight: 1000)
        #expect(!SpreadPlanner.isWideMergedSpread(nearSquare, baselinePortraitAspect: 0.95))

        // Portrait raw dimensions rotated 90 degrees via EXIF become landscape.
        let exifRotated = SpreadItemDescriptor(index: 2, pixelWidth: 800, pixelHeight: 1600, exifOrientation: .right)
        #expect(SpreadPlanner.isWideMergedSpread(exifRotated, baselinePortraitAspect: 0.67, quarterTurns: 0))
        // Extra 90-degree view rotation brings it back to portrait.
        #expect(!SpreadPlanner.isWideMergedSpread(exifRotated, baselinePortraitAspect: 0.67, quarterTurns: 1))
    }

    @Test("Videos and animated multi-frame images always display solo")
    func videoAndAnimatedSolo() {
        let items = [
            SpreadItemDescriptor(index: 0, mediaKind: .image, frameCount: 1, pixelWidth: 800, pixelHeight: 1200),
            SpreadItemDescriptor(index: 1, mediaKind: .video, frameCount: 1, pixelWidth: 800, pixelHeight: 1200),
            SpreadItemDescriptor(index: 2, mediaKind: .image, frameCount: 12, pixelWidth: 800, pixelHeight: 1200),
            SpreadItemDescriptor(index: 3, mediaKind: .image, frameCount: 1, pixelWidth: 800, pixelHeight: 1200),
            SpreadItemDescriptor(index: 4, mediaKind: .image, frameCount: 1, pixelWidth: 800, pixelHeight: 1200),
        ]
        let config = SpreadConfiguration(layoutMode: .twoPage, readingDirection: .leftToRight, pairingOffset: .oddEven)
        #expect(SpreadPlanner.buildSpreads(items: items, configuration: config, viewportSize: Self.wideViewport) == [
            .solo(index: 0),
            .solo(index: 1),
            .solo(index: 2),
            .pair(leftIndex: 3, rightIndex: 4, anchorIndex: 3),
        ])
    }
}
