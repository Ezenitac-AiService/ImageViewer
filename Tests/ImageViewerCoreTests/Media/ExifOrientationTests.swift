import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ImageViewerCore

/// The picture has to be shown the way macOS shows it, for each of the eight orientations a camera can store.
@Suite("EXIF orientation agrees with macOS")
struct ExifOrientationTests {
    init() {
        #expect(ImageIOTestBootstrap.status == noErr)
    }

    private static let side = (width: 60, height: 40)

    /// Four corners of different colors, so that every turn and every mirror image differs.
    private static func picture() throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: side.width, height: side.height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let colors: [[CGFloat]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [1, 1, 0]]
        for (index, color) in colors.enumerated() {
            context.setFillColor(red: color[0], green: color[1], blue: color[2], alpha: 1)
            context.fill(CGRect(x: index % 2 * side.width / 2, y: index / 2 * side.height / 2, width: side.width / 2, height: side.height / 2))
        }
        return try #require(context.makeImage())
    }

    /// The colors in the middle of the four corners, from the top left one.
    private static func corners(_ image: CGImage) throws -> [String] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return [(1, 1), (3, 1), (1, 3), (3, 3)].map { x, y in
            let offset = (y * image.height / 4 * image.width + x * image.width / 4) * 4
            return pixels[offset..<(offset + 3)].map { $0 > 127 ? "1" : "0" }.joined()
        }
    }

    @Test("Each orientation gives the picture of macOS", arguments: ExifOrientation.allCases)
    func agrees(orientation: ExifOrientation) throws {
        let picture = try Self.picture()
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, picture, [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        let source = try #require(CGImageSourceCreateWithData(data, nil))
        let expected = try #require(CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 60,
        ] as CFDictionary))
        let shown = try #require(ImageIODecoder.applyOrientation(picture, orientation: orientation))
        #expect(shown.width == expected.width && shown.height == expected.height)
        let (ours, theirs) = (try Self.corners(shown), try Self.corners(expected))
        #expect(ours == theirs)
    }
}
