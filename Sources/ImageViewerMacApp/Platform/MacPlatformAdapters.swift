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

    /// Resolution options for a folder bookmark. Non-explicit lookups (`refreshStates`, duplicate scans)
    /// must pass `connectsVolume: false` so macOS never shows mount dialogs or blocks on silent volumes.
    public static func resolutionOptions(connectsVolume: Bool) -> URL.BookmarkResolutionOptions {
        connectsVolume ? [.withSecurityScope] : [.withSecurityScope, .withoutUI, .withoutMounting]
    }

    public func resolveBookmark(_ data: Data, connectsVolume: Bool) throws -> ResolvedFolderBookmark {
        var isStale = false
        do {
            let url = try URL(
                resolvingBookmarkData: data,
                options: Self.resolutionOptions(connectsVolume: connectsVolume),
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            return ResolvedFolderBookmark(url: url, isStale: isStale)
        } catch {
            throw ViewerError.bookmarkInvalidated
        }
    }

    public func resolveBookmark(_ data: Data) throws -> ResolvedFolderBookmark {
        try resolveBookmark(data, connectsVolume: false)
    }
}

/// Where a stored bookmark leads.
enum StoredFolder: Sendable {
    case found(URL)
    case gone
    /// Its volume is not there, so nobody can say whether the folder still exists.
    case notConnected
}

extension MacBookmarkStore {
    /// Boundary hook for checking whether the volume named by a bookmark is connected without blocking on disk.
    public typealias VolumeConnectionCheck = @Sendable (_ volumeURL: URL, _ expectedUUID: String?) -> Bool

    /// The folder of a stored bookmark. Without `connectsVolume` no volume is connected and nothing is asked. It can
    /// take any time, so it never belongs on the main actor (`019` R9).
    func folder(of bookmark: Data, connectsVolume: Bool, volumeCheck: VolumeConnectionCheck? = nil) -> StoredFolder {
        var isStale = false
        let options = Self.resolutionOptions(connectsVolume: connectsVolume)
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: options, relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            return Self.isVolumeConnected(of: bookmark, volumeCheck: volumeCheck) ? .gone : .notConnected
        }
        // A bookmark follows its folder, also into the Trash, and there it counts as gone.
        return url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" } ? .gone : .found(url)
    }

    /// The path that the bookmark names, without a look at the disk.
    static func expectedURL(of bookmark: Data) -> URL? {
        URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bookmark)?.path.map { URL(fileURLWithPath: $0, isDirectory: false) }
    }

    /// Resolving fails with the same error for a deleted folder and for a volume that is not connected. The volume
    /// that the bookmark names tells them apart, by its identifier as well: another disk can have the same name.
    /// Supply `volumeCheck` to route the volume check through a reader/volume boundary instead of probing the disk.
    static func isVolumeConnected(of bookmark: Data, volumeCheck: VolumeConnectionCheck? = nil) -> Bool {
        let keys: Set<URLResourceKey> = [.volumeURLKey, .volumeUUIDStringKey]
        guard let named = URL.resourceValues(forKeys: keys, fromBookmarkData: bookmark), let volume = named.volume else { return true }
        if let volumeCheck {
            return volumeCheck(volume, named.volumeUUIDString)
        }
        guard let present = try? URL(fileURLWithPath: volume.path).resourceValues(forKeys: keys),
              present.volume?.standardizedFileURL.path == volume.standardizedFileURL.path else { return false }
        guard let known = named.volumeUUIDString, let current = present.volumeUUIDString else { return true }
        return known == current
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
    /// `false` when no browser is there, or when it does not open the address.
    func open(_ url: URL) async -> Bool
}

struct SystemWebAddressOpener: WebAddressOpening {
    var application: @MainActor (_ opening: URL) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    var launch: @MainActor (_ address: URL, _ application: URL) async throws -> Void = { address, application in
        _ = try await NSWorkspace.shared.open([address], withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration())
    }

    /// The browser is named, because otherwise the installed app of a site opens instead (R13). It is looked up with a
    /// neutral address, for which no other app stands in. Nothing connects to that address.
    func open(_ url: URL) async -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        guard let neutral = URL(string: "https://example.com"), let browser = application(neutral) else { return false }
        do { try await launch(url, browser) } catch { return false }
        return true
    }
}
