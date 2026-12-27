import Foundation
import ImageViewerCore

/// The picture formats that the app allows, set once for this process: macOS takes them only once, and every test target
/// runs in a process of its own. Suites that read a picture with ImageIO expect `noErr` before they start.
enum ImageIOTestBootstrap {
    static let status: OSStatus = FormatAllowlist.configureProcessWide()
}
