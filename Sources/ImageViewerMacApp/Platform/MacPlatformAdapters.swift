import AppKit
import Foundation
import ImageViewerCore

/// Earliest-startup process-wide `CGImageSourceSetAllowableTypes` lock.
public enum MacStartupAllowlist {
    private static let configuredStatus: OSStatus = FormatAllowlist.configureProcessWide()

    public static func enforce() -> OSStatus {
        configuredStatus
    }
}

/// Manages macOS App Sandbox Security-Scoped Bookmarks for parent folders.
public struct MacBookmarkStore: FolderBookmarkStoring {
    public init() {}

    public func createBookmark(for folderURL: URL) throws -> Data {
        do {
            return try folderURL.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        } catch {
            throw ViewerError.sandboxAccessDenied
        }
    }

    public func resolveBookmark(_ data: Data) throws -> ResolvedFolderBookmark {
        var isStale = false
        do {
            let url = try URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            return ResolvedFolderBookmark(url: url, isStale: isStale)
        } catch {
            throw ViewerError.bookmarkInvalidated
        }
    }
}

/// Native `NSOpenPanel` boundary for selecting images or granting parent folders.
@MainActor
public final class MacFilePanel: FilePanelPresenting {
    public init() {}

    public func chooseImageOrFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    public func chooseParentFolder(suggestedURL: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        if let suggestedURL {
            panel.directoryURL = suggestedURL
        }
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// Reads system locale for `ko`/`en` default UI resolution.
public enum MacSystemLocale {
    public static func current() -> AppLocale {
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? "en"
        return preferred.hasPrefix("ko") ? .ko : .en
    }
}

/// Hands an address to the default browser of the user (`019` R13). The app itself never connects to it.
@MainActor
protocol WebAddressOpening {
    func open(_ url: URL) -> Bool
}

struct SystemWebAddressOpener: WebAddressOpening {
    func open(_ url: URL) -> Bool { NSWorkspace.shared.open(url) }
}
