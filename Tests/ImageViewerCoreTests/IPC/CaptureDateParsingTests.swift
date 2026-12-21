import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 EXIF capture date (T046, R7, contract C6)")
struct CaptureDateParsingTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)  // 2027-01-15

    @Test("Fixed POSIX yyyy:MM:dd HH:mm:ss parses in UTC-independent fixed format")
    func parsesFixedFormat() throws {
        let date = try #require(ExifCaptureDate.parse("2024:03:09 14:05:30", now: now))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = ExifCaptureDate.timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        #expect([c.year, c.month, c.day, c.hour, c.minute, c.second] == [2024, 3, 9, 14, 5, 30])
    }

    @Test("Invalid, non-string and out-of-range values become nil", arguments: [
        "2024-03-09 14:05:30", "2024:13:09 14:05:30", "0000:00:00 00:00:00", "    :  :     :  :  ",
        "1899:12:31 23:59:59", "2030:01:01 00:00:00", "2024:03:09", "garbage", "",
    ])
    func rejects(raw: String) {
        #expect(ExifCaptureDate.parse(raw, now: now) == nil)
    }

    @Test("Non-string input is rejected")
    func nonString() {
        #expect(ExifCaptureDate.parse(NSNumber(value: 5), now: now) == nil)
        #expect(ExifCaptureDate.parse(nil, now: now) == nil)
    }

    @Test("Old payloads without captureDate decode as nil; new payloads round-trip")
    func payloadCompatibility() throws {
        let meta = DecodedFrameMetadata(
            generationID: 1, format: .jpeg, pixelWidth: 2, pixelHeight: 2, frameCount: 1, fileSizeBytes: 10,
            exifOrientation: .up, frameDurationSeconds: 0.1,
            colorSpace: ColorSpacePayload(canonicalName: nil, iccProfileData: nil),
            declaredPixelFormat: .bgra8, captureDate: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let encoded = try JSONEncoder().encode(meta)
        #expect(try JSONDecoder().decode(DecodedFrameMetadata.self, from: encoded).captureDate == meta.captureDate)

        var object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "captureDate")
        let legacy = try JSONSerialization.data(withJSONObject: object)
        #expect(try JSONDecoder().decode(DecodedFrameMetadata.self, from: legacy).captureDate == nil)
    }
}
