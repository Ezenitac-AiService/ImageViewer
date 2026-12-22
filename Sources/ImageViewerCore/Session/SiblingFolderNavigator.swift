import Foundation

/// Direction for jumping between sibling folders containing supported images (`013`, `FR-003`).
public enum FolderNavigationDirection: Equatable, Sendable {
    case previous
    case next
}

/// Clean-room, sandbox-safe sibling folder navigator (`R1`, `Q2`).
/// Strictly operates inside `authorizedRoot` and skips empty or symlinked directories (`CWE-22`).
public enum SiblingFolderNavigator {
    /// Folder-only sibling jump kept for `013` callers. Shares candidate listing and the Q8
    /// folder rule with `SiblingContainerNavigator` (`017`, `T022`); archives are not considered here.
    public static func adjacentImageFolder(
        from currentFolder: URL,
        insideAuthorizedRoot root: URL,
        direction: FolderNavigationDirection,
        sortMode: NaturalSortMode = .windowsCompatible
    ) -> URL? {
        guard let current = ContainerLocation.folder(currentFolder, authorizedRoot: root) else { return nil }
        let folders = SiblingContainerNavigator.siblingCandidates(of: current, root: root, sortMode: sortMode)
            .filter { !$0.isArchive }
        guard let currentIdx = folders.firstIndex(where: { $0.url.path == current.url.path }) else { return nil }

        let step = (direction == .next) ? 1 : -1
        var idx = currentIdx + step
        while idx >= 0 && idx < folders.count {
            let candidate = folders[idx].url
            if SiblingContainerNavigator.folderQualifies(candidate) {
                return candidate
            }
            idx += step
        }
        return nil
    }
}
