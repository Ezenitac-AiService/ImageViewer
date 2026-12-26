import Foundation

/// Redacts full host directory paths (CWE-532) and strips control/ANSI sequences (CWE-117).
public enum LogRedactor {
    private static let ansiEscapePattern = try! NSRegularExpression(pattern: "\u{1B}\\[[0-9;]*[A-Za-z]")
    private static let unixPathPattern = try! NSRegularExpression(pattern: "/(?:[A-Za-z0-9._-]+/)+([A-Za-z0-9._-]+)")

    public static func sanitize(_ message: String) -> String {
        // Before anything is removed: what is removed can be all that shows where a path begins (`019` T144).
        var result = withoutFolders(message)
        let fullRange = NSRange(result.startIndex..<result.endIndex, in: result)
        result = ansiEscapePattern.stringByReplacingMatches(in: result, options: [], range: fullRange, withTemplate: "")

        // A path of plain letters directly after another letter.
        let pathRange = NSRange(result.startIndex..<result.endIndex, in: result)
        result = unixPathPattern.stringByReplacingMatches(in: result, options: [], range: pathRange, withTemplate: "<redacted>/$1")

        return String(String.UnicodeScalarView(result.unicodeScalars.filter { !isRemoved($0) }))
    }

    /// Everything from the first `/` that begins a path to the last `/` is replaced (`019` research R18).
    private static func withoutFolders(_ message: String) -> String {
        let scalars = Array(message.unicodeScalars)
        guard let last = scalars.lastIndex(of: "/"), let first = firstPath(in: scalars), first < last else { return message }
        var result = String.UnicodeScalarView(scalars[..<first])
        result.append(contentsOf: "<redacted>".unicodeScalars)
        result.append(contentsOf: scalars[last...])
        return String(result)
    }

    private static func firstPath(in scalars: [Unicode.Scalar]) -> Int? {
        var canBegin = true
        var index = 0
        while index < scalars.count {
            if let end = endOfCode(at: index, in: scalars) {
                (canBegin, index) = (true, end)
                continue
            }
            if !canBegin, scalars[index] == "/", isTopFolder(after: index, in: scalars) { return index }
            if canBegin, scalars[index] == "/" {
                // What is removed later does not count as the next character.
                let next = scalars[(index + 1)...].first { !isRemoved($0) }
                guard let next else { return nil }
                if !next.properties.isWhitespace { return index }
            }
            canBegin = canStandBeforePath(scalars[index])
            index += 1
        }
        return nil
    }

    /// The folders at the top of a Mac below which names of the user stand. Where nothing else shows that a path begins, as directly
    /// after a letter or a bracket, their name does. Every other sign can belong to a folder: `여행 (2024)/a.png`.
    private static let topFolders = ["users", "volumes", "private", "var", "tmp", "network", "library", "applications", "system", "opt", "usr", "home"]
        .map { Array("\($0)/".unicodeScalars) }

    private static func isTopFolder(after slash: Int, in scalars: [Unicode.Scalar]) -> Bool {
        let next = Array(scalars[(slash + 1)...].lazy.filter { !isRemoved($0) }.prefix(13)).map { $0.properties.lowercaseMapping }
        return topFolders.contains { name in next.count >= name.count && zip(name, next).allSatisfy { String($0) == $1 } }
    }

    /// Where the ANSI code that starts here ends.
    private static func endOfCode(at index: Int, in scalars: [Unicode.Scalar]) -> Int? {
        guard scalars[index] == "\u{1B}", index + 1 < scalars.count, scalars[index + 1] == "[" else { return nil }
        var end = index + 2
        while end < scalars.count, ("0"..."9").contains(scalars[end]) || scalars[end] == ";" { end += 1 }
        guard end < scalars.count, ("a"..."z").contains(scalars[end]) || ("A"..."Z").contains(scalars[end]) else { return nil }
        return end + 1
    }

    private static func canStandBeforePath(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.properties.isWhitespace || "\"'`,;:=<>|".unicodeScalars.contains(scalar) { return true }
        return switch scalar.properties.generalCategory {
        case .control, .format, .initialPunctuation, .finalPunctuation, .openPunctuation: true
        case .dashPunctuation: scalar != "-"
        default: false
        }
    }

    /// Characters that break a line or turn the order of the text around. The marks U+200E and U+200F and the joiners stay,
    /// because some scripts and emoji need them.
    private static func isRemoved(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00...0x1F, 0x7F...0x9F, 0x2028...0x2029, 0x202A...0x202E, 0x2066...0x2069: true
        default: false
        }
    }
}
