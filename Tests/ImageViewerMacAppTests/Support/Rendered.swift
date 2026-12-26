import AppKit
import SwiftUI
import Testing

/// The pixels of a view in a window that is never on screen, for contrast and layout.
@MainActor
struct Rendered {
    /// The luminance of each pixel, `0…1` (WCAG 2).
    private(set) var values: [Double]
    let columns: Int
    let scale: Int

    init(_ view: some View, _ appearance: NSAppearance.Name, size: CGSize) throws {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame.offsetBy(dx: -6_000, dy: -6_000), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try self.init(host)
    }

    init(_ view: NSView) throws {
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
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
        values = stride(from: 0, to: bytes.count, by: 4).map { (index: Int) -> Double in
            let red: Double = linear[Int(bytes[index])]
            let green: Double = linear[Int(bytes[index + 1])]
            let blue: Double = linear[Int(bytes[index + 2])]
            return 0.2126 * red + 0.7152 * green + 0.0722 * blue
        }
        self.columns = columns
        scale = max(1, columns / max(1, Int(view.bounds.width)))
    }

    /// The most frequent luminance.
    var background: Double {
        var counts: [Double: Int] = [:]
        for value in values { counts[value, default: 0] += 1 }
        return counts.max { $0.value < $1.value }?.key ?? 0
    }

    /// Between the background and the ink that differs most from it.
    var contrast: Double {
        let background = background
        return values.reduce(1) { max($0, (max($1, background) + 0.05) / (min($1, background) + 0.05)) }
    }

    /// The same without the outer `margin` points, where something else can show through.
    func contrast(insetBy margin: Int) -> Double {
        let (inset, rows) = (margin * scale, values.count / columns)
        var inner = self
        inner.values = values.indices.filter { inset..<(columns - inset) ~= $0 % columns && inset..<(rows - inset) ~= $0 / columns }.map { values[$0] }
        return inner.contrast
    }

    /// The columns, in points, that hold ink.
    var inkedColumns: ClosedRange<Int>? {
        let background = background
        let inked = values.indices.filter { abs(values[$0] - background) > 0.05 }.map { $0 % columns / scale }
        return inked.min().flatMap { low in inked.max().map { low...$0 } }
    }
}
