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

    /// The item to open: the file itself for one that was opened alone.
    public var url: URL {
        guard openedAsSingleFile, let currentItemID else { return location.url }
        return location.url.appendingPathComponent(currentItemID, isDirectory: false)
    }
}

/// The closed tabs of this run of the app, newest first. They are never saved.
public struct ClosedTabStack: Sendable {
    public static let limit = 10

    public enum Popped: Sendable {
        case available(ClosedTabRecord)
        /// Its location is gone. It has been taken off the list, and the user has to be told.
        case unavailable(ClosedTabRecord)
    }

    public private(set) var records: [ClosedTabRecord] = []

    public init() {}

    public var isEmpty: Bool { records.isEmpty }

    /// The eleventh record drops the oldest one together with its access.
    public mutating func push(_ record: ClosedTabRecord) {
        records.insert(record, at: 0)
        if records.count > Self.limit { records.removeLast(records.count - Self.limit) }
    }

    /// Takes the newest record off the list, whether its location is still there or not.
    public mutating func popFirstAvailable(isAvailable: (ClosedTabRecord) -> Bool = ClosedTabStack.exists) -> Popped? {
        guard !records.isEmpty else { return nil }
        let record = records.removeFirst()
        return isAvailable(record) ? .available(record) : .unavailable(record)
    }

    /// Whether the location is there as what it was: a folder, or a file.
    public static func exists(_ record: ClosedTabRecord) -> Bool {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: record.url.path, isDirectory: &isFolder) else { return false }
        return isFolder.boolValue == (!record.openedAsSingleFile && !record.location.isArchive)
    }
}
