import Foundation

/// One-pass direct-children listing for the gallery browser (`017`, R5, `T012`).
/// A single `contentsOfDirectory` call per folder prefetches every resource key the first screen needs,
/// so no per-file `stat` happens. Symlinks are never listed or traversed (CWE-22).
public struct ContainerScanner: Sendable {
    public static let resourceKeys: [URLResourceKey] = [
        .isSymbolicLinkKey,
        .isDirectoryKey,
        .isRegularFileKey,
        .fileSizeKey,
        .contentModificationDateKey,
        .tagNamesKey,
    ]

    public let maxEntries: Int
    public let maxDepth: Int

    public init(
        maxEntries: Int = DirectoryEnumerator.defaultMaxEntries,
        maxDepth: Int = DirectoryEnumerator.defaultMaxRecursiveDepth
    ) {
        self.maxEntries = max(1, min(maxEntries, DirectoryEnumerator.defaultMaxEntries))
        self.maxDepth = max(0, min(maxDepth, DirectoryEnumerator.defaultMaxRecursiveDepth))
    }

    /// Lists `folder`. Non-recursive: folders, archives, images, videos. Recursive: media only (Q21).
    /// Result: containers first, then media, each in `NaturalFilenameComparator` order (FR-011).
    public func scanFolder(_ folder: URL, recursive: Bool, sortMode: NaturalSortMode) throws -> [BrowserItem] {
        let fm = FileManager.default
        let rootPath = folder.resolvingSymlinksInPath().standardizedFileURL.path
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        let keySet = Set(Self.resourceKeys)

        var items: [BrowserItem] = []
        var stack: [(url: URL, depth: Int)] = [(folder, 0)]

        while let current = stack.popLast() {
            guard items.count < maxEntries else { break }
            let contents: [URL]
            do {
                contents = try fm.contentsOfDirectory(
                    at: current.url,
                    includingPropertiesForKeys: Self.resourceKeys,
                    options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
                )
            } catch {
                if current.depth == 0 { throw error }
                continue
            }

            for url in contents {
                guard items.count < maxEntries else { break }
                guard let values = try? url.resourceValues(forKeys: keySet),
                      values.isSymbolicLink != true else { continue }
                let name = url.lastPathComponent

                if values.isDirectory == true {
                    if recursive {
                        if current.depth < maxDepth { stack.append((url, current.depth + 1)) }
                    } else {
                        items.append(BrowserItem(
                            id: name, kind: .folder, name: name, url: url,
                            modifiedAt: values.contentModificationDate,
                            tags: FinderColorTag.canonicalSet(from: values.tagNames ?? [])
                        ))
                    }
                    continue
                }
                guard values.isRegularFile == true else { continue }

                let ext = url.pathExtension.lowercased()
                let kind: ItemKind
                if let archive = ArchiveFormat(pathExtension: ext), DirectoryEnumerator.archiveExtensions.contains(ext) {
                    guard !recursive else { continue } // archives never expand inline (Q21)
                    kind = .archive(archive)
                } else if DirectoryEnumerator.videoExtensions.contains(ext) {
                    kind = .video
                } else if DirectoryEnumerator.candidateExtensions.contains(ext) {
                    kind = .image
                } else {
                    continue
                }

                let size = Int64(max(0, values.fileSize ?? 0))
                let id: String
                if recursive {
                    let full = url.resolvingSymlinksInPath().standardizedFileURL.path
                    id = full.hasPrefix(rootPrefix) ? String(full.dropFirst(rootPrefix.count)) : name
                } else {
                    id = name
                }
                let entry: ImageEntry? = kind.isContainer ? nil : ImageEntry(
                    id: id, url: url, detectedFormat: nil, fileSizeBytes: size,
                    mediaKind: kind == .video ? .video : .image
                )
                items.append(BrowserItem(
                    id: id, kind: kind, name: name, url: url,
                    fileSize: size,
                    modifiedAt: values.contentModificationDate,
                    tags: FinderColorTag.canonicalSet(from: values.tagNames ?? []),
                    entry: entry
                ))
            }
        }
        return Self.naturalOrder(items, sortMode: sortMode)
    }

    /// Maps an XPC/`ZipArchiveReader` index to read-only image items (archive inner order, FR-011).
    public static func items(fromArchiveIndex index: ArchiveIndexResult, archiveURL: URL) -> [BrowserItem] {
        index.entries.map { descriptor in
            let size = Int64(min(descriptor.uncompressedSize, UInt64(Int64.max)))
            return BrowserItem(
                id: descriptor.id,
                kind: .image,
                name: descriptor.displayName,
                url: archiveURL,
                fileSize: size,
                entry: ImageEntry(
                    id: descriptor.id, url: archiveURL, detectedFormat: nil,
                    fileSizeBytes: size, archiveDescriptor: descriptor
                )
            )
        }
    }

    /// Containers first, media second, both in natural order by ID.
    public static func naturalOrder(_ items: [BrowserItem], sortMode: NaturalSortMode) -> [BrowserItem] {
        NaturalFilenameComparator.sorted(items.filter { $0.kind.isContainer }, mode: sortMode) { $0.id }
            + NaturalFilenameComparator.sorted(items.filter { !$0.kind.isContainer }, mode: sortMode) { $0.id }
    }
}
