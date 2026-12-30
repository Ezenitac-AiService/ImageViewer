import Foundation
import Testing
@testable import ImageViewerCore

@Suite("014 Extended Formats & HDR/EDR Policy Tests")
struct ExtendedFormatsAndHDRTests {
    @Test("MagicByteSniffer detects authentic JXL, EXR, PSD, DDS, and HDR headers (H2, H3)")
    func detectsExtendedSignatures() throws {
        #expect(try MagicByteSniffer.detect(leadingBytes: Data([0xFF, 0x0A, 0x00, 0x00])) == .jxl)
        #expect(try MagicByteSniffer.detect(leadingBytes: Data([0x00, 0x00, 0x00, 0x0C, 0x4A, 0x58, 0x4C, 0x20, 0x0D, 0x0A, 0x87, 0x0A])) == .jxl)
        #expect(try MagicByteSniffer.detect(leadingBytes: Data([0x76, 0x2F, 0x31, 0x01, 0x02, 0x00, 0x00, 0x00])) == .exr)
        #expect(try MagicByteSniffer.detect(leadingBytes: Data("8BPS\u{00}\u{01}".utf8)) == .psd)
        #expect(try MagicByteSniffer.detect(leadingBytes: Data("DDS \u{7C}\u{00}\u{00}\u{00}".utf8)) == .dds)
        #expect(try MagicByteSniffer.detect(leadingBytes: Data("#?RADIANCE\n".utf8)) == .hdr)
        #expect(try MagicByteSniffer.detect(leadingBytes: Data("#?RGBE\n".utf8)) == .hdr)
    }

    @Test("Radiance HDR check is case-sensitive and rejects spoofed lowercase headers")
    func hdrCaseSensitivity() {
        #expect(throws: ViewerError.unsupportedFormat) {
            _ = try MagicByteSniffer.detect(leadingBytes: Data("#?radiance\n".utf8))
        }
    }

    @Test("FormatAllowlist intersects dynamically with available system UTIs")
    func dynamicAllowlistIntersection() {
        let filtered = FormatAllowlist.supportedUTIs(availableSystemUTIs: ["public.jpeg", "public.jpeg-xl", "public.image"])
        #expect(filtered == ["public.jpeg", "public.jpeg-xl"])
        #expect(!filtered.contains("public.image"))
        #expect(!filtered.contains("com.adobe.photoshop-image"))
    }

    @Test("HDRDisplayPolicy enables EDR strictly when all 4 conditions hold (`014` H1, `029` FR-001/FR-003)")
    func hdrPolicyLogic() {
        #expect(HDRDisplayPolicy.shouldEnableEDR(userEnabled: true, screenMaxEDR: 2.0, isFloatSurface: true, dynamicRange: .hdrLinearOrTransfer))
        #expect(!HDRDisplayPolicy.shouldEnableEDR(userEnabled: false, screenMaxEDR: 2.0, isFloatSurface: true, dynamicRange: .hdrLinearOrTransfer))
        #expect(!HDRDisplayPolicy.shouldEnableEDR(userEnabled: true, screenMaxEDR: 1.0, isFloatSurface: true, dynamicRange: .hdrLinearOrTransfer))
        #expect(!HDRDisplayPolicy.shouldEnableEDR(userEnabled: true, screenMaxEDR: 2.0, isFloatSurface: false, dynamicRange: .hdrLinearOrTransfer))
        #expect(!HDRDisplayPolicy.shouldEnableEDR(userEnabled: true, screenMaxEDR: 2.0, isFloatSurface: true, dynamicRange: .sdrWideGamut))
    }

    @Test("AppSettings loads legacy JSON without hdrDisplayEnabled as true")
    func legacyHDRDefaultTrue() throws {
        let json = #"{"schemaVersion":1,"locale":"ko","maxPixelMegapixels":150,"slideshowIntervalSeconds":3.0}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(decoded.hdrDisplayEnabled == true)
    }
}
