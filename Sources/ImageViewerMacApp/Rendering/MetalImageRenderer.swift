import AppKit
import CoreGraphics
import Foundation
import IOSurface
import ImageViewerCore
import Metal
import MetalKit
import MetalPerformanceShaders

/// Hardware-native Apple Silicon Metal image renderer (`FR-013`, `FR-014`, `SC-007`, `T038`).
///
/// Key guarantees:
/// - **On-demand rendering**: `isPaused = true`, `enableSetNeedsDisplay = true` (zero idle GPU loop).
/// - **MPS Lanczos compatibility**: `framebufferOnly = false` (supports `.shaderWrite`).
/// - **Linear-light anti-moiré mipmapping**: `MTKTextureLoader` `.generateMipmaps: true` +
///   trilinear `MTLSamplerState` (`.linear`/`.linear`/`.linear`) + `MPSImageLanczosScale`.
/// - **Wide-gamut preservation**: matches `CAMetalLayer.colorspace` to source `CGColorSpace`
///   (`.bgra8Unorm_srgb` for sRGB, `.rgba16Float` for Display P3 / wide-gamut ICC).
/// - **Memory safety**: enforces `ResourceLimits.defaultMaxDecodedBytes` (`<= 512 MB`).
/// - **Graceful fallback**: exposes `isMetalAvailable` so headless CI VMs fall back to `CALayer`.
@MainActor
public final class MetalImageRenderer: NSObject, MTKViewDelegate {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    /// Called after the GPU has drawn a picture, not for an empty canvas (`019` T164).
    var pictureWasDrawn: (@Sendable () -> Void)?
    public let samplerState: MTLSamplerState?
    public let textureLoader: MTKTextureLoader
    public let maxTextureBytes: Int64

    private(set) var sourceTexture: MTLTexture?
    private var sourceImageRef: CGImage?
    public var hdrDisplayEnabled: Bool = true
    private(set) var currentDynamicRange: DynamicRangeKind = .sdrStandard
    private var currentWantsEDR: Bool = false
    private var currentSourceColorSpace: CGColorSpace?
    private var currentPixelFormat: MTLPixelFormat = .bgra8Unorm_srgb
    private var currentTransform: ViewTransform = ViewTransform()
    private var lanczosFilter: MPSImageLanczosScale?
    private var rotatedScratchTexture: MTLTexture?
    /// What `rotatedScratchTexture` currently holds, so plain redraws do not rotate again.
    private var rotatedSource: MTLTexture?
    private var rotatedTurns = 0
    private var toneMappedScratchTexture: MTLTexture?
    private var toneMappedSource: MTLTexture?
    private var toneMapPipeline: MTLRenderPipelineState?
    private var rotationLibrary: MTLLibrary?
    private var rotationPipelines: [MTLPixelFormat: MTLRenderPipelineState] = [:]

    public static func makeSystemDefault(
        maxTextureBytes: Int64 = ResourceLimits.defaultMaxAnimationStreamBytes
    ) -> MetalImageRenderer? {
        guard let device = MTLCreateSystemDefaultDevice(),
              MPSSupportsMTLDevice(device),
              let queue = device.makeCommandQueue() else {
            return nil
        }
        return MetalImageRenderer(device: device, commandQueue: queue, maxTextureBytes: maxTextureBytes)
    }

    public init(
        device: MTLDevice,
        commandQueue: MTLCommandQueue,
        maxTextureBytes: Int64 = ResourceLimits.defaultMaxAnimationStreamBytes
    ) {
        self.device = device
        self.commandQueue = commandQueue
        self.textureLoader = MTKTextureLoader(device: device)
        self.maxTextureBytes = max(1, min(maxTextureBytes, ResourceLimits.defaultMaxAnimationStreamBytes))

        let samplerDesc = MTLSamplerDescriptor()
        samplerDesc.minFilter = .linear
        samplerDesc.magFilter = .linear
        samplerDesc.mipFilter = .linear
        samplerDesc.sAddressMode = .clampToEdge
        samplerDesc.tAddressMode = .clampToEdge
        self.samplerState = device.makeSamplerState(descriptor: samplerDesc)
        self.lanczosFilter = MPSImageLanczosScale(device: device)
        super.init()
    }

    /// Configures an `MTKView` for battery-safe on-demand rendering and MPS compute writes.
    public static func configure(mtkView: MTKView, device: MTLDevice) {
        mtkView.device = device
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = true
        mtkView.framebufferOnly = false
        mtkView.colorPixelFormat = .bgra8Unorm_srgb
        mtkView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        if let metalLayer = mtkView.layer as? CAMetalLayer {
            metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        }
    }

    /// Chooses the appropriate pixel format and layer color space to avoid clamping wide-gamut ICC (`FR-013`).
    public static func selectPixelFormatAndColorSpace(
        for image: CGImage
    ) -> (pixelFormat: MTLPixelFormat, layerColorSpace: CGColorSpace?) {
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)
        guard let cs = image.colorSpace else {
            return (.bgra8Unorm_srgb, srgb)
        }
        if let name = cs.name,
           name == CGColorSpace.sRGB || name == CGColorSpace.linearSRGB {
            return (.bgra8Unorm_srgb, srgb)
        }
        if cs.isWideGamutRGB || CGColorSpaceUsesExtendedRange(cs) || CGColorSpaceUsesITUR_2100TF(cs) {
            let extLinP3 = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) ?? CGColorSpace(name: CGColorSpace.displayP3) ?? cs
            return (.rgba16Float, extLinP3)
        }
        return (.bgra8Unorm_srgb, cs)
    }

    /// Zero-CPU-copy import of a validated `IOSurface` into a private mipmapped `MTLTexture`
    /// via GPU-side blit + `generateMipmaps(for:)` (`009-xpc-decoder-isolation`, `FR-006`, `S2`).
    @discardableResult
    public func update(
        surface: IOSurfaceRef,
        colorSpace: ColorSpacePayload,
        pixelFormat: SurfacePixelFormat,
        transform: ViewTransform,
        in mtkView: MTKView,
        dynamicRange: DynamicRangeKind = .sdrStandard
    ) -> Bool {
        currentTransform = transform
        currentDynamicRange = dynamicRange
        let width = IOSurfaceGetWidth(surface)
        let height = IOSurfaceGetHeight(surface)
        let metalFormat: MTLPixelFormat
        switch pixelFormat {
        case .bgra8: metalFormat = .bgra8Unorm_srgb
        case .rgb10a2Packed: metalFormat = .bgr10a2Unorm
        case .rgba16Half: metalFormat = .rgba16Float
        }

        let srcDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: metalFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        srcDesc.storageMode = .shared
        srcDesc.usage = [.shaderRead]

        let dstDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: metalFormat,
            width: width,
            height: height,
            mipmapped: true
        )
        dstDesc.storageMode = .private
        dstDesc.usage = [.shaderRead]
        guard let mipTexture = device.makeTexture(descriptor: dstDesc),
              let cmd = commandQueue.makeCommandBuffer(),
              let blit = cmd.makeBlitCommandEncoder() else {
            return false
        }

        // Defense-in-depth: guard against `_mtlValidateStrideTextureParameters` SIGABRT on unaligned IOSurface strides.
        let requiredAlignment = max(1, device.minimumLinearTextureAlignment(for: metalFormat))
        let actualStride = IOSurfaceGetBytesPerRow(surface)
        let isAligned = (actualStride > 0) && (actualStride % requiredAlignment == 0)
        if isAligned, let sharedTexture = device.makeTexture(descriptor: srcDesc, iosurface: surface, plane: 0) {
            blit.copy(
                from: sharedTexture,
                sourceSlice: 0,
                sourceLevel: 0,
                sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                sourceSize: MTLSize(width: width, height: height, depth: 1),
                to: mipTexture,
                destinationSlice: 0,
                destinationLevel: 0,
                destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
            )
        } else {
            // Safe aligned upload via a `.shared` staging texture when an external IOSurface stride isn't Metal-aligned.
            let stagingDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: metalFormat,
                width: width,
                height: height,
                mipmapped: false
            )
            stagingDesc.storageMode = .shared
            stagingDesc.usage = [.shaderRead]
            guard let staging = device.makeTexture(descriptor: stagingDesc) else {
                blit.endEncoding()
                return false
            }
            IOSurfaceLock(surface, .readOnly, nil)
            staging.replace(
                region: MTLRegionMake2D(0, 0, width, height),
                mipmapLevel: 0,
                withBytes: IOSurfaceGetBaseAddress(surface),
                bytesPerRow: actualStride
            )
            IOSurfaceUnlock(surface, .readOnly, nil)
            blit.copy(
                from: staging,
                sourceSlice: 0,
                sourceLevel: 0,
                sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                sourceSize: MTLSize(width: width, height: height, depth: 1),
                to: mipTexture,
                destinationSlice: 0,
                destinationLevel: 0,
                destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
            )
        }
        blit.generateMipmaps(for: mipTexture)
        blit.endEncoding()
        cmd.commit()

        let resolvedCS = resolveColorSpace(from: colorSpace)

        sourceTexture = mipTexture
        sourceImageRef = nil
        currentSourceColorSpace = resolvedCS
        currentPixelFormat = metalFormat
        mtkView.colorPixelFormat = metalFormat
        if let metalLayer = mtkView.layer as? CAMetalLayer {
            metalLayer.pixelFormat = metalFormat
            applyEDRConfiguration(to: metalLayer, in: mtkView, fallbackColorSpace: resolvedCS, pixelFormat: metalFormat)
        }
        mtkView.needsDisplay = true
        return true
    }

    private func applyEDRConfiguration(
        to metalLayer: CAMetalLayer,
        in mtkView: MTKView,
        fallbackColorSpace: CGColorSpace?,
        pixelFormat: MTLPixelFormat
    ) {
        let maxEDR = Double(mtkView.window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1.0)
        let isFloat = (pixelFormat == .rgba16Float)
        let wantsEDR = HDRDisplayPolicy.shouldEnableEDR(
            userEnabled: hdrDisplayEnabled,
            screenMaxEDR: maxEDR,
            isFloatSurface: isFloat,
            dynamicRange: currentDynamicRange
        )
        currentWantsEDR = wantsEDR
        if wantsEDR {
            metalLayer.wantsExtendedDynamicRangeContent = true
            metalLayer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
                ?? CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
                ?? fallbackColorSpace
        } else {
            metalLayer.wantsExtendedDynamicRangeContent = false
            metalLayer.colorspace = fallbackColorSpace
        }
    }

    private func resolveColorSpace(from colorSpace: ColorSpacePayload) -> CGColorSpace? {
        if let name = colorSpace.canonicalName, let fromName = CGColorSpace(name: name as CFString) {
            return fromName
        } else if let icc = colorSpace.iccProfileData,
                  icc.count <= ColorSpacePayload.maxICCBytes,
                  let fromICC = CGColorSpace(iccData: icc as CFData) {
            return fromICC
        } else {
            return CGColorSpace(name: CGColorSpace.sRGB)
        }
    }

    /// Uploads a new `CGImage` only if the identity changed, enforcing the `<= 512 MB` budget (`FR-009`).
    @discardableResult
    public func update(
        image: CGImage?,
        transform: ViewTransform,
        in mtkView: MTKView,
        dynamicRange: DynamicRangeKind = .sdrStandard
    ) -> Bool {
        currentTransform = transform
        currentDynamicRange = dynamicRange
        guard let image else {
            sourceTexture = nil
            sourceImageRef = nil
            rotatedScratchTexture = nil
            rotatedSource = nil
            toneMappedScratchTexture = nil
            toneMappedSource = nil
            mtkView.needsDisplay = true
            return true
        }

        if image !== sourceImageRef {
            let selection = Self.selectPixelFormatAndColorSpace(for: image)
            let bytesPerPixel: Int64 = (selection.pixelFormat == .rgba16Float) ? 8 : 4
            guard let pixels = try? OverflowMath.pixelCount(width: image.width, height: image.height) else {
                sourceTexture = nil
                sourceImageRef = nil
                return false
            }
            let (estimated, overflow) = pixels.multipliedReportingOverflow(by: bytesPerPixel)
            guard !overflow, estimated >= 0, estimated <= maxTextureBytes else {
                sourceTexture = nil
                sourceImageRef = nil
                return false
            }

            guard let texture = makeTexture(from: image, pixelFormat: selection.pixelFormat, colorSpace: selection.layerColorSpace) else {
                sourceTexture = nil
                sourceImageRef = nil
                return false
            }

            sourceTexture = texture
            sourceImageRef = image
            currentSourceColorSpace = selection.layerColorSpace
            currentPixelFormat = texture.pixelFormat
            mtkView.colorPixelFormat = texture.pixelFormat
            if let metalLayer = mtkView.layer as? CAMetalLayer {
                metalLayer.pixelFormat = texture.pixelFormat
                applyEDRConfiguration(to: metalLayer, in: mtkView, fallbackColorSpace: selection.layerColorSpace, pixelFormat: texture.pixelFormat)
            }
        } else if let metalLayer = mtkView.layer as? CAMetalLayer {
            applyEDRConfiguration(to: metalLayer, in: mtkView, fallbackColorSpace: currentSourceColorSpace, pixelFormat: currentPixelFormat)
        }

        mtkView.needsDisplay = true
        return true
    }

    private func makeTexture(
        from image: CGImage,
        pixelFormat: MTLPixelFormat,
        colorSpace: CGColorSpace?
    ) -> MTLTexture? {
        if pixelFormat == .bgra8Unorm_srgb {
            let options: [MTKTextureLoader.Option: Any] = [
                .generateMipmaps: true,
                .SRGB: true,
                .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
            ]
            if let loaded = try? textureLoader.newTexture(cgImage: image, options: options) {
                return loaded
            }
        }

        // Wide-gamut / float path: preserve extended linear Display P3 when budget allows (`029` `R3`, `C2`).
        let width = image.width
        let height = image.height
        let pixels = (try? OverflowMath.pixelCount(width: width, height: height)) ?? Int64.max
        let (halfBytes, halfOverflow) = pixels.multipliedReportingOverflow(by: 8)
        let useHalfFloat = (pixelFormat == .rgba16Float) && !halfOverflow && halfBytes <= maxTextureBytes

        if useHalfFloat,
           let extLinP3 = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3) {
            let bytesPerRow = width * 8
            var rawPixels = Data(count: bytesPerRow * height)
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
                | CGBitmapInfo.floatComponents.rawValue
                | CGBitmapInfo.byteOrder16Little.rawValue
            let drawn = rawPixels.withUnsafeMutableBytes { ptr -> Bool in
                guard let base = ptr.baseAddress,
                      let ctx = CGContext(
                          data: base,
                          width: width,
                          height: height,
                          bitsPerComponent: 16,
                          bytesPerRow: bytesPerRow,
                          space: extLinP3,
                          bitmapInfo: bitmapInfo
                      ) else {
                    return false
                }
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            if drawn {
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .rgba16Float,
                    width: width,
                    height: height,
                    mipmapped: true
                )
                desc.usage = [.shaderRead]
                if let tex = device.makeTexture(descriptor: desc) {
                    rawPixels.withUnsafeBytes { ptr in
                        if let base = ptr.baseAddress {
                            tex.replace(
                                region: MTLRegionMake2D(0, 0, width, height),
                                mipmapLevel: 0,
                                withBytes: base,
                                bytesPerRow: bytesPerRow
                            )
                        }
                    }
                    if let cmd = commandQueue.makeCommandBuffer(),
                       let blit = cmd.makeBlitCommandEncoder() {
                        blit.generateMipmaps(for: tex)
                        blit.endEncoding()
                        cmd.commit()
                    }
                    return tex
                }
            }
        }

        // Memory-safe 8-bit fallback preserving Display P3 for wide-gamut images.
        let bytesPerRow = width * 4
        var rawPixels = Data(count: bytesPerRow * height)
        let targetCS: CGColorSpace
        if colorSpace?.isWideGamutRGB == true {
            targetCS = CGColorSpace(name: CGColorSpace.displayP3) ?? colorSpace!
        } else {
            targetCS = colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        }
        let drawn = rawPixels.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: targetCS,
                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                  ) else {
                return false
            }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm_srgb,
            width: width,
            height: height,
            mipmapped: true
        )
        desc.usage = [.shaderRead]
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        rawPixels.withUnsafeBytes { ptr in
            if let base = ptr.baseAddress {
                tex.replace(
                    region: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: bytesPerRow
                )
            }
        }
        if let cmd = commandQueue.makeCommandBuffer(),
           let blit = cmd.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cmd.commit()
        }
        return tex
    }

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        view.needsDisplay = true
    }

    public func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }

        let dstTexture = drawable.texture
        let clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = dstTexture
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].clearColor = clearColor
        rpd.colorAttachments[0].storeAction = .store
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: rpd) {
            encoder.endEncoding()
        }

        if let srcTexture = sourceTexture, let filter = lanczosFilter {
            let toneMappedOrSource: MTLTexture
            if currentDynamicRange == .hdrLinearOrTransfer,
               !currentWantsEDR,
               srcTexture.pixelFormat == .rgba16Float,
               let mapped = toneMappedTexture(from: srcTexture, commandBuffer: commandBuffer) {
                toneMappedOrSource = mapped
            } else {
                toneMappedOrSource = srcTexture
            }

            let activeSource: MTLTexture
            if ((currentTransform.quarterTurns % 4) + 4) % 4 != 0,
               let rotated = rotatedTexture(from: toneMappedOrSource, quarterTurns: currentTransform.quarterTurns, commandBuffer: commandBuffer) {
                activeSource = rotated
            } else {
                activeSource = toneMappedOrSource
            }

            let dstSize = CGSize(width: dstTexture.width, height: dstTexture.height)
            let imgSize = CGSize(width: activeSource.width, height: activeSource.height)
            let backingScale = Double(view.window?.backingScaleFactor ?? 1.0)
            let fitted = ViewportGeometry.fittedSize(
                imageSize: imgSize,
                viewportSize: dstSize,
                quarterTurns: 0,
                fitMode: currentTransform.fitMode,
                zoomScale: currentTransform.zoomScale,
                backingScaleFactor: 1.0 / max(1.0, backingScale > 0 ? 1.0 : 1.0)
            )
            let scaledPan = CGPoint(
                x: currentTransform.panOffset.x * backingScale,
                y: -currentTransform.panOffset.y * backingScale
            )
            let rect = ViewportGeometry.centeredRect(
                contentSize: fitted,
                viewportSize: dstSize,
                panOffset: scaledPan
            )

            let scaleX = max(0.001, Double(rect.width) / Double(max(1, activeSource.width)))
            let scaleY = max(0.001, Double(rect.height) / Double(max(1, activeSource.height)))
            var scaleTransform = MPSScaleTransform(
                scaleX: scaleX,
                scaleY: scaleY,
                translateX: Double(rect.origin.x),
                translateY: Double(rect.origin.y)
            )
            withUnsafePointer(to: &scaleTransform) { ptr in
                filter.scaleTransform = ptr
                filter.encode(
                    commandBuffer: commandBuffer,
                    sourceTexture: activeSource,
                    destinationTexture: dstTexture
                )
            }
            if let pictureWasDrawn {
                commandBuffer.addCompletedHandler { buffer in
                    if buffer.status == .completed { pictureWasDrawn() }
                }
            }
        }

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    /// Rotates `source` clockwise by `quarterTurns` on the GPU, or returns `source` when upright.
    ///
    /// Works from the texture alone: isolated-decoder frames arrive as an `IOSurface` and have no
    /// `CGImage`. A render pass (not a compute kernel) covers the sRGB, 10-bit, and half-float formats.
    func rotatedTexture(
        from source: MTLTexture,
        quarterTurns: Int,
        commandBuffer: MTLCommandBuffer
    ) -> MTLTexture? {
        let turns = ((quarterTurns % 4) + 4) % 4
        guard turns != 0 else { return source }
        if let cached = rotatedScratchTexture, rotatedSource === source, rotatedTurns == turns {
            return cached
        }
        guard let pipeline = rotationPipeline(for: source.pixelFormat) else { return nil }
        let isOdd = (turns % 2 == 1)
        let targetW = isOdd ? source.height : source.width
        let targetH = isOdd ? source.width : source.height

        if rotatedScratchTexture == nil
            || rotatedScratchTexture?.width != targetW
            || rotatedScratchTexture?.height != targetH
            || rotatedScratchTexture?.pixelFormat != source.pixelFormat {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: source.pixelFormat,
                width: targetW,
                height: targetH,
                mipmapped: false
            )
            desc.storageMode = .private
            desc.usage = [.shaderRead, .renderTarget]
            rotatedScratchTexture = device.makeTexture(descriptor: desc)
        }
        rotatedSource = nil
        guard let dst = rotatedScratchTexture else { return nil }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = dst
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var shaderTurns = UInt32(turns)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentBytes(&shaderTurns, length: MemoryLayout<UInt32>.size, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        rotatedSource = source
        rotatedTurns = turns
        return dst
    }

    private func rotationPipeline(for format: MTLPixelFormat) -> MTLRenderPipelineState? {
        if let existing = rotationPipelines[format] { return existing }
        if rotationLibrary == nil {
            rotationLibrary = try? device.makeLibrary(source: Self.rotationShaderSource, options: nil)
        }
        guard let library = rotationLibrary else { return nil }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "rotationVertex")
        desc.fragmentFunction = library.makeFunction(name: "rotationFragment")
        desc.colorAttachments[0].pixelFormat = format
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: desc) else { return nil }
        rotationPipelines[format] = pipeline
        return pipeline
    }

    /// Smooth GPU SDR shoulder tone-mapping pass for linear/transfer HDR when EDR is off (`029` `R2`, `C2`).
    func toneMappedTexture(
        from source: MTLTexture,
        commandBuffer: MTLCommandBuffer
    ) -> MTLTexture? {
        if let cached = toneMappedScratchTexture, toneMappedSource === source {
            return cached
        }
        if toneMapPipeline == nil {
            if rotationLibrary == nil {
                rotationLibrary = try? device.makeLibrary(source: Self.rotationShaderSource, options: nil)
            }
            if let library = rotationLibrary {
                let desc = MTLRenderPipelineDescriptor()
                desc.vertexFunction = library.makeFunction(name: "rotationVertex")
                desc.fragmentFunction = library.makeFunction(name: "sdrToneMapFragment")
                desc.colorAttachments[0].pixelFormat = .rgba16Float
                toneMapPipeline = try? device.makeRenderPipelineState(descriptor: desc)
            }
        }
        guard let pipeline = toneMapPipeline else { return nil }
        if toneMappedScratchTexture == nil
            || toneMappedScratchTexture?.width != source.width
            || toneMappedScratchTexture?.height != source.height {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float,
                width: source.width,
                height: source.height,
                mipmapped: false
            )
            desc.storageMode = .private
            desc.usage = [.shaderRead, .renderTarget]
            toneMappedScratchTexture = device.makeTexture(descriptor: desc)
        }
        toneMappedSource = nil
        guard let dst = toneMappedScratchTexture else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = dst
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(source, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        toneMappedSource = source
        return dst
    }

    /// Exact texel copy (no filtering): each output pixel reads its source pixel.
    private static let rotationShaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    vertex float4 rotationVertex(uint id [[vertex_id]]) {
        float2 corner = float2((id << 1) & 2, id & 2);
        return float4(corner * 2.0 - 1.0, 0.0, 1.0);
    }

    fragment float4 rotationFragment(
        float4 position [[position]],
        texture2d<float, access::read> source [[texture(0)]],
        constant uint &turns [[buffer(0)]]
    ) {
        uint2 p = uint2(position.xy);
        uint w = source.get_width();
        uint h = source.get_height();
        uint2 from = turns == 1 ? uint2(p.y, h - 1 - p.x)
            : turns == 2 ? uint2(w - 1 - p.x, h - 1 - p.y)
            : uint2(w - 1 - p.y, p.x);
        return source.read(from);
    }

    fragment float4 sdrToneMapFragment(
        float4 position [[position]],
        texture2d<float, access::read> source [[texture(0)]]
    ) {
        float4 px = source.read(uint2(position.xy));
        float3 safeRGB = select(float3(0.0), clamp(px.rgb, 0.0, 65504.0), isfinite(px.rgb));
        float alpha = isfinite(px.a) ? clamp(px.a, 0.0, 1.0) : 1.0;
        // Linear Display P3 luminance weights matching the canonical `.rgba16Float` surface.
        float luma = dot(safeRGB, float3(0.2289746, 0.6917385, 0.0792869));
        if (luma <= 0.8) {
            return float4(clamp(safeRGB, 0.0, 1.0), alpha);
        }
        float excess = luma - 0.8;
        float mappedLuma = 0.8 + (0.2 * excess) / (excess + 0.2);
        float scale = mappedLuma / max(luma, 1e-5);
        return float4(clamp(safeRGB * scale, 0.0, 1.0), alpha);
    }
    """
}
