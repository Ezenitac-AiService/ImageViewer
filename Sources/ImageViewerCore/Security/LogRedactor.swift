import Foundation

/// Redacts full host directory paths (CWE-532) and strips control/ANSI sequences (CWE-117).
public enum LogRedactor {
    private static let ansiEscapePattern = try! NSRegularExpression(pattern: "\u{1B}\\[[0-9;]*[A-Za-z]")
    private static let unixPathPattern = try! NSRegularExpression(pattern: "/(?:[A-Za-z0-9._-]+/)+([A-Za-z0-9._-]+)")

    public static func sanitize(_ message: String) -> String {
        var result = message
        // Strip ANSI escape sequences.
        let fullRange = NSRange(result.startIndex..<result.endIndex, in: result)
        result = ansiEscapePattern.stringByReplacingMatches(in: result, options: [], range: fullRange, withTemplate: "")

        // Redact absolute host paths down to <redacted>/<basename>.
        let pathRange = NSRange(result.startIndex..<result.endIndex, in: result)
        result = unixPathPattern.stringByReplacingMatches(in: result, options: [], range: pathRange, withTemplate: "<redacted>/$1")

        // Strip CR/LF and other ASCII control characters.
        result = String(result.unicodeScalars.filter { scalar in
            !(scalar.value < 0x20 || scalar.value == 0x7F)
        })
        return result
    }
}
