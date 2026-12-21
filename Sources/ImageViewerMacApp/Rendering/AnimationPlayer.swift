import CoreGraphics
import Foundation
import ImageIO
import ImageViewerCore

/// Sliding-window animated frame player enforcing `kCGImageSourceShouldCache: false`,
/// `ResourceLimits.maxAnimationStreamBytes` (512 MB), `autoreleasepool`, and `0.1 s` fallback.
public actor AnimationPlayer {
    private var playbackTask: Task<Void, Never>?
    private var bufferedBytes: Int64 = 0

    public init() {}

    public func currentBufferedBytes() -> Int64 {
        bufferedBytes
    }

    public func stop() {
        playbackTask?.cancel()
        playbackTask = nil
        bufferedBytes = 0
    }

    /// Starts bounded looping playback for multi-frame `ImageIO` sources.
    public func start(
        url: URL,
        format: ImageFormat,
        limits: ResourceLimits = .default,
        onFrame: @MainActor @Sendable @escaping (CGImage) -> Void
    ) {
        stop()
        playbackTask = Task.detached(priority: .userInitiated) { [weak self] in
            let sourceOptions: [CFString: Any] = [
                kCGImageSourceShouldCache: false,
            ]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
                return
            }
            let frameCount = CGImageSourceGetCount(source)
            guard frameCount > 1 else { return }

            var frameIndex = 0
            while !Task.isCancelled {
                let step: (image: CGImage, delay: Double, bytes: Int64)? = autoreleasepool {
                    guard let cgImage = CGImageSourceCreateImageAtIndex(source, frameIndex, sourceOptions as CFDictionary) else {
                        return nil
                    }
                    guard let bytes = try? OverflowMath.rgbaByteCount(width: cgImage.width, height: cgImage.height),
                          bytes <= limits.maxAnimationStreamBytes else {
                        return nil
                    }
                    let rawDelay = Self.extractDelay(source: source, index: frameIndex, format: format)
                    let delay = AnimationTiming.normalizedDuration(rawDelay, fallback: limits.defaultMinFrameDelaySeconds)
                    return (cgImage, delay, bytes)
                }

                guard let step, !Task.isCancelled else { break }
                await self?.updateBufferedBytes(step.bytes)
                await onFrame(step.image)

                frameIndex = (frameIndex + 1) % frameCount
                let nanos = UInt64(max(step.delay, AnimationTiming.minimumFrameDelaySeconds) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
            }
            await self?.updateBufferedBytes(0)
        }
    }

    private func updateBufferedBytes(_ value: Int64) {
        bufferedBytes = max(0, value)
    }

    private static func extractDelay(source: CGImageSource, index: Int, format: ImageFormat) -> Double? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return nil
        }
        switch format {
        case .gif:
            let dict = props[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            return (dict?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (dict?[kCGImagePropertyGIFDelayTime] as? Double)
        case .png:
            let dict = props[kCGImagePropertyPNGDictionary] as? [CFString: Any]
            return (dict?[kCGImagePropertyAPNGUnclampedDelayTime] as? Double)
                ?? (dict?[kCGImagePropertyAPNGDelayTime] as? Double)
        case .webp:
            let dict = props[kCGImagePropertyWebPDictionary] as? [CFString: Any]
            return (dict?[kCGImagePropertyWebPUnclampedDelayTime] as? Double)
                ?? (dict?[kCGImagePropertyWebPDelayTime] as? Double)
        case .heics:
            let dict = props[kCGImagePropertyHEICSDictionary] as? [CFString: Any]
            return (dict?[kCGImagePropertyHEICSUnclampedDelayTime] as? Double)
                ?? (dict?[kCGImagePropertyHEICSDelayTime] as? Double)
        default:
            return nil
        }
    }
}
