import Foundation

/// Canonical 7 standard macOS Finder color tags matching `_kMDItemUserTags` indices `1...7` (`015`, `F1`).
public enum FinderColorTag: String, CaseIterable, Codable, Sendable {
    case red
    case orange
    case yellow
    case green
    case blue
    case purple
    case gray

    /// Finder `_kMDItemUserTags` color index (fixed across system languages).
    public var finderColorIndex: Int {
        switch self {
        case .gray: return 1
        case .green: return 2
        case .purple: return 3
        case .blue: return 4
        case .yellow: return 5
        case .red: return 6
        case .orange: return 7
        }
    }

    public var englishName: String {
        switch self {
        case .red: return "Red"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .gray: return "Gray"
        }
    }

    public var koreanName: String {
        switch self {
        case .red: return "빨간색"
        case .orange: return "주황색"
        case .yellow: return "노란색"
        case .green: return "녹색"
        case .blue: return "파란색"
        case .purple: return "보라색"
        case .gray: return "회색"
        }
    }

    /// All recognized standard names including exact macOS Korean/English defaults and short Korean read aliases (`F1`).
    public var aliases: Set<String> {
        switch self {
        case .red: return ["Red", "빨간색", "빨강"]
        case .orange: return ["Orange", "주황색", "주황"]
        case .yellow: return ["Yellow", "노란색", "노랑"]
        case .green: return ["Green", "녹색", "초록"]
        case .blue: return ["Blue", "파란색", "파랑"]
        case .purple: return ["Purple", "보라색", "보라"]
        case .gray: return ["Gray", "Grey", "회색"]
        }
    }

    public static func canonical(for rawTag: String) -> FinderColorTag? {
        let normalized = rawTag.precomposedStringWithCanonicalMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        for tag in allCases {
            if tag.aliases.contains(normalized) {
                return tag
            }
        }
        return nil
    }

    public static func canonicalSet(from rawTags: [String]) -> Set<FinderColorTag> {
        Set(rawTags.compactMap { canonical(for: $0) })
    }

    /// Toggles `tag` inside `existingRawTags` while preserving all unrelated custom tags intact (`Q7: A`).
    public static func toggleTag(
        _ tag: FinderColorTag,
        in existingRawTags: [String],
        preferredName: String
    ) -> [String] {
        var result: [String] = []
        var existed = false
        for raw in existingRawTags {
            if canonical(for: raw) == tag {
                existed = true
                continue
            }
            result.append(raw)
        }
        if !existed {
            result.append(preferredName)
        }
        return result
    }
}

/// Active multi-tag filter state using OR matching semantics (`015`, `Q5: A`).
public struct TagFilterState: Equatable, Sendable {
    public var selectedColors: Set<FinderColorTag>
    public var includeUntagged: Bool

    public init(selectedColors: Set<FinderColorTag> = [], includeUntagged: Bool = false) {
        self.selectedColors = selectedColors
        self.includeUntagged = includeUntagged
    }

    public var isActive: Bool {
        !selectedColors.isEmpty || includeUntagged
    }

    public func matches(entryTags: Set<FinderColorTag>) -> Bool {
        guard isActive else { return true }
        if includeUntagged && entryTags.isEmpty {
            return true
        }
        return !selectedColors.isDisjoint(with: entryTags)
    }
}

/// Errors produced by `015` file organization and Finder tagging operations.
public enum FileOrganizationError: Error, Equatable, Sendable {
    case invalidFileName
    case nameCollision
    case crossVolumeMoveUnsupported
    case outsideAuthorizedRoot
    case symlinkRejected
    case archiveReadOnly
    case fileMissing
    case permissionDenied
    case undoCollision
    /// A folder was about to be moved or copied into itself (`018` T069).
    case destinationInsideSource
    case failed
}

/// Validates base-name renames, automatically preserves extensions (`Q6: A`),
/// rejects path traversal/reserved characters, and allows APFS case-only renames (`F4`).
public enum RenameFilenameValidator {
    public static func buildRenamedURL(for originalURL: URL, newBaseName: String) throws -> URL {
        let trimmed = newBaseName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("."),
              !trimmed.contains("/"),
              !trimmed.contains(":"),
              !trimmed.contains("\0"),
              !trimmed.contains("..")
        else {
            throw FileOrganizationError.invalidFileName
        }

        let parentDir = originalURL.deletingLastPathComponent()
        let ext = originalURL.pathExtension
        let finalFilename = ext.isEmpty ? trimmed : "\(trimmed).\(ext)"
        let destinationURL = parentDir.appendingPathComponent(finalFilename, isDirectory: false)

        let origNormalized = originalURL.lastPathComponent.precomposedStringWithCanonicalMapping
        let destNormalized = finalFilename.precomposedStringWithCanonicalMapping
        let isCaseOnlySameFile = (origNormalized.caseInsensitiveCompare(destNormalized) == .orderedSame)

        if !isCaseOnlySameFile && FileManager.default.fileExists(atPath: destinationURL.path) {
            throw FileOrganizationError.nameCollision
        }
        return destinationURL
    }
}

/// Unified single-slot Undo record for Trash, Rename, and Move (`015`, `Q4: A`),
/// extended with batch and group records (`018`, data-model.md §7).
public indirect enum UndoableActionRecord: Equatable, Sendable {
    case trash(entry: ImageEntry, originalIndex: Int, originalURL: URL, trashedURL: URL, isSingleFileMode: Bool)
    case rename(entryID: String, originalURL: URL, renamedURL: URL)
    case move(entry: ImageEntry, originalIndex: Int, originalURL: URL, movedURL: URL)
    /// A folder or archive card moved to the Trash (`018` T069); it has no `ImageEntry`.
    case containerTrash(originalURL: URL, trashedURL: URL)
    /// A folder or archive card moved to another folder (`018` T069).
    case containerMove(originalURL: URL, movedURL: URL)
    /// A multi-item Trash or Move; Undo replays it in reverse order.
    case batch([UndoableActionRecord])
    /// New Folder from Selection; Undo moves every file back, then trashes the folder if empty.
    case groupIntoFolder(folderURL: URL, moves: [GroupedMove])

    /// The records an Undo replays, in replay order (reverse of how they were done).
    public var undoReplayOrder: [UndoableActionRecord] {
        switch self {
        case .batch(let records): return records.reversed()
        default: return [self]
        }
    }

    /// The original location an Undo restores (single-item records only).
    public var originalURL: URL? {
        switch self {
        case .trash(_, _, let url, _, _), .rename(_, let url, _), .move(_, _, let url, _),
             .containerTrash(let url, _), .containerMove(let url, _): return url
        case .batch, .groupIntoFolder: return nil
        }
    }

    /// Where the files of the step are now, and the folder it created. Items in the Trash are left
    /// out: no window can change them (`019` data-model §1 `FileWatch`).
    public var presentURLs: [URL] {
        switch self {
        case .trash, .containerTrash: return []
        case .rename(_, _, let url), .move(_, _, _, let url), .containerMove(_, let url): return [url]
        case .batch(let records): return records.flatMap(\.presentURLs)
        case .groupIntoFolder(let folderURL, let moves): return moves.map(\.movedURL) + [folderURL]
        }
    }

    /// Whether undoing the record changes the folder and archive cards.
    public var affectsContainers: Bool {
        switch self {
        case .containerTrash, .containerMove, .groupIntoFolder: return true
        case .batch(let records): return records.contains(where: \.affectsContainers)
        case .trash, .rename, .move: return false
        }
    }

    /// Number of items the record covers.
    public var itemCount: Int {
        switch self {
        case .batch(let records): return records.reduce(0) { $0 + $1.itemCount }
        case .groupIntoFolder(_, let moves): return moves.count
        default: return 1
        }
    }
}

/// One file moved into a new folder (`018`, data-model.md §7 `GroupedMove`).
public struct GroupedMove: Equatable, Sendable {
    public let entry: ImageEntry
    public let originalIndex: Int
    public let originalURL: URL
    public let movedURL: URL

    public init(entry: ImageEntry, originalIndex: Int, originalURL: URL, movedURL: URL) {
        self.entry = entry
        self.originalIndex = originalIndex
        self.originalURL = originalURL
        self.movedURL = movedURL
    }
}
