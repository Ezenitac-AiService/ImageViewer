import AppKit
import CoreGraphics
import CoreVideo
import Foundation
import ImageViewerCore
import Metal
import QuartzCore

/// Metal-backed renderer for WebM hardware-decoded frames (`022`, `FR-002`, `FR-011`, `C3`).
///
/// Compiles its shaders at runtime (`device.makeLibrary(source:options:)`) so no external
/// `.metallib` resource is required in SwiftPM builds or packaged app bundles.
@MainActor
public final class WebMMetalRenderer {
    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexOut {
        float4 position [[position]];
        float2 texCoord;
    };

    struct FrameUniforms {
        float2 scale;
        uint hasAlpha;
        uint clampToSDR;
    };

    vertex VertexOut webmVertex(uint vid [[vertex_id]], constant FrameUniforms &u [[buffer(0)]]) {
        const float2 positions[4] = {
            float2(-1.0, -1.0),
            float2( 1.0, -1.0),
            float2(-1.0,  1.0),
            float2( 1.0,  1.0),
        };
        const float2 uvs[4] = {
            float2(0.0, 1.0),
            float2(1.0, 1.0),
            float2(0.0, 0.0),
            float2(1.0, 0.0),
        };
        VertexOut out;
        out.position = float4(positions[vid] * u.scale, 0.0, 1.0);
        out.texCoord = uvs[vid];
        return out;
    }

    fragment float4 webmFragment(
        VertexOut in [[stage_in]],
        texture2d<float> colorTex [[texture(0)]],
        texture2d<float> alphaTex [[texture(1)]],
        constant FrameUniforms &u [[buffer(0)]]
    ) {
        constexpr sampler linearSampler(coord::normalized, filter::linear, address::clamp_to_edge);
        float4 color = colorTex.sample(linearSampler, in.texCoord);
        if (u.clampToSDR != 0u) {
            // NaN / +Inf safe Reinhard shoulder tone-mapping using Display P3 luminance weights (`029`).
            float3 safeRGB = select(color.rgb, float3(0.0), isnan(color.rgb));
            safeRGB = clamp(safeRGB, float3(0.0), float3(65504.0));
            float luma = dot(safeRGB, float3(0.2289746, 0.6917385, 0.0792869));
            if (luma > 1.0) {
                float mapped = luma / (1.0 + luma);
                safeRGB *= (mapped / luma);
            }
            color.rgb = clamp(safeRGB, float3(0.0), float3(1.0));
        }
        float alpha = 1.0;
        if (u.hasAlpha != 0u) {
            float4 a = alphaTex.sample(linearSampler, in.texCoord);
            // Luma-based alpha from decoded Y/RGB alpha plane.
            alpha = clamp(dot(a.rgb, float3(0.2126, 0.7152, 0.0722)), 0.0, 1.0);
        }
        return float4(color.rgb * alpha, alpha);
    }
    """

    public struct FrameUniforms {
        var scale: SIMD2<Float>
        var hasAlpha: UInt32
        var clampToSDR: UInt32
    }

    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    private var textureCache: CVMetalTextureCache?
    private var pipelineState: MTLRenderPipelineState?
    private var colorTextureRef: CVMetalTexture?
    private var alphaTextureRef: CVMetalTexture?
    private var fallbackAlphaTexture: MTLTexture?

    public private(set) var isHDRContent: Bool = false
    public var hdrDisplayEnabled: Bool = true
    public var displaySupportsHDR: Bool = false

    public var presentationAspectSize: CGSize = .zero

    public init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device, let queue = device.makeCommandQueue() else {
            return nil
        }
        self.device = device
        self.commandQueue = queue
        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) == kCVReturnSuccess else {
            return nil
        }
        self.textureCache = cache
        buildPipeline()
        buildFallbackAlphaTexture()
    }

    private func buildPipeline() {
        guard let library = try? device.makeLibrary(source: Self.shaderSource, options: nil),
              let vertexFunc = library.makeFunction(name: "webmVertex"),
              let fragmentFunc = library.makeFunction(name: "webmFragment") else {
            return
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vertexFunc
        desc.fragmentFunction = fragmentFunc
        desc.colorAttachments[0].pixelFormat = .rgba16Float
        desc.colorAttachments[0].isBlendingEnabled = true
        desc.colorAttachments[0].rgbBlendOperation = .add
        desc.colorAttachments[0].alphaBlendOperation = .add
        desc.colorAttachments[0].sourceRGBBlendFactor = .one
        desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        desc.colorAttachments[0].sourceAlphaBlendFactor = .one
        desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        self.pipelineState = try? device.makeRenderPipelineState(descriptor: desc)
    }

    private func buildFallbackAlphaTexture() {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        desc.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: desc) else { return }
        var white: [UInt8] = [255, 255, 255, 255]
        tex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &white, bytesPerRow: 4)
        fallbackAlphaTexture = tex
    }

    public func configure(layer: CAMetalLayer) {
        layer.device = device
        layer.pixelFormat = .rgba16Float
        layer.framebufferOnly = true
        layer.isOpaque = false
        layer.backgroundColor = NSColor.clear.cgColor
        applyDynamicRange(to: layer)
    }

    public func setContentHDR(_ isHDR: Bool, on layer: CAMetalLayer) {
        self.isHDRContent = isHDR
        applyDynamicRange(to: layer)
    }

    public func applyDynamicRange(to layer: CAMetalLayer) {
        let allowHDR = isHDRContent && hdrDisplayEnabled && displaySupportsHDR
        layer.preferredDynamicRange = allowHDR ? .high : .standard
        // Match layer colorspace to SDR sRGB for SDR content to avoid Display P3 over-saturation (`022` PR 3, `Failure 5`).
        layer.colorspace = isHDRContent
            ? (CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) ?? CGColorSpace(name: CGColorSpace.displayP3))
            : CGColorSpace(name: CGColorSpace.sRGB)
    }

    public func render(
        colorBuffer: CVPixelBuffer,
        alphaBuffer: CVPixelBuffer?,
        isHDR: Bool,
        presentationAspectSize: CGSize,
        to layer: CAMetalLayer
    ) {
        self.isHDRContent = isHDR
        self.presentationAspectSize = presentationAspectSize
        applyDynamicRange(to: layer)

        guard let pipelineState,
              let cache = textureCache,
              let drawable = layer.nextDrawable(),
              let cmdBuffer = commandQueue.makeCommandBuffer() else {
            return
        }

        let colorW = CVPixelBufferGetWidth(colorBuffer)
        let colorH = CVPixelBufferGetHeight(colorBuffer)
        guard colorW > 0, colorH > 0 else { return }

        let colorPixelFormat: MTLPixelFormat = (CVPixelBufferGetPixelFormatType(colorBuffer) == kCVPixelFormatType_64RGBAHalf)
            ? .rgba16Float
            : .bgra8Unorm
        var newColorTex: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            cache,
            colorBuffer,
            nil,
            colorPixelFormat,
            colorW,
            colorH,
            0,
            &newColorTex
        ) == kCVReturnSuccess,
            let colorRef = newColorTex,
            let colorTex = CVMetalTextureGetTexture(colorRef) else {
            return
        }
        colorTextureRef = colorRef

        var alphaTex: MTLTexture? = fallbackAlphaTexture
        var hasAlpha: UInt32 = 0
        if let alphaBuffer {
            let aw = CVPixelBufferGetWidth(alphaBuffer)
            let ah = CVPixelBufferGetHeight(alphaBuffer)
            var newAlphaTex: CVMetalTexture?
            if aw > 0, ah > 0,
               CVMetalTextureCacheCreateTextureFromImage(
                   kCFAllocatorDefault,
                   cache,
                   alphaBuffer,
                   nil,
                   .bgra8Unorm,
                   aw,
                   ah,
                   0,
                   &newAlphaTex
               ) == kCVReturnSuccess,
               let aRef = newAlphaTex,
               let aTex = CVMetalTextureGetTexture(aRef) {
                alphaTextureRef = aRef
                alphaTex = aTex
                hasAlpha = 1
            }
        } else {
            alphaTextureRef = nil
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        guard let encoder = cmdBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        let drawableSize = layer.drawableSize
        let aspect = (presentationAspectSize.width > 0 && presentationAspectSize.height > 0)
            ? (presentationAspectSize.width / presentationAspectSize.height)
            : (CGFloat(colorW) / CGFloat(colorH))
        let viewAspect = (drawableSize.width > 0 && drawableSize.height > 0)
            ? (drawableSize.width / drawableSize.height)
            : aspect
        let scale: SIMD2<Float>
        if aspect > viewAspect {
            scale = SIMD2<Float>(1.0, Float(viewAspect / aspect))
        } else {
            scale = SIMD2<Float>(Float(aspect / viewAspect), 1.0)
        }
        let allowHDR = isHDR && hdrDisplayEnabled && displaySupportsHDR
        var uniforms = FrameUniforms(scale: scale, hasAlpha: hasAlpha, clampToSDR: allowHDR ? 0 : 1)

        encoder.setRenderPipelineState(pipelineState)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setFragmentTexture(colorTex, index: 0)
        encoder.setFragmentTexture(alphaTex, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()

        cmdBuffer.present(drawable)
        cmdBuffer.commit()
    }

    /// CPU-readable compositing helper for deterministic `AlphaMode = 1` pixel tests (`022`, `T018`).
    public nonisolated static func compositeBGRAWithAlpha(
        colorBuffer: CVPixelBuffer,
        alphaBuffer: CVPixelBuffer
    ) -> CGImage? {
        let width = CVPixelBufferGetWidth(colorBuffer)
        let height = CVPixelBufferGetHeight(colorBuffer)
        guard width > 0, height > 0,
              CVPixelBufferGetWidth(alphaBuffer) == width,
              CVPixelBufferGetHeight(alphaBuffer) == height else {
            return nil
        }
        CVPixelBufferLockBaseAddress(colorBuffer, .readOnly)
        CVPixelBufferLockBaseAddress(alphaBuffer, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(colorBuffer, .readOnly)
            CVPixelBufferUnlockBaseAddress(alphaBuffer, .readOnly)
        }
        guard let colorBase = CVPixelBufferGetBaseAddress(colorBuffer)?.assumingMemoryBound(to: UInt8.self),
              let alphaBase = CVPixelBufferGetBaseAddress(alphaBuffer)?.assumingMemoryBound(to: UInt8.self) else {
            return nil
        }
        let colorBPR = CVPixelBufferGetBytesPerRow(colorBuffer)
        let alphaBPR = CVPixelBufferGetBytesPerRow(alphaBuffer)
        let outBPR = width * 4
        var out = Data(count: outBPR * height)
        out.withUnsafeMutableBytes { rawOut in
            guard let dst = rawOut.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            for y in 0..<height {
                let cRow = colorBase.advanced(by: y * colorBPR)
                let aRow = alphaBase.advanced(by: y * alphaBPR)
                let dRow = dst.advanced(by: y * outBPR)
                for x in 0..<width {
                    let b = Float(cRow[x * 4])
                    let g = Float(cRow[x * 4 + 1])
                    let r = Float(cRow[x * 4 + 2])
                    let ab = Float(aRow[x * 4])
                    let ag = Float(aRow[x * 4 + 1])
                    let ar = Float(aRow[x * 4 + 2])
                    let alpha = max(0, min(1, (0.2126 * ar + 0.7152 * ag + 0.0722 * ab) / 255.0))
                    dRow[x * 4] = UInt8(max(0, min(255, (r * alpha).rounded())))
                    dRow[x * 4 + 1] = UInt8(max(0, min(255, (g * alpha).rounded())))
                    dRow[x * 4 + 2] = UInt8(max(0, min(255, (b * alpha).rounded())))
                    dRow[x * 4 + 3] = UInt8(max(0, min(255, (alpha * 255.0).rounded())))
                }
            }
        }
        guard let provider = CGDataProvider(data: out as CFData),
              let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpace(name: CGColorSpace.sRGB) else {
            return nil
        }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: outBPR,
            space: cs,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    public func releaseTextures() {
        colorTextureRef = nil
        alphaTextureRef = nil
        if let cache = textureCache {
            CVMetalTextureCacheFlush(cache, 0)
        }
    }
}
