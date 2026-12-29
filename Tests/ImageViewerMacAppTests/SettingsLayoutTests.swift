import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// Ensures localized Settings pop-up pickers fit their options without ellipsis truncation (`028` FR-004).
@Suite("Settings picker layout", .serialized)
@MainActor
struct SettingsLayoutTests {
    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    private func requiredPopUpWidth(for title: String) -> CGFloat {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = .regular
        button.font = .systemFont(ofSize: NSFont.systemFontSize(for: .regular))
        button.addItem(withTitle: title)
        button.selectItem(at: 0)
        let unbounded = NSRect(x: 0, y: 0, width: 10_000, height: 10_000)
        let cellWidth = button.cell?.cellSize(forBounds: unbounded).width ?? 0
        return max(cellWidth, button.intrinsicContentSize.width)
    }

    @Test("Filename Sort Order picker fits every sort option in ko and en", arguments: [AppLocale.ko, .en])
    func naturalSortModePickerFitsAllOptions(locale: AppLocale) async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        let hub = model.context.settings

        for mode in NaturalSortMode.allCases {
            model.updateGallerySettings {
                $0.locale = locale
                $0.naturalSortMode = mode
            }
            let expectedTitle = hub.text("sort.\(mode.rawValue)")

            let hosted = Hosted(SettingsView(hub: hub, maxHeight: 1500), size: CGSize(width: 480, height: 1500))
            await hosted.layout()

            if let scroll = scrollView(in: hosted.host), let document = scroll.documentView {
                #expect(
                    document.frame.width <= scroll.contentView.bounds.width + 0.5,
                    "Settings form overflows width for locale=\(locale.rawValue), mode=\(mode.rawValue)"
                )
            }

            let element = await AccessibilityTree.enabled {
                AccessibilityTree.elements(in: hosted.host).first {
                    $0.role == .popUpButton && $0.text == expectedTitle
                }
            }
            let picker = try #require(
                element,
                "Could not find NaturalSortMode picker showing '\(expectedTitle)' for locale=\(locale.rawValue)"
            )
            let frame = try #require(picker.frame, "NaturalSortMode picker has no accessibility frame")
            let needed = requiredPopUpWidth(for: expectedTitle)

            #expect(
                frame.width + 0.5 >= needed,
                "NaturalSortMode picker truncated '\(expectedTitle)' in \(locale.rawValue): actual=\(frame.width)pt < needed=\(needed)pt"
            )
        }
    }

    @Test("Language picker fits every language option in ko and en", arguments: [AppLocale.ko, .en])
    func languagePickerFitsAllOptions(locale: AppLocale) async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        let hub = model.context.settings

        model.updateGallerySettings { $0.locale = locale }
        let systemTitle = hub.text("settings.localeSystem")
        let selectedTitle = locale == .ko ? "한국어" : "English"

        let hosted = Hosted(SettingsView(hub: hub, maxHeight: 1500), size: CGSize(width: 480, height: 1500))
        await hosted.layout()

        let element = await AccessibilityTree.enabled {
            AccessibilityTree.elements(in: hosted.host).first {
                $0.role == .popUpButton && $0.text == selectedTitle
            }
        }
        let picker = try #require(
            element,
            "Could not find Language picker showing '\(selectedTitle)' for locale=\(locale.rawValue)"
        )
        let frame = try #require(picker.frame, "Language picker has no accessibility frame")

        for itemTitle in [systemTitle, "한국어", "English"] {
            let needed = requiredPopUpWidth(for: itemTitle)
            #expect(
                frame.width + 0.5 >= needed,
                "Language picker truncated '\(itemTitle)' in \(locale.rawValue): actual=\(frame.width)pt < needed=\(needed)pt"
            )
        }
    }
}
