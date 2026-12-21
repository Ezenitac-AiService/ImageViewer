import Foundation

/// Enumerates regular non-symlink image files inside a root directory with deterministic sorting.
public struct DirectoryEnumerator: DirectoryEnumerating {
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
            guard let format = try? MagicByteSniffer.detect(url: url) else {
                continue
            }
            let size = Int64(values?.fileSize ?? 0)
            entries.append(ImageEntry(
                id: url.lastPathComponent,
                url: url,
                detectedFormat: format,
                fileSizeBytes: max(0, size)
            ))
        }

        return entries.sorted {
            $0.id.localizedStandardCompare($1.id) == .orderedAscending
        }
    }
}
