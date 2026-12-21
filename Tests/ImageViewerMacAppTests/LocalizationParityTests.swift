import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("017 Localization parity and accessibility audit (T063, C7, FR-010)", .serialized)
@MainActor
struct LocalizationParityTests {
    private static let sourceRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/ImageViewerMacApp")

    private func table(_ language: String) throws -> [String: String] {
        let url = Self.sourceRoot.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }

    @Test("ko and en define exactly the same keys, with non-empty values")
    func parity() throws {
        let ko = try table("ko")
        let en = try table("en")
        #expect(Set(ko.keys) == Set(en.keys))
        #expect(ko.values.allSatisfy { !$0.isEmpty })
        #expect(en.values.allSatisfy { !$0.isEmpty })
    }

    @Test("Every 017 key prefix exists in both languages")
    func prefixes() throws {
        let ko = try table("ko")
        for prefix in ["toolbar.", "breadcrumb.", "summary.", "sort.", "browser.justified", "sidebar.", "favorites.",
                       "filter.", "boundary.", "container.", "history.", "settings.017.", "card."] {
            #expect(ko.keys.contains { $0.hasPrefix(prefix) }, "missing prefix \(prefix)")
        }
    }

    @Test("Every literal localized(\"…\") key in the app sources is defined")
    func literalKeysDefined() throws {
        let ko = try table("ko")
        let files = try FileManager.default.subpathsOfDirectory(atPath: Self.sourceRoot.path).filter { $0.hasSuffix(".swift") }
        let regex = try NSRegularExpression(pattern: #"localized\("([A-Za-z0-9_.]+)"\)"#)
        var missing: [String] = []
        for file in files {
            let text = try String(contentsOf: Self.sourceRoot.appendingPathComponent(file), encoding: .utf8)
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let key = String(text[Range(match.range(at: 1), in: text)!])
                if ko[key] == nil { missing.append("\(file): \(key)") }
            }
        }
        #expect(missing.isEmpty, "\(missing)")
    }

    @Test("Format placeholders match between ko and en")
    func placeholders() throws {
        let ko = try table("ko")
        let en = try table("en")
        let regex = try NSRegularExpression(pattern: #"%(\d\$)?[@dlf]"#)
        func specs(_ s: String) -> [String] {
            regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) }.sorted()
        }
        for (key, value) in en {
            #expect(specs(value) == specs(ko[key] ?? ""), "\(key)")
        }
    }

    @Test("Breadcrumb, tree and favorite names are sanitized before display")
    func redactorCoverage() throws {
        let files = ["App/UnifiedToolbarView.swift", "App/GallerySidebarView.swift", "App/FavoritesMenu.swift", "App/BrowserCardView.swift"]
        let regex = try NSRegularExpression(pattern: #"(Text|Label|Button)\((segment\.name|favorite\.displayName|item\.name|content\.item\.name)[,)]"#)
        for file in files {
            let text = try String(contentsOf: Self.sourceRoot.appendingPathComponent(file), encoding: .utf8)
            let raw = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            #expect(raw.isEmpty, "unsanitized display name in \(file)")
        }
    }

    /// SwiftUI builds no accessibility tree in a headless test process, so this audits the sources:
    /// every icon-only `Button`/`Menu` (a `label:` closure whose content is an `Image`) in the `017`
    /// views must carry `.accessibilityLabel` before the next control starts (FR-010).
    @Test("Icon-only controls in the 017 views declare accessibility labels")
    func accessibilityLabels() throws {
        let files = ["App/UnifiedToolbarView.swift", "App/GallerySidebarView.swift", "App/FilterBarView.swift",
                     "App/FavoritesMenu.swift", "App/ThumbnailBrowserView.swift"]
        var unlabeled: [String] = []
        var audited = 0
        for file in files {
            let lines = try String(contentsOf: Self.sourceRoot.appendingPathComponent(file), encoding: .utf8)
                .components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where line.contains("} label: {") {
                let next = lines[(index + 1)...].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
                guard next.trimmingCharacters(in: .whitespaces).hasPrefix("Image(") else { continue }
                audited += 1
                let window = lines[index..<min(lines.count, index + 16)]
                let ownWindow = window.prefix { !$0.contains("Button {") || $0 == line }
                if !ownWindow.contains(where: { $0.contains(".accessibilityLabel(") }) {
                    unlabeled.append("\(file):\(index + 1)")
                }
            }
        }
        #expect(audited > 0)
        #expect(unlabeled.isEmpty, "\(unlabeled)")
    }
}
