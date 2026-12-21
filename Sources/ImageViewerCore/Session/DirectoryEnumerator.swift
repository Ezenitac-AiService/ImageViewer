import Foundation

/// Two-phase fast directory enumerator (`FR-015` / `U4` / `UX-C2`).
/// Uses extension pre-filtering with ZERO file-header reads during listing so large
/// or network (SMB/NAS) folders show the first image promptly. Leaves `detectedFormat`
/// as `nil` until `MagicByteSniffer` verifies the selected file before decoding.
public struct DirectoryEnumerator: DirectoryEnumerating {
    private static let candidateExtensions: Set<String> = [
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

    public init() {}

    public func enumerateImages(in rootURL: URL) throws -> [ImageEntry] {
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
            $0.id.localizedStandardCompare($1.id) == .orderedAscending
        }
    }
}
