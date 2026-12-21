import Foundation

/// Direction for jumping between sibling folders containing supported images (`013`, `FR-003`).
public enum FolderNavigationDirection: Equatable, Sendable {
    case previous
    case next
}

/// Clean-room, sandbox-safe sibling folder navigator (`R1`, `Q2`).
/// Strictly operates inside `authorizedRoot` and skips empty or symlinked directories (`CWE-22`).
public enum SiblingFolderNavigator {
    public static func adjacentImageFolder(
        from currentFolder: URL,
        insideAuthorizedRoot root: URL,
        direction: FolderNavigationDirection,
        sortMode: NaturalSortMode = .windowsCompatible
    ) -> URL? {
        let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL
        let canonicalCurrent = currentFolder.resolvingSymlinksInPath().standardizedFileURL
        // Never ascend to or above the user-granted security-scope root (`R1`, `Q2`).
        guard canonicalCurrent.path != canonicalRoot.path else { return nil }

        let parent = canonicalCurrent.deletingLastPathComponent().standardizedFileURL
        let rootPrefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
        guard parent.path == canonicalRoot.path || parent.path.hasPrefix(rootPrefix) else {
            return nil
        }

        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: parent,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        ) else {
            return nil
        }

        let folders = children.compactMap { url -> URL? in
            let vals = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            guard vals?.isSymbolicLink != true, vals?.isDirectory == true else { return nil }
            return url.standardizedFileURL
        }.sorted {
            NaturalFilenameComparator.isOrderedBefore($0.lastPathComponent, $1.lastPathComponent, mode: sortMode)
        }

        guard let currentIdx = folders.firstIndex(where: { $0.path == canonicalCurrent.path }) else {
            return nil
        }

        let step = (direction == .next) ? 1 : -1
        var idx = currentIdx + step
        let enumerator = DirectoryEnumerator()

        while idx >= 0 && idx < folders.count {
            let candidate = folders[idx]
            if let entries = try? enumerator.enumerateImages(in: candidate, sortMode: sortMode, recursive: false),
               !entries.isEmpty {
                return candidate
            }
            idx += step
        }
        return nil
    }
}
