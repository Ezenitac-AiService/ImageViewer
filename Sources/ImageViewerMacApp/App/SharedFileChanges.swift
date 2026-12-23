import AppKit
import Foundation
import ImageViewerCore
import SwiftUI

/// The folder or archive of a window is gone: another window trashed or moved it (`019`, spec Edge
/// Case "Deleted current folder").
public struct MissingLocation: Equatable, Sendable {
    public let name: String
    let path: String
    /// The nearest folder above it that still exists.
    public let nearestParent: URL?
}

/// One file operation at a time, and its result in every window (`019` FR-004, FR-005, contract C4).
extension MacViewerModel {
    // MARK: The lock

    /// Why file commands are off here while another window works, or `nil`.
    public var fileCommandBlockedReason: String? {
        context.fileLock.isHeld(byOtherThan: id) ? localized("batch.busyElsewhere") : nil
    }

    /// Explains a refused file command. Returns `true` while another window changes files.
    func refuseWhileOthersWork() -> Bool {
        guard let reason = fileCommandBlockedReason else { return false }
        diagnosticMessage = reason
        return true
    }

    /// Claims the right to change files. Every `true` needs one `endFileOperation()`.
    func beginFileOperation() -> Bool {
        guard !refuseWhileOthersWork() else { return false }
        guard context.fileLock.acquire(by: id) else {
            diagnosticMessage = localized("batch.busy")
            return false
        }
        return true
    }

    func endFileOperation() { context.fileLock.release(by: id) }

    // MARK: Telling the others

    func publishChange(directories: [URL] = [], removed: [URL] = [], renamed: [URL: URL] = [:], added: [URL] = [],
                       tags: [URL: Set<FinderColorTag>] = [:], changesContainers: Bool = false) {
        guard context.settings.allSessions.count > 1 else { return }
        // Items of one operation mostly share a folder, so each folder is resolved once.
        var folders: [String: String] = [:]
        func path(_ url: URL) -> String {
            let folder = url.deletingLastPathComponent()
            let canonical = folders[folder.path] ?? ContainerLocation.canonicalize(folder).path
            folders[folder.path] = canonical
            return FolderChange.join(canonical, url.lastPathComponent)
        }
        context.publish(FolderChange(
            directories: Set(directories.map { ContainerLocation.canonicalize($0).path }),
            removed: Set(removed.map(path)),
            renamed: Dictionary(renamed.map { (path($0), path($1)) }, uniquingKeysWith: { a, _ in a }),
            added: Set(added.map(path)),
            tags: Dictionary(tags.map { (path($0), $1) }, uniquingKeysWith: { a, _ in a }),
            changesContainers: changesContainers,
            origin: id
        ))
    }

    // MARK: A change made elsewhere

    func receive(_ change: FolderChange) {
        guard change.origin != id, !change.isEmpty else { return }
        if change.changesContainers { folderTreeRevision += 1 }
        if let missing = missingLocation {
            if change.restores(missing.path) { reopenLocation() }
            return
        }
        updateRenamePrompt(for: change)
        switch session.accessMode {
        case .folder(let root, _):
            let rootPath = listedRootPath ?? ContainerLocation.canonicalize(root).path
            guard !change.removes(rootPath) else { return loseLocation(root, path: rootPath) }
            applyToList(change, root: rootPath)
            if change.needsRelisting(root: rootPath, recursive: isRecursiveEffective) {
                relistCurrentFolder()
            } else if change.changesContainers, change.removed.contains(where: { FolderChange.isDirectChild($0, of: rootPath) }) {
                Task { await rescanCards() }
            }
        case .archive(let url, _):
            let path = FolderChange.path(of: url)
            if change.removes(path) { loseLocation(url, path: path) }
        case .singleFile(let url):
            let path = FolderChange.path(of: url)
            if change.removes(path) {
                loseLocation(url, path: path)
            } else if let renamed = change.renamed[path] {
                followSingleFileRename(url, to: URL(fileURLWithPath: renamed).lastPathComponent)
            }
        }
    }

    /// A Rename prompt belongs to one file: it follows that file, and closes when the file is gone.
    private func updateRenamePrompt(for change: FolderChange) {
        guard isRenamePresented, let target = renameTarget else { return }
        let path = FolderChange.path(of: target.url)
        if change.removes(path) {
            cancelRename()
            diagnosticMessage = localized("error.trashMissing")
        } else if let renamed = change.renamed[path] {
            let name = URL(fileURLWithPath: renamed).lastPathComponent
            renameTarget = target.relocated(to: target.url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: false))
        }
    }

    private func applyToList(_ change: FolderChange, root: String) {
        for (path, tags) in change.tags where FolderChange.contains(path, in: root) {
            let id = FolderChange.relative(path, to: root)
            entryTags[id] = tags
            scanCoordinator.updateContainerTags([id: tags])
        }
        guard !change.removed.isEmpty || !change.renamed.isEmpty, !session.entries.isEmpty else { return }
        let result = change.apply(to: session.entries, currentIndex: session.currentIndex, root: root)
        guard !result.removedIDs.isEmpty || !result.renamedIDs.isEmpty else { return }
        thumbnailCoordinator.purgeThumbnails(for: result.removedIDs.union(result.renamedIDs.keys))
        for (old, new) in result.renamedIDs {
            entryTags[new] = entryTags.removeValue(forKey: old)
            followRename(from: old, to: new)
        }
        var updated = session
        updated.entries = result.entries
        updated.currentIndex = result.currentIndex
        updated.generation &+= 1
        if result.current == .replaced { updated.transform.reset() }
        session = updated
        if let selected = browserSelectedID, result.removedIDs.contains(selected) { browserSelectedID = nil }
        if !browserSelection.isEmpty { browserSelection.retain(only: browserVisibleOrder) }
        if result.current != .unchanged { showCurrentEntry() }
    }

    private func followSingleFileRename(_ url: URL, to name: String) {
        let renamed = url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: false)
        guard let entry = session.currentEntry?.relocated(to: renamed) else { return }
        var updated = session
        updated.accessMode = .singleFile(url: renamed)
        updated.entries = [entry]
        session = updated
        showCurrentEntry()
    }

    /// Lists the current folder again off the main actor. A change that arrives meanwhile starts it
    /// over, so an older listing never brings a removed file back.
    private func relistCurrentFolder() {
        relistRequests += 1
        guard relistTask == nil else { return }
        relistTask = Task { [weak self] in
            await self?.runRelisting()
            self?.relistTask = nil
        }
    }

    private func runRelisting() async {
        var served = 0
        while served != relistRequests, !Task.isCancelled {
            served = relistRequests
            guard case .folder(let root, _) = session.accessMode, missingLocation == nil else { return }
            let (sortMode, recursive) = (settings.naturalSortMode, isRecursiveEffective)
            // The card scan reads the same folder, so its list is used when it is complete.
            var listed = await rescanCards()
            if recursive || listed == nil {
                listed = await Task.detached(priority: .userInitiated) {
                    try? DirectoryEnumerator().enumerateImages(in: root, sortMode: sortMode, recursive: recursive)
                }.value
            }
            guard let listed else { continue }
            guard served == relistRequests, currentFolderURL == root, missingLocation == nil else { continue }
            applyListing(sortedForBrowser(listed))
        }
    }

    private func applyListing(_ entries: [ImageEntry]) {
        guard entries != session.entries else { return }
        let old = session
        let known = Set(old.entries.map(\.id))
        var updated = session
        updated.entries = entries
        updated.currentIndex = old.currentEntry.flatMap { current in entries.firstIndex { $0.id == current.id } }
            ?? (entries.isEmpty ? nil : min(old.currentIndex ?? 0, entries.count - 1))
        updated.generation &+= 1
        let keepsImage = updated.currentEntry?.id == old.currentEntry?.id
        if !keepsImage { updated.transform.reset() }
        thumbnailCoordinator.purgeThumbnails(for: Set(entries.map(\.id)).symmetricDifference(known))
        session = updated
        if !browserSelection.isEmpty { browserSelection.retain(only: browserVisibleOrder) }
        if !keepsImage { showCurrentEntry() }
    }

    @discardableResult
    private func rescanCards() async -> [ImageEntry]? {
        guard case .folder(let root, _) = session.accessMode else { return nil }
        return await scanCoordinator.rescan(folder: root, sortMode: settings.naturalSortMode, previewStyle: settings.folderPreviewStyle)
    }

    // MARK: A lost folder

    private func loseLocation(_ url: URL, path: String) {
        stopSlideshow()
        videoController.teardown()
        decodeTask?.cancel()
        trashConfirmation = nil
        batchTrashConfirmation = nil
        newFolderPrompt = nil
        cancelRename()
        clearActiveArchivePassword()
        browserSelection.clear()
        browserSelectedID = nil
        thumbnailCoordinator.resetForNewSession()
        scanCoordinator.reset()
        var updated = session
        updated.entries = []
        updated.currentIndex = nil
        updated.transform.reset()
        session = updated
        showCurrentEntry()
        diagnosticMessage = nil
        var parent = url.deletingLastPathComponent()
        var isFolder: ObjCBool = false
        while !(FileManager.default.fileExists(atPath: parent.path, isDirectory: &isFolder) && isFolder.boolValue), parent.path != "/" {
            parent = parent.deletingLastPathComponent()
        }
        let missing = MissingLocation(name: LogRedactor.sanitize(url.lastPathComponent), path: path,
                                      nearestParent: parent.path == "/" ? nil : parent)
        missingLocation = missing
        AccessibilityAnnouncer.announce(String(format: localized("missing.message"), missing.name))
    }

    /// The folder is back (Undo in the other window): show it again.
    private func reopenLocation() {
        switch session.accessMode {
        case .folder(let url, _):
            openFolder(url: url, persistBookmark: false, authorizedParentRoot: authorizedParentRootURL ?? url)
        case .archive(let url, _):
            let root = authorizedParentRootURL
            Task { await loadArchive(url: url, acquireSecurityScope: root == nil, authorizedRoot: root) }
        case .singleFile(let url):
            if DirectoryEnumerator.videoExtensions.contains(url.pathExtension.lowercased()) {
                openSingleVideo(url: url, keepsAccess: true)
            } else {
                openSingleFile(url: url, keepsAccess: true)
            }
        }
    }

    /// Opens the nearest folder that still exists. Outside the folder the user has allowed, the
    /// system's folder panel asks for it.
    public func openNearestParent() async {
        guard let missing = missingLocation else { return }
        if let parent = missing.nearestParent, let root = authorizedParentRootURL,
           let location = ContainerLocation.folder(parent, authorizedRoot: root) {
            await openContainer(location, origin: .goUp)
        } else if let folder = filePanel?.chooseParentFolder(suggestedURL: missing.nearestParent) {
            openFolder(url: folder, persistBookmark: true, acquireSecurityScope: true)
        }
    }
}

/// Shown instead of the content while the window's folder is missing.
struct MissingLocationView: View {
    @ObservedObject var model: MacViewerModel
    let location: MissingLocation

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "questionmark.folder").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(String(format: model.localized("missing.message"), location.name))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)
            Button(model.localized("missing.openParent")) { Task { await model.openNearestParent() } }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
