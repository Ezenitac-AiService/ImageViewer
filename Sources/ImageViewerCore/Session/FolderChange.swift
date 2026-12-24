import Foundation

/// What a file operation in one window or tab did to the disk, for the others (`019` FR-004, R5,
/// data-model §1). Every path is canonical, see `path(of:)`.
public struct FolderChange: Equatable, Sendable {
    /// Folders to list again: something was added there, or the exact result is not known.
    public var directories: Set<String>
    /// Files, archives, and folders that are gone. A folder takes everything below it.
    public var removed: Set<String>
    /// Old path to new path, always within one folder.
    public var renamed: [String: String]
    public var added: Set<String>
    public var tags: [String: Set<FinderColorTag>]
    /// A folder or an archive came or went, so sidebar trees and cards change as well.
    public var changesContainers: Bool
    /// Every folder whose own items came, left, or got another name (`019` T111). Made once here, because
    /// taking 10,000 paths apart again in every window would hold the main actor.
    public let touchedFolders: Set<String>
    public let origin: UUID
    /// New for every operation; its Undo step keeps it.
    public let operation: OperationID
    /// The operation that this Undo reverses.
    public let undoes: OperationID?

    public init(directories: Set<String> = [], removed: Set<String> = [], renamed: [String: String] = [:],
                added: Set<String> = [], tags: [String: Set<FinderColorTag>] = [:], changesContainers: Bool = false,
                origin: UUID, operation: OperationID = OperationID(), undoes: OperationID? = nil) {
        let directories = directories.union(added.map(Self.parent(of:)))
        self.directories = directories
        touchedFolders = directories.union(removed.map(Self.parent(of:))).union(renamed.keys.map(Self.parent(of:)))
        self.removed = removed
        self.renamed = renamed
        self.added = added
        self.tags = tags
        self.changesContainers = changesContainers
        self.origin = origin
        self.operation = operation
        self.undoes = undoes
    }

    public var isEmpty: Bool { directories.isEmpty && removed.isEmpty && renamed.isEmpty && tags.isEmpty }

    /// The canonical path of an item that may be gone already: only its folder is resolved.
    public static func path(of url: URL) -> String {
        join(ContainerLocation.canonicalize(url.deletingLastPathComponent()).path, url.lastPathComponent)
    }

    public static func join(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("/") ? folder + name : folder + "/" + name
    }

    static func parent(of path: String) -> String {
        guard let slash = path.utf8.lastIndex(of: UInt8(ascii: "/")), slash != path.startIndex else { return "/" }
        return String(path[..<slash])
    }

    public static func isDirectChild(_ path: String, of folder: String) -> Bool { parent(of: path) == folder }

    public static func contains(_ path: String, in folder: String) -> Bool {
        path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/")
    }

    /// The part of `path` below `folder`; call only when `contains` is true.
    public static func relative(_ path: String, to folder: String) -> String {
        String(Substring(path.utf8.dropFirst(folder.utf8.count + (folder.hasSuffix("/") ? 0 : 1))))
    }

    // MARK: A window's own location

    public func removes(_ location: String) -> Bool { Self.covers(removed, location) }

    /// Whether a list of `root` can have gained items.
    public func needsRelisting(root: String, recursive: Bool) -> Bool {
        if directories.contains(root) { return true }
        guard recursive else { return false }
        return directories.contains { Self.contains($0, in: root) }
    }

    /// `path` itself or a folder above it is in the set.
    private static func covers(_ set: Set<String>, _ path: String) -> Bool {
        !set.isEmpty && covers(path, set.contains)
    }

    static func covers(_ path: String, _ contains: (String) -> Bool) -> Bool {
        var current = path
        while current != "/" {
            if contains(current) { return true }
            current = parent(of: current)
        }
        return false
    }

    // MARK: Lists

    /// The IDs that items of `root` have after this change: the same, a new one, or `nil` when gone.
    public func updatedIDs(_ ids: [String], root: String) -> [String?] {
        var goneFolders: [String: Bool] = [:]
        return ids.map { id in
            let path = Self.join(root, id)
            if removed.contains(path) { return nil }
            let folder = Self.parent(of: path)
            let isGone = goneFolders[folder] ?? Self.covers(removed, folder)
            goneFolders[folder] = isGone
            if isGone { return nil }
            return renamed[path].map { Self.relative($0, to: root) } ?? id
        }
    }

    public enum CurrentItem: Equatable, Sendable {
        case unchanged, renamed, replaced
    }

    public struct Result: Equatable, Sendable {
        public var entries: [ImageEntry]
        public var currentIndex: Int?
        public var current: CurrentItem
        public var removedIDs: Set<String>
        public var renamedIDs: [String: String]
    }

    /// Applies removals and renames to the list of `root`, whose entry IDs are paths relative to it.
    /// The current item stays, follows its rename, or gives way to its neighbor (`011` rule).
    public func apply(to entries: [ImageEntry], currentIndex: Int?, root: String) -> Result {
        var result = Result(entries: [], currentIndex: nil, current: .unchanged, removedIDs: [], renamedIDs: [:])
        result.entries.reserveCapacity(entries.count)
        var goneFolders: [String: Bool] = [:]
        for (index, entry) in entries.enumerated() {
            let path = Self.join(root, entry.id)
            let folder = Self.parent(of: path)
            let folderIsGone: Bool
            if let known = goneFolders[folder] {
                folderIsGone = known
            } else {
                folderIsGone = Self.covers(removed, folder)
                goneFolders[folder] = folderIsGone
            }
            if index == currentIndex { result.currentIndex = result.entries.count }
            if folderIsGone || removed.contains(path) {
                result.removedIDs.insert(entry.id)
                if index == currentIndex { result.current = .replaced }
            } else if let newPath = renamed[path] {
                let name = String(newPath[newPath.index(after: newPath.lastIndex(of: "/") ?? newPath.startIndex)...])
                let updated = entry.relocated(to: entry.url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: false))
                result.renamedIDs[entry.id] = updated.id
                if index == currentIndex { result.current = .renamed }
                result.entries.append(updated)
            } else {
                result.entries.append(entry)
            }
        }
        if let index = result.currentIndex {
            result.currentIndex = result.entries.isEmpty ? nil : min(index, result.entries.count - 1)
        }
        return result
    }
}
