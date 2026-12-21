import Foundation
import ImageIO

/// Configures Apple's one-shot process-wide `CGImageSourceSetAllowableTypes(_:)`
/// using concrete leaf UTIs exclusively (never abstract types like `public.image`).
public enum FormatAllowlist {
    public static let allowedUTIs: [String] = ImageFormat.allCases.map(\.rawValue)

    /// Invokes `CGImageSourceSetAllowableTypes` with concrete leaf UTIs.
    /// Must be called once at earliest app startup (or once per test-process bootstrap).
    @discardableResult
    public static func configureProcessWide() -> OSStatus {
        let cfTypes = allowedUTIs.map { $0 as CFString } as CFArray
        return CGImageSourceSetAllowableTypes(cfTypes)
    }
}
