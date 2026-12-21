import Foundation
import ImageIO

/// Configures Apple's one-shot process-wide `CGImageSourceSetAllowableTypes(_:)`
/// using concrete leaf UTIs exclusively (never abstract types like `public.image`),
/// intersected dynamically with the host OS `ImageIO` catalog (`014`, `FR-003`).
public enum FormatAllowlist {
    public static func supportedUTIs(availableSystemUTIs: [String]) -> [String] {
        let available = Set(availableSystemUTIs)
        return ImageFormat.allCases.map(\.rawValue).filter { available.contains($0) }
    }

    public static var allowedUTIs: [String] {
        let systemUTIs = (CGImageSourceCopyTypeIdentifiers() as? [String]) ?? []
        if systemUTIs.isEmpty {
            return ImageFormat.allCases.map(\.rawValue)
        }
        return supportedUTIs(availableSystemUTIs: systemUTIs)
    }

    /// Invokes `CGImageSourceSetAllowableTypes` with concrete leaf UTIs.
    /// Must be called once at earliest app startup (or once per test-process bootstrap).
    @discardableResult
    public static func configureProcessWide() -> OSStatus {
        let cfTypes = allowedUTIs.map { $0 as CFString } as CFArray
        return CGImageSourceSetAllowableTypes(cfTypes)
    }
}
