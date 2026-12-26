import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T065 (contract C8, FR-014, FR-023, Constitution III).
@Suite("019 Recognized text over the image (T065)", .serialized)
@MainActor
struct RecognitionOverlayTests {
    private let image = CGSize(width: 1_000, height: 500)

    private func overlay(_ text: RecognizedText, size: CGSize = CGSize(width: 1_000, height: 500)) -> RecognitionOverlayView {
        let view = RecognitionOverlayView(frame: CGRect(origin: .zero, size: size))
        view.show(text: text, selection: nil, imageSize: image, transform: ViewTransform())
        return view
    }

    private func near(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.01 && abs(a.minY - b.minY) < 0.01 && abs(a.width - b.width) < 0.01 && abs(a.height - b.height) < 0.01
    }

    private func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: window.contentView!.bounds.height - y), modifierFlags: [], timestamp: 0,
                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func window(_ content: NSView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: -6_000, y: -6_000, width: content.frame.width, height: content.frame.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = content
        return window
    }

    @Test("Marks follow the image for zoom, pan, and every rotation")
    func marks() {
        let view = overlay(.sample("abcd"))
        // The line lies at 0.1…0.9 and 0.1…0.15 of the image, which fills the view here.
        #expect(near(view.outline(0).bounds, CGRect(x: 100, y: 50, width: 800, height: 25)))
        view.show(text: .sample("abcd"), selection: nil, imageSize: image, transform: ViewTransform(quarterTurns: 2))
        #expect(near(view.outline(0).bounds, CGRect(x: 100, y: 425, width: 800, height: 25)))
        var zoomed = ViewTransform()
        zoomed.setZoom(2)
        view.show(text: .sample("abcd"), selection: nil, imageSize: image, transform: zoomed)
        #expect(near(view.outline(0).bounds, CGRect(x: -300, y: -150, width: 1_600, height: 50)))
        for turns in [1, 3] {
            view.show(text: .sample("abcd"), selection: nil, imageSize: image, transform: ViewTransform(quarterTurns: turns))
            let bounds = view.outline(0).bounds
            #expect(bounds.height > bounds.width && view.bounds.contains(bounds))
        }
    }

    @Test("Dragging over the text selects it, a click clears the selection, and the mouse beside the text belongs to the image")
    func dragging() throws {
        let view = overlay(.sample("abcdefgh", "second"))
        let window = window(view)
        defer { window.close() }
        var selections: [ImageViewerCore.TextSelection?] = []
        view.onSelect = { selections.append($0) }
        // Eight characters over 100…900, 100 points each.
        view.mouseDown(with: try event(.leftMouseDown, 210, 60, in: window))
        view.mouseDragged(with: try event(.leftMouseDragged, 505, 60, in: window))
        #expect(selections.last??.text(in: .sample("abcdefgh", "second")) == "bcd")
        view.mouseDragged(with: try event(.leftMouseDragged, 890, 110, in: window))
        view.mouseUp(with: try event(.leftMouseUp, 890, 110, in: window))
        #expect(selections.last??.text(in: .sample("abcdefgh", "second")) == "bcdefgh\nsecond")
        view.mouseDown(with: try event(.leftMouseDown, 300, 60, in: window))
        view.mouseUp(with: try event(.leftMouseUp, 300, 60, in: window))
        #expect(selections.last == .some(nil))
        #expect(view.hitTest(CGPoint(x: 300, y: 500 - 60)) === view)
        #expect(view.hitTest(CGPoint(x: 300, y: 500 - 300)) == nil && view.hitTest(CGPoint(x: 20, y: 500 - 60)) == nil)
    }

    @Test("The wheel, a pinch, and the context menu over the text still reach the image")
    func forwarding() throws {
        final class Below: NSView {
            var received: [String] = []
            override func scrollWheel(with event: NSEvent) { received.append("wheel") }
            override func rightMouseDown(with event: NSEvent) { received.append("menu") }
        }
        let root = NSView(frame: CGRect(x: 0, y: 0, width: 1_000, height: 500))
        let below = Below(frame: root.bounds)
        let view = overlay(.sample("abcd"))
        root.addSubview(below)
        root.addSubview(view)
        view.viewBelow = { below }
        let window = window(root)
        defer { window.close() }
        let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 3, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        view.scrollWheel(with: wheel)
        view.rightMouseDown(with: try event(.rightMouseDown, 300, 60, in: window))
        #expect(below.received == ["wheel", "menu"])
    }

    @Test("VoiceOver reads every line at its place")
    func voiceOver() {
        let view = overlay(.sample("첫 줄", "second"))
        let window = window(view)
        defer { window.close() }
        let children = view.accessibilityChildren() as? [NSAccessibilityElement] ?? []
        #expect(children.map { $0.accessibilityValue() as? String } == ["첫 줄", "second"])
        #expect(children.allSatisfy { $0.accessibilityRole() == .staticText && $0.isAccessibilityEnabled() })
        #expect(children.count == 2 && children[0].accessibilityFrame().minY > children[1].accessibilityFrame().minY)
        #expect(children[0].accessibilityFrame().width == 800 && children[0].accessibilityFrame().height.rounded() == 25)
    }

    @Test("It draws while its marks grow, shrink, and become empty at once")
    func changingMarks() throws {
        let view = overlay(.sample("a"))
        let window = window(view)
        defer { window.close() }
        let sizes = [1, 40, 2, 0, 300, 0, 5]
        for count in sizes {
            let text = RecognizedText(lines: (0..<count).map { index in
                let box = NormalizedQuad(x: 0.1, y: Double(index) / Double(count + 1), width: 0.5, height: 0.5 / Double(count + 1))
                return RecognizedTextLine(text: "ab", box: box, characterBoxes: [box, box])
            })
            // The old selection reaches beyond the new text.
            let old = ImageViewerCore.TextSelection(anchor: TextPosition(line: 0, character: 0), focus: TextPosition(line: 299, character: 2))
            view.show(text: text, selection: old, imageSize: image, transform: ViewTransform())
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            #expect(view.accessibilityChildren()?.count == count)
        }
    }

    @Test("Marked text is visible, and selected text more so")
    func colors() throws {
        func ink(_ selection: ImageViewerCore.TextSelection?) throws -> CGFloat {
            let view = overlay(.sample("abcd"))
            view.show(text: .sample("abcd"), selection: selection, imageSize: image, transform: ViewTransform())
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            let scale = CGFloat(picture.pixelsWide) / view.bounds.width
            return try #require(picture.colorAt(x: Int(450 * scale), y: Int(62 * scale))).alphaComponent
        }
        let plain = try ink(nil)
        let selected = try ink(.all(of: .sample("abcd")))
        #expect(plain > 0.05 && selected > plain + 0.1)
    }

    @Test("The bars for progress and for the result fit in both languages", arguments: ["ko", "en"])
    func bars(language: String) throws {
        let strings = try #require(Bundle.module(forLocalization: language))
        func text(_ key: String) -> String { strings.localizedString(forKey: key, value: "?", table: nil) }
        for key in ["recognition.running", "recognition.preparing"] {
            let bar = NSHostingView(rootView: ArchiveOpeningNotice(text: text(key), cancelTitle: text("batch.cancel")) {})
            #expect(text(key) != "?" && bar.fittingSize.width <= 480 && bar.fittingSize.height <= 60)
            let width = NSAttributedString(string: text(key), attributes: [.font: NSFont.preferredFont(forTextStyle: .callout)]).size().width
            #expect(width <= 480 - 150, "it is not cut off beside the button")
        }
        let result = NSHostingView(rootView: RecognitionResultBar(title: String(format: text("recognition.found"), 2_000), note: text("recognition.shortened"),
                                                                  copyTitle: text("recognition.copy"), closeTitle: text("recognition.close"), copy: {}, close: {}))
        #expect(text("recognition.shortened") != "?" && text("recognition.copy") != "?" && text("recognition.close") != "?")
        #expect(result.fittingSize.width <= 600 && result.fittingSize.height <= 80)
    }
}
