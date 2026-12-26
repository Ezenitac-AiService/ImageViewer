import AppKit
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T129: the message without a picture can be read on the black canvas.
@Suite("019 Message on the empty canvas (T129)")
@MainActor
struct EmptyCanvasMessageTests {
    private func rendered(_ text: String, _ appearance: NSAppearance.Name, width: CGFloat) throws -> Rendered {
        try Rendered(EmptyCanvasMessage(text: text).background(Color.black), appearance, size: CGSize(width: width, height: 200))
    }

    @Test("It has enough contrast in the light and the dark appearance, in both languages", arguments: [NSAppearance.Name.aqua, .darkAqua], ["ko", "en"])
    func contrast(appearance: NSAppearance.Name, language: String) throws {
        let text = try #require(Bundle.module(forLocalization: language)).localizedString(forKey: "empty.prompt", value: "?", table: nil)
        let brightest = try #require(try rendered(text, appearance, width: 600).values.max())
        #expect((brightest + 0.05) / 0.05 >= 4.5, "contrast \((brightest + 0.05) / 0.05) to 1")
    }

    @Test("In a narrow window it wraps and keeps a margin", arguments: ["ko", "en"])
    func narrow(language: String) throws {
        let text = try #require(Bundle.module(forLocalization: language)).localizedString(forKey: "empty.prompt", value: "?", table: nil)
        let lit = try #require(try rendered(text, .darkAqua, width: 240).inkedColumns)
        #expect(lit.lowerBound >= 8 && lit.upperBound < 232)
    }
}
