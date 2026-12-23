import AppKit
import CoreVideo
import IOSurface
import MetalKit
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// Isolated-decoder frames are an `IOSurface` without a `CGImage`; rotation must still reach the
/// screen for them (`018` manual check M1, FR-007).
@Suite("Surface rotation")
@MainActor
struct SurfaceRotationTests {
    /// A 3×2 image whose pixels are numbered row by row: `0 1 2 / 3 4 5`.
    private static let expected: [Int: (width: Int, pixels: [UInt8])] = [
        0: (3, [0, 1, 2, 3, 4, 5]),
        1: (2, [3, 0, 4, 1, 5, 2]),
        2: (3, [5, 4, 3, 2, 1, 0]),
        3: (2, [2, 5, 1, 4, 0, 3]),
    ]

    @Test("Every quarter turn rotates an IOSurface frame clockwise", arguments: [0, 1, 2, 3, 4, -1])
    func rotatesSurface(quarterTurns: Int) throws {
        guard let renderer = MetalImageRenderer.makeSystemDefault() else { return }  // headless CI without Metal
        let view = MTKView(frame: NSRect(x: 0, y: 0, width: 64, height: 64), device: renderer.device)
        MetalImageRenderer.configure(mtkView: view, device: renderer.device)
        let surface = try #require(IOSurface(properties: [
            .width: 3, .height: 2, .pixelFormat: kCVPixelFormatType_32BGRA, .bytesPerElement: 4,
        ]))
        surface.lock(options: [], seed: nil)
        for y in 0..<2 {
            for x in 0..<3 {
                let pixel = surface.baseAddress.advanced(by: y * surface.bytesPerRow + x * 4)
                let value = UInt8((y * 3 + x) * 40)
                for channel in 0..<3 { pixel.storeBytes(of: value, toByteOffset: channel, as: UInt8.self) }
                pixel.storeBytes(of: 255, toByteOffset: 3, as: UInt8.self)
            }
        }
        surface.unlock(options: [], seed: nil)

        var transform = ViewTransform()
        for _ in 0..<(((quarterTurns % 4) + 4) % 4) { transform.rotateClockwise() }
        #expect(renderer.update(
            surface: surface, colorSpace: ColorSpacePayload(canonicalName: "kCGColorSpaceSRGB", iccProfileData: nil),
            pixelFormat: .bgra8, transform: transform, in: view
        ))

        let source = try #require(renderer.sourceTexture)
        let commands = try #require(renderer.commandQueue.makeCommandBuffer())
        let rotated = try #require(renderer.rotatedTexture(from: source, quarterTurns: quarterTurns, commandBuffer: commands))
        let want = try #require(Self.expected[((quarterTurns % 4) + 4) % 4])
        #expect(rotated.width == want.width)
        #expect(rotated.height == 6 / want.width)

        let rowBytes = 256
        let buffer = try #require(renderer.device.makeBuffer(length: rowBytes * rotated.height, options: .storageModeShared))
        let blit = try #require(commands.makeBlitCommandEncoder())
        blit.copy(
            from: rotated, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: rotated.width, height: rotated.height, depth: 1),
            to: buffer, destinationOffset: 0, destinationBytesPerRow: rowBytes, destinationBytesPerImage: rowBytes * rotated.height
        )
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        #expect(commands.status == .completed)

        var pixels: [UInt8] = []
        for y in 0..<rotated.height {
            for x in 0..<rotated.width {
                let value = buffer.contents().load(fromByteOffset: y * rowBytes + x * 4, as: UInt8.self)
                pixels.append(UInt8((Int(value) + 20) / 40))
            }
        }
        #expect(pixels == want.pixels)
    }

    @Test("Rotation supports every decoder surface format", arguments: [MTLPixelFormat.bgra8Unorm_srgb, .bgr10a2Unorm, .rgba16Float])
    func rotatesEveryFormat(format: MTLPixelFormat) throws {
        guard let renderer = MetalImageRenderer.makeSystemDefault() else { return }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: 5, height: 3, mipmapped: false)
        desc.usage = [.shaderRead]
        let source = try #require(renderer.device.makeTexture(descriptor: desc))
        let commands = try #require(renderer.commandQueue.makeCommandBuffer())
        let rotated = try #require(renderer.rotatedTexture(from: source, quarterTurns: 1, commandBuffer: commands))
        #expect(rotated !== source)
        #expect((rotated.width, rotated.height) == (3, 5))
        #expect(rotated.pixelFormat == format)
        commands.commit()
        commands.waitUntilCompleted()
        #expect(commands.status == .completed)
    }
}
