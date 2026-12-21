import Foundation

/// Two-phase fast directory enumerator (`FR-015` / `U4` / `UX-C2`).
/// Uses extension pre-filtering with ZERO file-header reads during listing so large
/// or network (SMB/NAS) folders show the first image promptly. Leaves `detectedFormat`
/// as `nil` until `MagicByteSniffer` verifies the selected file before decoding.
public struct DirectoryEnumerator: DirectoryEnumerating {
    public static let candidateExtensions: Set<String> = [
        "jpg", "jpeg", "jpe", "jfif",
        "png", "apng",
        "gif",
        "bmp", "dib",
        "tif", "tiff",
        "webp",
        "ico",
        "heic", "heif", "heics", "hif",
        "avif",
        "jxl",
        "exr",
        "psd",
        "dds",
        "hdr",
    ]

    public static let archiveExtensions: Set<String> = ["zip", "cbz"]

    /// Strictly separate from `candidateExtensions` so `.zip`/`.cbz` archives remain images-only (`016`, `V4`, `Q3: A`).
    public static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    public static let defaultMaxRecursiveDepth = 8
    public static let defaultMaxEntries = 10_000

    public init() {}

    public func enumerateImages(in rootURL: URL) throws -> [ImageEntry] {
        try enumerateImages(in: rootURL, sortMode: .windowsCompatible, recursive: false)
    }

    public func enumerateImages(
        in rootURL: URL,
        sortMode: NaturalSortMode,
        recursive: Bool = false,
        maxDepth: Int = defaultMaxRecursiveDepth,
        maxEntries: Int = defaultMaxEntries
    ) throws -> [ImageEntry] {
        let fm = FileManager.default
        let clampedDepth = max(0, min(maxDepth, Self.defaultMaxRecursiveDepth))
        let clampedEntries = max(1, min(maxEntries, Self.defaultMaxEntries))
        let rootPath = rootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"

        var entries: [ImageEntry] = []
        var stack: [(url: URL, depth: Int)] = [(rootURL, 0)]

        while let current = stack.popLast() {
            guard entries.count < clampedEntries else { break }
            let contents = try fm.contentsOfDirectory(
                at: current.url,
                includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey, .fileSizeKey],
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
            )

            for url in contents {
                guard entries.count < clampedEntries else { break }
                // Explicitly reject symlinks at both file and directory level (`CWE-22`, `P2`).
                let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey, .fileSizeKey])
                if values?.isSymbolicLink == true {
                    continue
                }
                if values?.isDirectory == true {
                    if recursive && current.depth < clampedDepth {
                        stack.append((url, current.depth + 1))
                    }
                    continue
                }
                guard values?.isRegularFile == true else { continue }
                let ext = url.pathExtension.lowercased()
                let isImage = Self.candidateExtensions.contains(ext)
                let isVideo = Self.videoExtensions.contains(ext)
                guard isImage || isVideo else { continue }

                let size = Int64(values?.fileSize ?? 0)
                let entryID: String
                if recursive {
                    let fullPath = url.resolvingSymlinksInPath().standardizedFileURL.path
                    if fullPath.hasPrefix(rootPrefix) {
                        entryID = String(fullPath.dropFirst(rootPrefix.count))
                    } else {
                        entryID = url.lastPathComponent
                    }
                } else {
                    entryID = url.lastPathComponent
                }
                entries.append(ImageEntry(
                    id: entryID,
                    url: url,
                    detectedFormat: nil,
                    fileSizeBytes: max(0, size),
                    mediaKind: isVideo ? .video : .image
                ))
            }
        }

        return entries.sorted {
            NaturalFilenameComparator.isOrderedBefore($0.id, $1.id, mode: sortMode)
        }
    }
}
