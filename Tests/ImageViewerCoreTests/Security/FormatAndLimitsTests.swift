import Foundation
import Testing
@testable import ImageViewerCore

@Suite("FormatAllowlist & ResourceLimits Tests")
struct FormatAndLimitsTests {
    @Test("Concrete leaf UTI list excludes abstract and scriptable/document formats")
    func concreteLeafUTIsOnly() {
        let utis = FormatAllowlist.allowedUTIs
        #expect(utis.count == ImageFormat.allCases.count)
        #expect(utis.contains("public.jpeg"))
        #expect(utis.contains("public.png"))
        #expect(utis.contains("public.heic"))
        #expect(utis.contains("public.heics"))
        #expect(utis.contains("org.webmproject.webp"))
        #expect(utis.contains("public.avif"))
        #expect(!utis.contains("public.image"))
        #expect(!utis.contains("public.svg-image"))
        #expect(!utis.contains("com.adobe.pdf"))
        #expect(!utis.contains("com.adobe.encapsulated-postscript"))
        #expect(!utis.contains("com.adobe.postscript"))
        #expect(!utis.contains("public.html"))
    }

    @Test("ResourceLimits clamps pixel cap into 10...1000 MP and cache into 1...8")
    func resourceLimitClamping() {
        let low = ResourceLimits(maxPixelCount: 1_000, maxDecodedCacheEntries: 0)
        #expect(low.maxPixelCount == 10_000_000)
        #expect(low.maxDecodedCacheEntries == 1)

        let high = ResourceLimits(maxPixelCount: 50_000_000_000, maxDecodedCacheEntries: 99)
        #expect(high.maxPixelCount == 1_000_000_000)
        #expect(high.maxDecodedCacheEntries == 8)

        let defaults = ResourceLimits.default
        #expect(defaults.maxPixelCount == 150_000_000)
        #expect(defaults.maxCompressedFileBytes == 536_870_912)
        #expect(defaults.maxAnimationStreamBytes == 536_870_912)
        #expect(defaults.maxDecodedCacheEntries == 8)
        #expect(defaults.maxSettingsFileBytes == 65_536)
        #expect(defaults.defaultMinFrameDelaySeconds == 0.1)
    }

    @Test("Overflow-safe dimension and byte calculation rejects wraparound bombs")
    func overflowSafeMath() throws {
        let bytes = try OverflowMath.rgbaByteCount(width: 100, height: 200)
        #expect(bytes == 80_000)

        #expect(throws: ViewerError.arithmeticOverflow) {
            _ = try OverflowMath.rgbaByteCount(width: Int.max, height: 2)
        }
        #expect(throws: ViewerError.arithmeticOverflow) {
            _ = try OverflowMath.pixelCount(width: Int.max, height: 2)
        }
        #expect(throws: ViewerError.pixelLimitExceeded) {
            try OverflowMath.validatePixelCount(width: 20_000, height: 20_000, limit: 150_000_000)
        }
    }

    @Test("Property check: checked pixel count never returns negative values", arguments: [
        (0, 0), (1, 1), (1920, 1080), (4096, 4096), (10_000, 10_000), (-5, 10)
    ])
    func nonNegativePixelCounts(pair: (Int, Int)) {
        if pair.0 < 0 || pair.1 < 0 {
            #expect(throws: ViewerError.arithmeticOverflow) {
                _ = try OverflowMath.pixelCount(width: pair.0, height: pair.1)
            }
        } else {
            let result = try? OverflowMath.pixelCount(width: pair.0, height: pair.1)
            #expect((result ?? -1) >= 0)
        }
    }
}
