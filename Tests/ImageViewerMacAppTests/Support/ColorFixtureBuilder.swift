import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Deterministic, zero-dependency synthetic color & HDR fixture builder (`029` `T002`).
/// Uses Apple `CoreGraphics`, `CoreImage`, and `ImageIO` only.
enum ColorFixtureBuilder {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!
    static let adobeRGB = CGColorSpace(name: CGColorSpace.adobeRGB1998)!
    static let proPhotoRGB = CGColorSpace(name: CGColorSpace.rommrgb)!
    static let rec2020 = CGColorSpace(name: CGColorSpace.itur_2020)!
    static let extendedLinearDisplayP3 = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
    static let cmyk = CGColorSpace(name: CGColorSpace.genericCMYK)!
    static let calibratedGray = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!

    /// Returns a custom unnamed RGB `CGColorSpace` backed by real ICC data (`name == nil`, `model == .rgb`).
    static func makeCustomUnnamedRGBColorSpace() -> CGColorSpace? {
        let whitePoint: [CGFloat] = [0.9505, 1.0, 1.0890]
        let blackPoint: [CGFloat] = [0.0, 0.0, 0.0]
        let gamma: [CGFloat] = [2.2, 2.2, 2.2]
        let matrix: [CGFloat] = [
            0.5767, 0.2974, 0.0270,
            0.1856, 0.6273, 0.0707,
            0.1882, 0.0753, 0.9913,
        ]
        return CGColorSpace(
            calibratedRGBWhitePoint: whitePoint,
            blackPoint: blackPoint,
            gamma: gamma,
            matrix: matrix
        )
    }

    /// Creates a solid-color PNG encoded with `colorSpace` (or untagged `DeviceRGB` when `colorSpace == nil`).
    static func makeSolidPNG(
        width: Int = 16,
        height: Int = 16,
        components: [CGFloat],
        colorSpace: CGColorSpace?,
        orientation: Int? = nil
    ) -> Data? {
        let effectiveSpace = colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: effectiveSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ),
        let color = CGColor(colorSpace: effectiveSpace, components: components) else {
            return nil
        }
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx.makeImage() else { return nil }

        let targetImage: CGImage
        if colorSpace == nil {
            targetImage = image.copy(colorSpace: CGColorSpaceCreateDeviceRGB()) ?? image
        } else {
            targetImage = image
        }

        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        var props: [CFString: Any] = [:]
        if let orientation {
            props[kCGImagePropertyOrientation] = orientation
        }
        if colorSpace == nil {
            props[kCGImagePropertyProfileName] = kCFNull
        }
        CGImageDestinationAddImage(dest, targetImage, props.isEmpty ? nil : props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        if colorSpace == nil {
            return stripPNGColorChunks(data as Data)
        }
        return data as Data
    }

    /// Removes `iCCP`, `sRGB`, `cHRM`, and `gAMA` chunks to produce a truly untagged PNG.
    private static func stripPNGColorChunks(_ png: Data) -> Data {
        guard png.count > 8 else { return png }
        let colorChunks: Set<String> = ["iCCP", "sRGB", "cHRM", "gAMA"]
        var out = Data(png.prefix(8))
        var offset = 8
        while offset + 12 <= png.count {
            let b0 = UInt32(png[offset]) << 24
            let b1 = UInt32(png[offset + 1]) << 16
            let b2 = UInt32(png[offset + 2]) << 8
            let b3 = UInt32(png[offset + 3])
            let len = b0 | b1 | b2 | b3
            let chunkEnd = offset + 12 + Int(len)
            guard chunkEnd <= png.count else { break }
            let type = String(bytes: png[(offset + 4)..<(offset + 8)], encoding: .ascii) ?? ""
            if !colorChunks.contains(type) {
                out.append(png[offset..<chunkEnd])
            }
            offset = chunkEnd
        }
        return out
    }

    /// Creates a solid CMYK TIFF preserving a print CMYK color profile.
    static func makeCMYKTIFF(
        width: Int = 16,
        height: Int = 16,
        c: CGFloat = 0.7,
        m: CGFloat = 0.1,
        y: CGFloat = 0.2,
        k: CGFloat = 0.05
    ) -> Data? {
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cmyk,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ),
        let color = CGColor(colorSpace: cmyk, components: [c, m, y, k, 1.0]) else {
            return nil
        }
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx.makeImage() else { return nil }

        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.tiff.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// Creates a calibrated Grayscale PNG (`genericGrayGamma2_2`).
    static func makeCalibratedGrayPNG(width: Int = 16, height: Int = 16, white: CGFloat = 0.5) -> Data? {
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: calibratedGray,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }
        ctx.setFillColor(gray: white, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx.makeImage() else { return nil }

        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// Creates an OpenEXR linear HDR image with RGB values exceeding SDR white (`> 1.0`).
    static func makeOpenEXRHDR(
        width: Int = 16,
        height: Int = 16,
        r: CGFloat = 2.5,
        g: CGFloat = 0.8,
        b: CGFloat = 0.2
    ) -> Data? {
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.floatComponents.rawValue
            | CGBitmapInfo.byteOrder16Little.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 16,
            bytesPerRow: 0,
            space: extendedLinearDisplayP3,
            bitmapInfo: bitmapInfo
        ),
        let color = CGColor(colorSpace: extendedLinearDisplayP3, components: [r, g, b, 1.0]) else {
            return nil
        }
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = ctx.makeImage() else { return nil }

        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "com.ilm.openexr-image" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// Creates an ISO 21496-1 Gain-Map HDR JPEG using `CoreImage` (`macOS 27.3.1` verified:
    /// `kCGImageAuxiliaryDataTypeISOGainMap`, `DecodeToHDR` → `DisplayP3_PQ` headroom `2.5`,
    /// `DecodeToSDR` → `DisplayP3` headroom `1.0`).
    static func makeGainMapHDRJPEG(
        width: Int = 16,
        height: Int = 16,
        sdrLevel: CGFloat = 0.5,
        hdrLevel: CGFloat = 2.5
    ) -> Data? {
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        guard let sdrColor = CIColor(red: sdrLevel, green: sdrLevel, blue: sdrLevel, colorSpace: displayP3),
              let hdrColor = CIColor(red: hdrLevel, green: hdrLevel, blue: hdrLevel, colorSpace: extendedLinearDisplayP3) else {
            return nil
        }
        let sdrCI = CIImage(color: sdrColor).cropped(to: rect)
        let hdrCI = CIImage(color: hdrColor).cropped(to: rect)
        let ciCtx = CIContext(options: nil)
        return ciCtx.jpegRepresentation(of: sdrCI, colorSpace: displayP3, options: [.hdrImage: hdrCI])
    }

    /// Injects a synthetic `iCCP` chunk (oversized or corrupt) into a valid PNG container.
    static func makePNGWithRawICCPChunk(payload: Data) -> Data? {
        guard let base = makeSolidPNG(components: [0.8, 0.2, 0.2, 1.0], colorSpace: sRGB),
              base.count > 33 else {
            return nil
        }
        // Build `iCCP` chunk: profile name + NUL + compression method (0) + payload.
        var chunkData = Data("BadProfile\0\0".utf8)
        chunkData.append(payload)

        var chunk = Data()
        var length = UInt32(chunkData.count).bigEndian
        chunk.append(Data(bytes: &length, count: 4))
        let chunkType = Data("iCCP".utf8)
        chunk.append(chunkType)
        chunk.append(chunkData)

        var crcInput = Data()
        crcInput.append(chunkType)
        crcInput.append(chunkData)
        var crc = crc32(crcInput).bigEndian
        chunk.append(Data(bytes: &crc, count: 4))

        // Insert right after IHDR (8-byte signature + 25-byte IHDR chunk = offset 33).
        var output = Data()
        output.append(base.prefix(33))
        output.append(chunk)
        output.append(base.dropFirst(33))
        return output
    }

    /// Creates a minimal 2-frame animated GIF in memory (`Display P3`-safe sRGB).
    static func makeTwoFrameGIF(width: Int = 8, height: Int = 8) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 2, nil) else {
            return nil
        }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frameProps: [CFString: Any] = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]]
        for red: CGFloat in [0.9, 0.2] {
            guard let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: sRGB,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            ctx.setFillColor(red: red, green: 0.2, blue: 0.8, alpha: 1.0)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            guard let img = ctx.makeImage() else { return nil }
            CGImageDestinationAddImage(dest, img, frameProps as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                if (crc & 1) != 0 {
                    crc = (crc >> 1) ^ 0xEDB8_8320
                } else {
                    crc >>= 1
                }
            }
        }
        return ~crc
    }
}
