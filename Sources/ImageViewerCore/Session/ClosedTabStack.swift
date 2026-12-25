import Foundation

/// What a closed tab showed, enough to open it again (`019` FR-008, data-model §3). It holds no password,
/// selection, filter, or Undo step.
public struct ClosedTabRecord: Sendable {
    /// The folder or archive. For a file opened alone, the folder of that file.
    public let location: ContainerLocation
    public let currentItemID: String?
    public let viewMode: BrowserViewMode
    /// Keeps the sandbox access to the location alive, so that it can be opened again.
    public let grant: (any AnyObject & Sendable)?
    public let openedAsSingleFile: Bool

    public init(location: ContainerLocation, currentItemID: String?, viewMode: BrowserViewMode,
                grant: (any AnyObject & Sendable)? = nil, openedAsSingleFile: Bool = false) {
        self.location = location
        self.currentItemID = currentItemID
        self.viewMode = viewMode
        self.grant = grant
        self.openedAsSingleFile = openedAsSingleFile
    }

    /// The record for an item of `kind` at `url`.
    public init(url: URL, kind: SavedWindowList.Tab.Kind, currentItemID: String?, viewMode: BrowserViewMode, grant: (any AnyObject & Sendable)? = nil) {
        let folder = url.deletingLastPathComponent()
        let location: ContainerLocation = switch kind {
        case .folder: .folder(url)
        case .archive: .archive(url, parentFolder: folder)
        case .file: .folder(folder)
        }
        self.init(location: location, currentItemID: kind == .file ? url.lastPathComponent : currentItemID, viewMode: viewMode, grant: grant,
                  openedAsSingleFile: kind == .file)
    }

    /// The item to open: the file itself for one that was opened alone.
    public var url: URL {
        guard openedAsSingleFile, let currentItemID else { return location.url }
        return location.url.appendingPathComponent(currentItemID, isDirectory: false)
    }

    public var kind: SavedWindowList.Tab.Kind { openedAsSingleFile ? .file : location.isArchive ? .archive : .folder }
}

/// The closed tabs of this run of the app, newest first. They are never saved.
public struct ClosedTabStack: Sendable {
    public static let limit = 10

    public private(set) var records: [ClosedTabRecord] = []

    public init() {}

    public var isEmpty: Bool { records.isEmpty }

    /// The eleventh record drops the oldest one together with its access.
    public mutating func push(_ record: ClosedTabRecord) {
        records.insert(record, at: 0)
        if records.count > Self.limit { records.removeLast(records.count - Self.limit) }
    }

    /// Takes the newest record off the list. The caller checks its location and tells the user when it cannot be
    /// opened: no record is skipped silently.
    public mutating func takeNewest() -> ClosedTabRecord? {
        records.isEmpty ? nil : records.removeFirst()
    }

    /// Gives back a record whose location is not reachable now. As the oldest one it lets the next try reach the
    /// one before it. It never drops a newer record.
    public mutating func keepAsOldest(_ record: ClosedTabRecord) {
        if records.count < Self.limit { records.append(record) }
    }
}
