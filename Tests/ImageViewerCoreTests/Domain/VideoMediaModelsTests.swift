import Foundation
import Testing
@testable import ImageViewerCore

@Suite("016 Video Media Models, Magic Bytes, Separation & Settings Tests")
struct VideoMediaModelsTests {
    @Test("VideoMagicByteSniffer accepts valid MP4/MOV/M4V ISO BMFF headers (V3)")
    func acceptsValidVideoHeaders() throws {
        func makeFTYP(_ brand: String) -> Data {
            var bytes: [UInt8] = [0x00, 0x00, 0x00, 0x18] // box size
            bytes.append(contentsOf: "ftyp".utf8)
            bytes.append(contentsOf: brand.utf8)
            bytes.append(contentsOf: [0x00, 0x00, 0x00, 0x00])
            return Data(bytes)
        }

        #expect(try VideoMagicByteSniffer.detect(leadingBytes: makeFTYP("isom")) == .mp4)
        #expect(try VideoMagicByteSniffer.detect(leadingBytes: makeFTYP("mp42")) == .mp4)
        #expect(try VideoMagicByteSniffer.detect(leadingBytes: makeFTYP("avc1")) == .mp4)
        #expect(try VideoMagicByteSniffer.detect(leadingBytes: makeFTYP("qt  ")) == .mov)
        #expect(try VideoMagicByteSniffer.detect(leadingBytes: makeFTYP("M4V ")) == .m4v)
    }

    @Test("VideoMagicByteSniffer rejects disguised scriptable payloads and image-only ftyp brands (V3)")
    func rejectsSpoofedAndImageHeaders() {
        let spoofed = [
            Data("<svg xmlns='http://www.w3.org/2000/svg'></svg>".utf8),
            Data("<!doctype html><html></html>".utf8),
            Data("%PDF-1.7\n".utf8),
            Data([0x00, 0x00, 0x00, 0x18] + Array("ftypheic".utf8)),
            Data([0x00, 0x00, 0x00, 0x18] + Array("ftypavif".utf8)),
        ]
        for payload in spoofed {
            #expect(throws: (any Error).self) {
                _ = try VideoMagicByteSniffer.detect(leadingBytes: payload)
            }
        }
        #expect(throws: ViewerError.unsupportedFormat) {
            _ = try VideoMagicByteSniffer.detect(leadingBytes: Data())
        }
    }

    @Test("DirectoryEnumerator keeps videoExtensions strictly separate from candidateExtensions (V4, Q3: A)")
    func videoExtensionsAreSeparateFromImages() {
        #expect(DirectoryEnumerator.videoExtensions == ["mp4", "mov", "m4v", "webm"])
        #expect(DirectoryEnumerator.candidateExtensions.isDisjoint(with: DirectoryEnumerator.videoExtensions))
    }

    @Test("ImageEntry defaults mediaKind to .image for backward compatibility (W3)")
    func imageEntryDefaultsToImage() {
        let entry = ImageEntry(id: "a.png", url: URL(fileURLWithPath: "/tmp/a.png"), detectedFormat: .png, fileSizeBytes: 1)
        #expect(entry.mediaKind == .image)
    }

    @Test("AppSettings loads legacy JSON without video fields as muted autoplay + loop true (Q2: A)")
    func legacySettingsDefaultVideoFieldsToTrue() throws {
        let legacyJSON = #"{"schemaVersion":1,"locale":"ko","maxPixelMegapixels":150,"slideshowIntervalSeconds":3.0}"#
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.videoAutoplayEnabled == true)
        #expect(decoded.videoMutedByDefault == true)
        #expect(decoded.videoLoopEnabled == true)
    }
}
