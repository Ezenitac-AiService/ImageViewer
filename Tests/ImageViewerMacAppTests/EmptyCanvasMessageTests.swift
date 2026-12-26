import AppKit
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T129: the message without a picture can be read on the black canvas.
@Suite("019 Message on the empty canvas (T129)")
@MainActor
struct EmptyCanvasMessageTests {
    /// The luminance of every pixel, `0…1` (WCAG 2), of the message on black.
    private func luminances(_ text: String, _ appearance: NSAppearance.Name, width: CGFloat) throws -> (values: [Double], columns: Int) {
        let host = NSHostingView(rootView: EmptyCanvasMessage(text: text).background(Color.black))
        host.frame = CGRect(x: 0, y: 0, width: width, height: 200)
        let window = NSWindow(contentRect: host.frame.offsetBy(dx: -6_000, dy: -6_000), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: picture)
        let (columns, rows) = (picture.pixelsWide, picture.pixelsHigh)
        var bytes = [UInt8](repeating: 0, count: columns * rows * 4)
        let image = try #require(picture.cgImage)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(data: buffer.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4, space: space,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        }
        let linear = (0...255).map { value -> Double in
            let share = Double(value) / 255
            return share <= 0.040_45 ? share / 12.92 : pow((share + 0.055) / 1.055, 2.4)
        }
        // In steps with stated types: the compiler of the GitHub runner gives up on one long expression.
        let values = stride(from: 0, to: bytes.count, by: 4).map { (index: Int) -> Double in
            let red: Double = linear[Int(bytes[index])]
            let green: Double = linear[Int(bytes[index + 1])]
            let blue: Double = linear[Int(bytes[index + 2])]
            return 0.2126 * red + 0.7152 * green + 0.0722 * blue
        }
        return (values, columns)
    }

    @Test("It has enough contrast in the light and the dark appearance, in both languages", arguments: [NSAppearance.Name.aqua, .darkAqua], ["ko", "en"])
    func contrast(appearance: NSAppearance.Name, language: String) throws {
        let text = try #require(Bundle.module(forLocalization: language)).localizedString(forKey: "empty.prompt", value: "?", table: nil)
        let brightest = try #require(try luminances(text, appearance, width: 600).values.max())
        #expect((brightest + 0.05) / 0.05 >= 4.5, "contrast \((brightest + 0.05) / 0.05) to 1")
    }

    @Test("In a narrow window it wraps and keeps a margin", arguments: ["ko", "en"])
    func narrow(language: String) throws {
        let text = try #require(Bundle.module(forLocalization: language)).localizedString(forKey: "empty.prompt", value: "?", table: nil)
        let (values, columns) = try luminances(text, .darkAqua, width: 240)
        let lit = values.indices.filter { values[$0] > 0.05 }.map { $0 % columns }
        let scale = columns / 240
        #expect(try #require(lit.min()) >= 8 * scale && #require(lit.max()) < columns - 8 * scale)
    }
}
