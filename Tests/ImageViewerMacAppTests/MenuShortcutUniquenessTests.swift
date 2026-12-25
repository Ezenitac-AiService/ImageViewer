import Foundation
import Testing
@testable import ImageViewerMacApp

/// `018` T027 (research R9): no two menu commands share a key equivalent, so the new
/// `⌥⌘R` / `⌥⌘Z` lock toggles cannot collide with an existing command.
@Suite("018 Menu shortcut uniqueness (T027)")
struct MenuShortcutUniquenessTests {
    private static let appSource = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/ImageViewerMacApp/App/ViewerCommands.swift")

    /// The whole menu bar lives in one file (`019` T004).
    private static func commandsBlock() throws -> String {
        try String(contentsOf: appSource, encoding: .utf8)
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
        #expect(all.contains(".command+.shift|\"e\""), "`019` T071: Recognize Text")
        #expect(all.contains(".command+.shift|\"k\""), "`019` T079: Read QR Code")
    }

    @Test("Every item that waits for an open prompt asks the common rule, exactly once (`019` T137)")
    func promptRule() throws {
        let block = try Self.commandsBlock()
        for item in ViewerMenuItem.allCases {
            #expect(block.components(separatedBy: ".disabled(!model.allows(.\(item)))").count == 2, "\(item)")
        }
        #expect(!block.contains("isTrashConfirmationPresented") && !block.contains("isArchivePasswordPresented"), "a rule of its own")
    }
}
