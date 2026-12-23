import Foundation
import Testing

/// `018` T027 (research R9): no two menu commands share a key equivalent, so the new
/// `⌥⌘R` / `⌥⌘Z` lock toggles cannot collide with an existing command.
@Suite("018 Menu shortcut uniqueness (T027)")
struct MenuShortcutUniquenessTests {
    private static let appSource = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/ImageViewerMacApp/App/ImageViewerApp.swift")

    /// The `.commands { … }` block of the `App` scene, brace-matched.
    private static func commandsBlock() throws -> String {
        let text = try String(contentsOf: appSource, encoding: .utf8)
        guard let start = text.range(of: ".commands {") else { return "" }
        var depth = 0
        var index = text.index(before: start.upperBound)
        while index < text.endIndex {
            switch text[index] {
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth == 0 { return String(text[start.lowerBound...index]) }
            default: break
            }
            index = text.index(after: index)
        }
        return String(text[start.lowerBound...])
    }

    static func shortcuts() throws -> [String] {
        let block = try commandsBlock()
        let regex = try NSRegularExpression(pattern: #"\.keyboardShortcut\(\s*([^,]+?)\s*,\s*modifiers:\s*(\[[^\]]*\]|\.[a-z]+)\s*\)"#)
        let ns = block as NSString
        return regex.matches(in: block, range: NSRange(location: 0, length: ns.length)).map { match in
            let key = ns.substring(with: match.range(at: 1)).lowercased()
            let modifiers = ns.substring(with: match.range(at: 2))
                .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .sorted()
                .joined(separator: "+")
            return "\(modifiers)|\(key)"
        }
    }

    @Test("Every menu key equivalent is unique, and the lock toggles are present")
    func unique() throws {
        let all = try Self.shortcuts()
        #expect(all.count >= 20)
        let duplicates = Dictionary(grouping: all, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted()
        #expect(duplicates.isEmpty, "duplicate shortcuts: \(duplicates)")
        #expect(all.contains(".command+.option|\"r\""))
        #expect(all.contains(".command+.option|\"z\""))
    }
}
