import Foundation

/// Sanitized, UI-ready metadata snapshot with zero raw host directory paths.
public struct ImageInfoSnapshot: Equatable, Sendable {
    public let basename: String
    public let format: ImageFormat
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let fileSizeBytes: Int64
    public let frameCount: Int
    public let exifOrientation: ExifOrientation
    public let zoomPercent: Int
    public let colorProfile: ColorProfileMetadata?

    public init(
        url: URL,
        metadata: ImageMetadata,
        zoomScale: Double,
        colorProfile: ColorProfileMetadata? = nil
    ) {
        self.basename = LogRedactor.sanitize(url.lastPathComponent)
        self.format = metadata.format
        self.pixelWidth = max(0, metadata.pixelWidth)
        self.pixelHeight = max(0, metadata.pixelHeight)
        self.fileSizeBytes = max(0, metadata.fileSizeBytes)
        self.frameCount = max(1, metadata.frameCount)
        self.exifOrientation = metadata.exifOrientation
        let clampedZoom = zoomScale.isFinite ? max(0.1, min(32.0, zoomScale)) : 1.0
        self.zoomPercent = Int((clampedZoom * 100.0).rounded())
        self.colorProfile = colorProfile
    }
}
