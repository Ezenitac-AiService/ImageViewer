import Foundation

/// Zero-trust parser for `kCGImagePropertyExifDateTimeOriginal` (`017`, research R7, contract C6).
/// Runs inside `DecoderService.xpc`; values outside `1900-01-01 ... now + 1 day` become `nil`.
public enum ExifCaptureDate {
    /// EXIF carries no zone; a fixed zone keeps ordering deterministic.
    public static let timeZone = TimeZone(secondsFromGMT: 0)!
    public static let maxLength = 19

    public static func parse(_ raw: Any?, now: Date = Date()) -> Date? {
        guard let text = raw as? String, text.utf8.count == maxLength else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.isLenient = false
        guard let date = formatter.date(from: text) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let lower = calendar.date(from: DateComponents(year: 1900, month: 1, day: 1)),
              date >= lower, date <= now.addingTimeInterval(86_400) else { return nil }
        return date
    }
}
