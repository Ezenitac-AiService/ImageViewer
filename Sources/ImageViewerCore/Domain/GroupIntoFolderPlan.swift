import Foundation

/// "New Folder from Selection" validation (`018` US4, FR-016, data-model.md §7, contract C8).
public enum GroupIntoFolderPlan {
    public enum DisabledReason: String, Equatable, Sendable, CaseIterable {
        case insideArchive
        case containsFolderOrArchive
        case crossVolume
        case readOnlyLocation
        case empty
        case symlink
    }

    public enum Validation: Equatable, Sendable {
        case ok
        case disabled(DisabledReason)
    }

    /// One selected item as the plan sees it (facts gathered by the app layer).
    public struct Item: Equatable, Sendable {
        public let url: URL
        public let kind: ItemKind
        public let isSymlink: Bool
        public let volumeID: String?

        public init(url: URL, kind: ItemKind, isSymlink: Bool = false, volumeID: String? = nil) {
            self.url = url
            self.kind = kind
            self.isSymlink = isSymlink
            self.volumeID = volumeID
        }
    }

    /// Checks in a fixed order so the first blocking reason is stable.
    public static func validate(
        items: [Item],
        isInsideArchive: Bool,
        isFolderWritable: Bool,
        folderVolumeID: String?
    ) -> Validation {
        if isInsideArchive { return .disabled(.insideArchive) }
        if items.isEmpty { return .disabled(.empty) }
        if items.contains(where: { $0.kind.isContainer }) { return .disabled(.containsFolderOrArchive) }
        if items.contains(where: \.isSymlink) { return .disabled(.symlink) }
        if let folderVolumeID, items.contains(where: { $0.volumeID != nil && $0.volumeID != folderVolumeID }) {
            return .disabled(.crossVolume)
        }
        if !isFolderWritable { return .disabled(.readOnlyLocation) }
        return .ok
    }

    /// File-system name limit. Measured on APFS: 255 UTF-16 units, not bytes, so a 255-character
    /// Korean name is valid (T077).
    public static let maxNameLength = 255

    /// Validates a folder name with the `015` rename rules (no extension is added).
    public static func isValidFolderName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.utf16.count <= maxNameLength && !trimmed.hasPrefix(".") && !trimmed.contains("/")
            && !trimmed.contains(":") && !trimmed.contains("\0") && !trimmed.contains("..")
    }

    /// `base`, else `base 2`, `base 3`, … — compared case- and normalization-insensitively,
    /// as APFS does.
    public static func uniqueFolderName(base: String, existing: Set<String>) -> String {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let folded = Set(existing.map(fold))
        if !folded.contains(fold(trimmed)) { return trimmed }
        var suffix = 2
        while folded.contains(fold("\(trimmed) \(suffix)")) { suffix += 1 }
        return "\(trimmed) \(suffix)"
    }

    private static func fold(_ value: String) -> String {
        value.precomposedStringWithCanonicalMapping.lowercased()
    }
}
