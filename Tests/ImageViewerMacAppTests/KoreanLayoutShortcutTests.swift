import AppKit
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// Letter shortcuts work with the Korean input source on, where `W` types `ㅈ` (contracts C3/C6).
@Suite("Korean layout shortcuts")
struct KoreanLayoutShortcutTests {
    @Test("Hangul letters resolve through the ⌘ layer, then the key position", arguments: [
        ("ㅁ", UInt16(0), "a"), ("ㄴ", 1, "s"), ("ㅇ", 2, "d"), ("ㄹ", 3, "f"), ("ㅈ", 13, "w"),
    ])
    func hangul(typed: String, keyCode: UInt16, letter: String) {
        #expect(GalleryKeyMap.shortcutLetter(characters: typed, commandCharacters: letter, keyCode: keyCode) == letter)
        #expect(GalleryKeyMap.shortcutLetter(characters: typed, commandCharacters: typed, keyCode: keyCode) == letter)
        #expect(GalleryKeyMap.shortcutLetter(characters: typed, commandCharacters: nil, keyCode: keyCode) == letter)
    }

    @Test("Latin layouts keep their own letters, not the ANSI position")
    func latin() {
        // AZERTY: the ANSI `Q` position (12) types `a`, and the ANSI `A` position (0) types `q`.
        #expect(GalleryKeyMap.shortcutLetter(characters: "a", commandCharacters: "a", keyCode: 12) == "a")
        #expect(GalleryKeyMap.shortcutLetter(characters: "q", commandCharacters: "q", keyCode: 0) == "q")
        #expect(GalleryKeyMap.shortcutLetter(characters: "W", commandCharacters: "w", keyCode: 13) == "w")
        #expect(GalleryKeyMap.shortcutLetter(characters: "ㅂ", commandCharacters: nil, keyCode: 12) == nil)
    }

    @Test("Real key events typed in Hangul map to the gallery commands")
    func events() throws {
        func event(_ typed: String, _ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: typed, charactersIgnoringModifiers: typed, isARepeat: false, keyCode: keyCode
            ))
        }
        #expect(GalleryKeyMap.keyCommand(for: GalleryKeyMap.shortcutLetter(for: try event("ㅈ", 13))) == .goUpKey)
        #expect(GalleryKeyMap.keyCommand(for: GalleryKeyMap.shortcutLetter(for: try event("ㄴ", 1))) == .historyBackKey)
        #expect(GalleryKeyMap.containerJumpDirection(for: GalleryKeyMap.shortcutLetter(for: try event("ㅇ", 2))) == .next)
        #expect(GalleryKeyMap.shortcutLetter(for: try event("ㅁ", 0, .command)) == "a")
    }
}
