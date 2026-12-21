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
    ]

    public static let archiveExtensions: Set<String> = ["zip", "cbz"]

    public init() {}

    public func enumerateImages(in rootURL: URL) throws -> [ImageEntry] {
        try enumerateImages(in: rootURL, sortMode: .windowsCompatible)
    }

    public func enumerateImages(in rootURL: URL, sortMode: NaturalSortMode) throws -> [ImageEntry] {
        let fm = FileManager.default
        let contents = try fm.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        )

        var entries: [ImageEntry] = []
        for url in contents {
            // Safely skip symbolic links during folder enumeration (CWE-22).
            let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
            if values?.isSymbolicLink == true || values?.isRegularFile != true {
                continue
            }
            let ext = url.pathExtension.lowercased()
            guard Self.candidateExtensions.contains(ext) else {
                continue
            }
            let size = Int64(values?.fileSize ?? 0)
            entries.append(ImageEntry(
                id: url.lastPathComponent,
                url: url,
                detectedFormat: nil,
                fileSizeBytes: max(0, size)
            ))
        }

        return entries.sorted {
            NaturalFilenameComparator.isOrderedBefore($0.id, $1.id, mode: sortMode)
        }
    }
}
