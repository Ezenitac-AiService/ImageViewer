import Foundation

/// Background folder-size state for Show Info (`018`, data-model.md §6).
public enum FolderSizeState: Equatable, Sendable {
    case notNeeded
    case calculating(partial: Int64)
    case complete(Int64)
    case cancelled
    case failed

    public var isFinal: Bool {
        switch self {
        case .notNeeded, .complete, .cancelled, .failed: return true
        case .calculating: return false
        }
    }
}

/// Bucket used for Show Info kind counts.
public enum SelectionKindBucket: String, CaseIterable, Sendable {
    case image, video, folder, archive

    public init(_ kind: ItemKind) {
        switch kind {
        case .image: self = .image
        case .video: self = .video
        case .folder: self = .folder
        case .archive: self = .archive
        }
    }
}

/// Show Info for the browser selection (`018` US4, FR-017, data-model.md §6, contract C9).
public struct SelectionInfoSummary: Equatable, Sendable {
    public let count: Int
    public let kindCounts: [SelectionKindBucket: Int]
    /// Files and archives (uncompressed sizes inside an archive).
    public let immediateBytes: Int64
    /// Set only inside a `.zip`/`.cbz`: the sum of the entries' compressed sizes.
    public let archiveCompressedBytes: Int64?
    public private(set) var folderBytes: FolderSizeState
    /// Present only when the selection is exactly one image.
    public private(set) var single: ImageInfoSnapshot?
    /// Capture date of the single image, when its metadata has one (missing fields are omitted).
    public private(set) var singleCaptureDate: Date?
    /// EXIF camera fields of the single image, when it has any (T072).
    public private(set) var singleCamera: CameraMetadata?
    /// Some folder contents could not be read, so the folder sum is a lower bound (T073).
    public private(set) var isFolderSizePartial = false
    /// Redacted basenames of the first items (contract C9).
    public let sampleNames: [String]

    /// One selected item as Show Info sees it.
    public struct Item: Equatable, Sendable {
        public let name: String
        public let kind: ItemKind
        public let fileSize: Int64?
        public let archiveEntry: ArchiveEntryDescriptor?

        public init(name: String, kind: ItemKind, fileSize: Int64?, archiveEntry: ArchiveEntryDescriptor? = nil) {
            self.name = name
            self.kind = kind
            self.fileSize = fileSize
            self.archiveEntry = archiveEntry
        }
    }

    public init(items: [Item], isInsideArchive: Bool) {
        count = items.count
        var counts: [SelectionKindBucket: Int] = [:]
        for item in items { counts[SelectionKindBucket(item.kind), default: 0] += 1 }
        kindCounts = counts
        if isInsideArchive {
            immediateBytes = items.reduce(0) { $0 + Int64(clamping: $1.archiveEntry?.uncompressedSize ?? 0) }
            archiveCompressedBytes = items.reduce(0) { $0 + Int64(clamping: $1.archiveEntry?.compressedSize ?? 0) }
        } else {
            immediateBytes = items.filter { $0.kind != .folder }.reduce(0) { $0 + max(0, $1.fileSize ?? 0) }
            archiveCompressedBytes = nil
        }
        folderBytes = items.contains(where: { $0.kind == .folder }) && !isInsideArchive ? .calculating(partial: 0) : .notNeeded
        single = nil
        sampleNames = items.prefix(3).map { LogRedactor.sanitize($0.name) }
    }

    public var hasFolders: Bool { (kindCounts[.folder] ?? 0) > 0 }

    /// `immediateBytes` plus the folder bytes once complete.
    public var totalBytes: Int64 {
        if case .complete(let bytes) = folderBytes { return immediateBytes + bytes }
        return immediateBytes
    }

    /// Whether the total still waits for the folder sum ("Calculating…" suffix).
    public var isCalculating: Bool {
        if case .calculating = folderBytes { return true }
        return false
    }

    /// Advances the folder state; a final state never changes again.
    public mutating func updateFolderBytes(_ state: FolderSizeState, isPartial: Bool = false) {
        guard !folderBytes.isFinal else { return }
        isFolderSizePartial = isPartial
        folderBytes = state
    }

    /// Attaches single-image details only when the selection is exactly one image.
    public mutating func attachSingle(_ snapshot: ImageInfoSnapshot?, captureDate: Date? = nil, camera: CameraMetadata? = nil) {
        guard count == 1, kindCounts[.image] == 1 else { return }
        single = snapshot
        singleCaptureDate = captureDate
        singleCamera = camera
    }
}
