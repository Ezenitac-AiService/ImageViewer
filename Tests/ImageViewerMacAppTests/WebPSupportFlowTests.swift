import CoreGraphics
import Foundation
import ImageIO
import ImageViewerCore
import Testing
@testable import ImageViewerMacApp

@Suite("021 WebP End-to-End Verification & Spread Solo Rules")
struct WebPSupportFlowTests {
    @Test("WebP format metadata, directory extension allowlist, and spread solo rules match spec")
    func webpAllowlistAndSpreadSolo() {
        #expect(ImageFormat.webp.rawValue == "org.webmproject.webp")
        #expect(DirectoryEnumerator.candidateExtensions.contains("webp"))

        let items = [
            SpreadItemDescriptor(index: 0, mediaKind: .image, frameCount: 1, pixelWidth: 800, pixelHeight: 1200),
            SpreadItemDescriptor(index: 1, mediaKind: .image, frameCount: 6, pixelWidth: 800, pixelHeight: 1200),
            SpreadItemDescriptor(index: 2, mediaKind: .image, frameCount: 1, pixelWidth: 800, pixelHeight: 1200),
            SpreadItemDescriptor(index: 3, mediaKind: .image, frameCount: 1, pixelWidth: 800, pixelHeight: 1200),
        ]
        let config = SpreadConfiguration(layoutMode: .twoPage, readingDirection: .leftToRight, pairingOffset: .oddEven)
        #expect(SpreadPlanner.buildSpreads(items: items, configuration: config, viewportSize: CGSize(width: 1600, height: 1000)) == [
            .solo(index: 0),
            .solo(index: 1),
            .pair(leftIndex: 2, rightIndex: 3, anchorIndex: 2),
        ])
    }

    @Test("AnimationTiming handles WebP delay normalization cleanly")
    func webpDelayNormalization() {
        #expect(AnimationTiming.normalizedDuration(nil, fallback: 0.1) == 0.1)
        #expect(AnimationTiming.normalizedDuration(.nan, fallback: 0.1) == 0.1)
        #expect(AnimationTiming.normalizedDuration(0.0, fallback: 0.1) == 0.1)
        #expect(AnimationTiming.normalizedDuration(0.08, fallback: 0.1) == 0.08)
    }

    @Test("Decodes embedded minimal 1x1 lossless VP8L WebP without skipping")
    func decodesMinimalLosslessWebP() throws {
        // Canonical 1x1 transparent lossless WebP (RIFF size = 26, VP8L chunk = 14 bytes).
        let bytes: [UInt8] = [
            0x52, 0x49, 0x46, 0x46, 0x1A, 0x00, 0x00, 0x00, // RIFF + size 26
            0x57, 0x45, 0x42, 0x50,                         // WEBP
            0x56, 0x50, 0x38, 0x4C, 0x0D, 0x00, 0x00, 0x00, // VP8L + size 13
            0x2F, 0x00, 0x00, 0x00, 0x10, 0x07, 0x10, 0x11,
            0x11, 0x88, 0x88, 0xFE, 0x07, 0x00,             // padded payload
        ]
        let data = Data(bytes)
        #expect(try MagicByteSniffer.detect(leadingBytes: data) == .webp)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary))
        #expect(image.width == 1)
        #expect(image.height == 1)
    }
}
