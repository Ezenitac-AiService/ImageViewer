import Foundation
import Testing
@testable import ImageViewerCore

@Suite("012 NaturalFilenameComparator 5-Rule & Settings Tests")
struct NaturalFilenameComparatorTests {
    @Test("Basic numeric ordering, decimal-dot split, and unsigned hyphen/plus")
    func numericAndPunctuationRules() {
        let sorted = ["page10.png", "page2.png", "1.10.jpg", "1.2.jpg", "-10.jpg", "-2.jpg"]
            .sorted { NaturalFilenameComparator.isOrderedBefore($0, $1) }
        #expect(sorted == ["-2.jpg", "-10.jpg", "1.2.jpg", "1.10.jpg", "page2.png", "page10.png"])
    }

    @Test("Deferred leading-zero tie-break and fullwidth/NFD normalization")
    func deferredZeroAndNormalization() {
        let multi = ["01권 03화.jpg", "1권 02화.jpg"].sorted {
            NaturalFilenameComparator.isOrderedBefore($0, $1)
        }
        #expect(multi == ["1권 02화.jpg", "01권 03화.jpg"])

        let zeros = ["1.jpg", "01.jpg", "001.jpg"].sorted {
            NaturalFilenameComparator.isOrderedBefore($0, $1)
        }
        #expect(zeros == ["001.jpg", "01.jpg", "1.jpg"])

        let fullwidth = ["2권.jpg", "１권.jpg"].sorted {
            NaturalFilenameComparator.isOrderedBefore($0, $1)
        }
        #expect(fullwidth == ["１권.jpg", "2권.jpg"])

        let nfd = "한글_01.jpg".decomposedStringWithCanonicalMapping
        let nfc = "한글_01.jpg".precomposedStringWithCanonicalMapping
        #expect(NaturalFilenameComparator.compare(nfd, nfc) == .orderedSame)
    }

    @Test("Path segment separation and base-name-before-extension rule")
    func pathAndExtensionRules() {
        let paths = ["1권_외전/001.jpg", "1권/002.jpg", "1권/001.jpg"].sorted {
            NaturalFilenameComparator.isOrderedBefore($0, $1)
        }
        #expect(paths == ["1권/001.jpg", "1권/002.jpg", "1권_외전/001.jpg"])

        let exts = ["01.png", "01.jpg", "01_extra.jpg"].sorted {
            NaturalFilenameComparator.isOrderedBefore($0, $1)
        }
        #expect(exts == ["01.jpg", "01.png", "01_extra.jpg"])
    }

    @Test("Arbitrary 25-digit IDs never overflow (S1) and Strict Weak Ordering holds (S2)")
    func overflowSafetyAndStrictWeakOrdering() {
        let items = [
            "20261221012345678901234568.jpg",
            "20261221012345678901234567.jpg",
            "9999999999999999999999999.jpg",
        ]
        let sorted = items.sorted { NaturalFilenameComparator.isOrderedBefore($0, $1) }
        #expect(sorted == [
            "9999999999999999999999999.jpg",
            "20261221012345678901234567.jpg",
            "20261221012345678901234568.jpg",
        ])

        for a in sorted {
            #expect(!NaturalFilenameComparator.isOrderedBefore(a, a))
        }
    }

    @Test("AppSettings loads legacy JSON without naturalSortMode as windowsCompatible")
    func legacySortModeDefault() throws {
        let json = #"{"schemaVersion":1,"locale":"ko","maxPixelMegapixels":150,"slideshowIntervalSeconds":3.0}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(decoded.naturalSortMode == .windowsCompatible)
    }
}
