import AppKit
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
@testable import ImageViewerCore

/// Draws the images for the recognition tests, so that no binary files are needed (`019` T060).
enum RecognitionFixtureBuilder {
    static let korean = ["안녕하세요, 이미지 뷰어입니다.", "오늘은 날씨가 맑고 바람이 붑니다.", "회의는 오후 세 시에 시작합니다."]
    static let english = ["The quick brown fox jumps over the lazy dog.", "Please keep this receipt for your records.", "Opening hours: Monday to Friday"]
    static let mixed = ["주문 번호 Order 20261224", "한국어와 English가 섞인 문장입니다.", "Total 합계 48,500 KRW"]

    /// Black text on white, one line below the other, with equal distances.
    static func page(_ lines: [String], size: CGSize = CGSize(width: 1_400, height: 700), fontSize: CGFloat = 44) -> CGImage {
        draw(size) { _ in
            let step = size.height / CGFloat(lines.count + 1)
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 60, y: size.height - step * CGFloat(index + 1)),
                                        withAttributes: [.font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: NSColor.black])
            }
        }
    }

    static func blank(_ size: CGSize = CGSize(width: 640, height: 480)) -> CGImage { draw(size) { _ in } }

    struct Code {
        var content: String
        /// The middle of the code, `0…1` from the top left corner.
        var center = CGPoint(x: 0.5, y: 0.5)
        /// The side in pixels, with the quiet zone.
        var side: CGFloat = 240
        var degrees: CGFloat = 0
        /// What the code holds instead of the content.
        var bytes: Data?
    }

    static func codes(_ codes: [Code], size: CGSize = CGSize(width: 800, height: 600)) throws -> CGImage {
        let images = try codes.map { try qr($0.bytes ?? Data($0.content.utf8)) }
        return draw(size) { context in
            context.interpolationQuality = .none
            for (code, image) in zip(codes, images) {
                context.saveGState()
                context.translateBy(x: code.center.x * size.width, y: (1 - code.center.y) * size.height)
                context.rotate(by: code.degrees * .pi / 180)
                context.draw(image, in: CGRect(x: -code.side / 2, y: -code.side / 2, width: code.side, height: code.side))
                context.restoreGState()
            }
        }
    }

    /// Writes `image` as a file. With `orientation` the pixels are stored turned, as a camera does.
    @discardableResult
    static func write(_ image: CGImage, to url: URL, orientation: CGImagePropertyOrientation = .up) throws -> URL {
        let type: UTType = url.pathExtension == "jpg" ? .jpeg : .png
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return url
    }

    /// `image` turned by quarter turns to the left.
    static func turnedLeft(_ image: CGImage) -> CGImage {
        let size = CGSize(width: image.height, height: image.width)
        return draw(size) { context in
            context.translateBy(x: size.width, y: 0)
            context.rotate(by: .pi / 2)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
    }

    /// The share of characters of `expected` that `found` has in the right order, `0…1`.
    static func accuracy(_ found: String, _ expected: String) -> Double {
        let (a, b) = (Array(found), Array(expected))
        guard !b.isEmpty else { return a.isEmpty ? 1 : 0 }
        var row = Array(0...b.count)
        for i in 1..<(a.count + 1) {
            var previous = row[0]
            row[0] = i
            for j in 1...b.count {
                let current = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
                previous = current
            }
        }
        return max(0, 1 - Double(row[b.count]) / Double(b.count))
    }

    private static func qr(_ content: Data) throws -> CGImage {
        guard let filter = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": content, "inputCorrectionLevel": "M"]),
              let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { throw CocoaError(.featureUnsupported) }
        return image
    }

    private static func draw(_ size: CGSize, _ body: (CGContext) -> Void) -> CGImage {
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(.white)
        context.fill(CGRect(origin: .zero, size: size))
        let before = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        body(context)
        NSGraphicsContext.current = before
        return context.makeImage()!
    }
}
