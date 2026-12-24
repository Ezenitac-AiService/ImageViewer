import Foundation

/// The windows and tabs of the last normal quit (`019` FR-008a, R9, data-model §3).
public struct SavedWindowList: Equatable, Sendable, Codable {
    public static let currentVersion = 1
    public static let maxTabs = 40
    public static let maxBytes = 256 * 1024
    public static let maxGrantBytes = 4 * 1024

    public struct Tab: Equatable, Sendable, Codable {
        public enum Kind: String, Sendable, Codable { case folder, archive, file }
        public var grantIndex: Int
        /// Below the folder of the grant; empty for that folder itself.
        public var relativePath: String
        public var kind: Kind
        public var currentItemID: String?
        public var viewMode: BrowserViewMode

        public init(grantIndex: Int, relativePath: String, kind: Kind, currentItemID: String?, viewMode: BrowserViewMode) {
            self.grantIndex = grantIndex
            self.relativePath = relativePath
            self.kind = kind
            self.currentItemID = currentItemID
            self.viewMode = viewMode
        }
    }

    public struct Window: Equatable, Sendable, Codable {
        public var frontTab: Int
        public var tabs: [Tab]
        public init(frontTab: Int, tabs: [Tab]) {
            self.frontTab = frontTab
            self.tabs = tabs
        }
    }

    public var version: Int
    /// Tabs that were not saved because of the limits.
    public var omittedCount: Int
    /// Bookmarks of the folders that the user allowed.
    public var grants: [Data]
    public var windows: [Window]

    public static let empty = SavedWindowList(version: currentVersion, omittedCount: 0, grants: [], windows: [])

    public init(version: Int = SavedWindowList.currentVersion, omittedCount: Int, grants: [Data], windows: [Window]) {
        self.version = version
        self.omittedCount = omittedCount
        self.grants = grants
        self.windows = windows
    }

    public var tabCount: Int { windows.reduce(0) { $0 + $1.tabs.count } }

    // MARK: Writing

    /// The list as far as it may be saved: the front tab of every window first, then the others in order, up
    /// to `maxTabs` and `maxBytes`. The rest is counted.
    public static func fitting(windows: [Window], grants: [Data], maxBytes: Int = SavedWindowList.maxBytes) -> SavedWindowList {
        func isUsable(_ tab: Tab) -> Bool { grants.indices.contains(tab.grantIndex) && grants[tab.grantIndex].count <= maxGrantBytes }
        var order: [(window: Int, tab: Int)] = []
        for (index, window) in windows.enumerated() where window.tabs.indices.contains(window.frontTab) && isUsable(window.tabs[window.frontTab]) {
            order.append((index, window.frontTab))
        }
        for (index, window) in windows.enumerated() {
            for (position, tab) in window.tabs.enumerated() where position != window.frontTab && isUsable(tab) { order.append((index, position)) }
        }
        let total = windows.reduce(0) { $0 + $1.tabs.count }

        func list(_ count: Int) -> SavedWindowList {
            let kept = Dictionary(grouping: order.prefix(count), by: \.window).mapValues { $0.map(\.tab).sorted() }
            var (savedGrants, places): ([Data], [Int: Int]) = ([], [:])
            let saved = windows.indices.compactMap { index -> Window? in
                guard let positions = kept[index] else { return nil }
                let tabs = positions.map { position -> Tab in
                    var tab = windows[index].tabs[position]
                    if places[tab.grantIndex] == nil {
                        places[tab.grantIndex] = savedGrants.count
                        savedGrants.append(grants[tab.grantIndex])
                    }
                    tab.grantIndex = places[tab.grantIndex] ?? 0
                    return tab
                }
                return Window(frontTab: positions.firstIndex(of: windows[index].frontTab) ?? 0, tabs: tabs)
            }
            return SavedWindowList(omittedCount: total - min(count, order.count), grants: savedGrants, windows: saved)
        }
        func fits(_ count: Int) -> Bool { ((try? JSONEncoder().encode(list(count)))?.count ?? .max) <= maxBytes }

        var (fitting, tooMany) = (0, min(order.count, maxTabs) + 1)
        while tooMany - fitting > 1 {
            let middle = (fitting + tooMany) / 2
            if fits(middle) { fitting = middle } else { tooMany = middle }
        }
        return list(fitting)
    }

    // MARK: Reading untrusted data

    /// `nil` when the list as a whole cannot come from this app. Tabs without a usable grant are left out and
    /// counted.
    func validated() -> SavedWindowList? {
        guard version == Self.currentVersion, tabCount <= Self.maxTabs, grants.allSatisfy({ $0.count <= Self.maxGrantBytes }) else { return nil }
        var result = self
        result.omittedCount = max(0, omittedCount)
        result.windows = windows.compactMap { window in
            let kept = window.tabs.indices.filter { grants.indices.contains(window.tabs[$0].grantIndex) }
            result.omittedCount += window.tabs.count - kept.count
            guard !kept.isEmpty else { return nil }
            let front = kept.lastIndex { $0 <= max(0, window.frontTab) } ?? 0
            return Window(frontTab: front, tabs: kept.map { window.tabs[$0] })
        }
        return result
    }

    /// The item of a saved tab, or `nil` when it is missing, of another kind, reached through a symlink, or
    /// not inside `root` (CWE-22).
    public static func resolve(_ tab: Tab, root: URL) -> URL? {
        let parts = tab.relativePath.isEmpty ? [] : tab.relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard !tab.relativePath.contains("\0"), parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        var url = root
        for part in parts {
            url.appendPathComponent(String(part), isDirectory: false)
            guard (try? PathGuard.validateContainedItem(url, inside: root)) != nil else { return nil }
        }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue == (tab.kind == .folder) else { return nil }
        if tab.kind == .archive, !DirectoryEnumerator.archiveExtensions.contains(url.pathExtension.lowercased()) { return nil }
        return url
    }
}

/// `windows.json` beside the settings file, with the same guards: atomic, size-limited, never through a
/// symlink, and nothing to restore when anything is wrong.
public struct SavedWindowListStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) { self.fileURL = fileURL }

    private var isSymlink: Bool {
        (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.type] as? FileAttributeType) == .typeSymbolicLink
    }

    public func load() -> SavedWindowList {
        guard !isSymlink, let size = try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber,
              size.intValue <= SavedWindowList.maxBytes, let data = try? Data(contentsOf: fileURL), data.count <= SavedWindowList.maxBytes,
              let list = try? JSONDecoder().decode(SavedWindowList.self, from: data) else { return .empty }
        return list.validated() ?? .empty
    }

    public func save(_ list: SavedWindowList) throws {
        guard !isSymlink else { throw ViewerError.symlinkRejected }
        let data = try JSONEncoder().encode(list)
        guard data.count <= SavedWindowList.maxBytes, list.tabCount <= SavedWindowList.maxTabs else { throw ViewerError.settingsCorruptedOrOversized }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: [.atomic])
    }

    /// Leaves an empty list, which names no folder. A missing file stays missing.
    public func erase() throws {
        if isSymlink || FileManager.default.fileExists(atPath: fileURL.path) { try save(.empty) }
    }
}
