import Foundation
import ImageIO
import ImageViewerCore

/// Process-wide one-shot bootstrap for `CGImageSourceSetAllowableTypes(_:)`.
/// Apple restricts this API to a single effective invocation per process, so all
/// ImageIO tests share this synchronized bootstrap instead of mutating per test case.
enum ImageIOTestBootstrap {
    private static let status: OSStatus = {
        let status = FormatAllowlist.configureProcessWide()
        return status
    }()

    static func ensureConfigured() -> OSStatus {
        status
    }
}
