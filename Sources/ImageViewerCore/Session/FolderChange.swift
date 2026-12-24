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

    /// So many files that telling several windows at once would hold the main actor.
    public var isLarge: Bool { removed.count + renamed.count + tags.count + added.count > 500 }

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

    /// What is gone, as IDs of a list of one folder. A window makes it once for its list, selection, and
    /// details: making 10,000 paths again for each of them held the main actor three times as long.
    public struct GoneItems: Sendable {
        public let root: String
        public let ids: Set<String>
        /// The folder of the list itself, or one above it, is gone.
        let isAll: Bool

        /// `id` itself or a folder above it is gone. `folders` remembers the answers for folders.
        func contains(_ id: String, folders: inout [String: Bool]) -> Bool {
            if isAll || ids.contains(id) { return true }
            guard !ids.isEmpty, let slash = id.utf8.lastIndex(of: UInt8(ascii: "/")) else { return false }
            let folder = String(id[..<slash])
            if let known = folders[folder] { return known }
            let isGone = contains(folder, folders: &folders)
            folders[folder] = isGone
            return isGone
        }
    }

    public func goneItems(in root: String) -> GoneItems {
        let prefix = root.hasSuffix("/") ? root : root + "/"
        var ids: Set<String> = []
        ids.reserveCapacity(removed.count)
        ContiguousArray(prefix.utf8).withUnsafeBytes { start in
            for path in removed {
                // Compares and cuts the bytes at once: one by one, 10,000 paths take too long.
                let id = path.utf8.withContiguousStorageIfAvailable { bytes -> String? in
                    let bytes = UnsafeRawBufferPointer(bytes)
                    guard bytes.count >= start.count, memcmp(bytes.baseAddress!, start.baseAddress!, start.count) == 0 else { return nil }
                    return String(decoding: UnsafeRawBufferPointer(rebasing: bytes[start.count...]), as: UTF8.self)
                } ?? nil
                if let id {
                    ids.insert(id)
                } else if path.hasPrefix(prefix) {
                    ids.insert(String(path.dropFirst(prefix.count)))  // equal text in another Unicode form
                }
            }
        }
        return GoneItems(root: root, ids: ids, isAll: removes(root))
    }

    /// The IDs that items of the list have after this change: the same, a new one, or `nil` when gone.
    public func updatedIDs(_ ids: [String], gone: GoneItems) -> [String?] {
        var folders: [String: Bool] = [:]
        return ids.map { id in
            if gone.contains(id, folders: &folders) { return nil }
            guard !renamed.isEmpty else { return id }
            return renamed[Self.join(gone.root, id)].map { Self.relative($0, to: gone.root) } ?? id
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
    public func apply(to entries: [ImageEntry], currentIndex: Int?, gone: GoneItems) -> Result {
        var result = Result(entries: [], currentIndex: nil, current: .unchanged, removedIDs: [], renamedIDs: [:])
        result.entries.reserveCapacity(max(0, entries.count - gone.ids.count))
        result.removedIDs.reserveCapacity(min(entries.count, gone.ids.count))
        var folders: [String: Bool] = [:]
        for index in entries.indices {
            // Only the ID is read first: copying 10,000 whole entries that leave the list takes too long.
            let id = entries[index].id
            if index == currentIndex { result.currentIndex = result.entries.count }
            if gone.contains(id, folders: &folders) {
                result.removedIDs.insert(id)
                if index == currentIndex { result.current = .replaced }
            } else if !renamed.isEmpty, let newPath = renamed[Self.join(gone.root, id)] {
                let entry = entries[index]
                let name = String(newPath[newPath.index(after: newPath.lastIndex(of: "/") ?? newPath.startIndex)...])
                let updated = entry.relocated(to: entry.url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: false))
                result.renamedIDs[entry.id] = updated.id
                if index == currentIndex { result.current = .renamed }
                result.entries.append(updated)
            } else {
                result.entries.append(entries[index])
            }
        }
        if let index = result.currentIndex {
            result.currentIndex = result.entries.isEmpty ? nil : min(index, result.entries.count - 1)
        }
        return result
    }
}
