import Foundation

/// The number of one file operation (`019` R5).
public typealias OperationID = UUID

/// Follows one file or folder through `FolderChange`s, so that another item with the same location is
/// never taken for it (`019` data-model §1, FR-004, FR-005, Constitution VII).
public struct FileWatch: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case present
        /// Removed or renamed by this operation. Only its Undo brings the same item back.
        case gone(by: OperationID)
    }

    /// Canonical, see `FolderChange.path(of:)`.
    public let path: String
    public private(set) var state: State = .present
    private let folder: String

    public init(path: String) {
        self.path = path
        folder = FolderChange.parent(of: path)
    }

    public var isPresent: Bool { state == .present }

    public mutating func apply(_ change: FolderChange) {
        var one = [self]
        Self.apply(change, to: &one)
        self = one[0]
    }

    /// Applies one change to many files. Files mostly share a folder, so each folder is looked up once.
    public static func apply(_ change: FolderChange, to watches: inout [FileWatch]) {
        let returned = change.undoes == nil ? [] : change.added.union(change.renamed.values)
        guard !change.removed.isEmpty || !change.renamed.isEmpty || !returned.isEmpty else { return }
        var goneFolders: [String: Bool] = [:]
        var returnedFolders: [String: Bool] = [:]
        func holds(_ folder: String, _ known: inout [String: Bool], _ contains: (String) -> Bool) -> Bool {
            if let answer = known[folder] { return answer }
            let answer = FolderChange.covers(folder, contains)
            known[folder] = answer
            return answer
        }
        for index in watches.indices {
            let watch = watches[index]
            switch watch.state {
            case .present:
                let leaves = { change.removed.contains($0) || change.renamed[$0] != nil }
                if leaves(watch.path) || holds(watch.folder, &goneFolders, leaves) { watches[index].state = .gone(by: change.operation) }
            case .gone(let operation):
                guard operation == change.undoes else { continue }
                if returned.contains(watch.path) || holds(watch.folder, &returnedFolders, returned.contains) { watches[index].state = .present }
            }
        }
    }
}
