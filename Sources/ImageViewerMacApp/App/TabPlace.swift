import Foundation
import ImageViewerCore

/// The sandbox access of a tab, and the folder that the user allowed with it. A new, closed, or restored
/// tab on the same folder shares it (`019` R6).
final class TabAccess: Sendable {
    let grant: FolderAccessGrant?
    /// The allowed folder; `nil` for an archive or a file that was opened alone.
    let root: URL?

    init(grant: FolderAccessGrant?, root: URL?) {
        self.grant = grant
        self.root = root
    }
}

/// What a tab shows, in one form for `⌘T`, background tabs, `⌘⇧T`, and restoring (`019` FR-007–FR-008a).
extension MacViewerModel {
    /// The location that this tab shows, never one that is still being opened. A tab that has shown nothing
    /// yet counts with the one that it was made for; an empty tab has none.
    var place: ClosedTabRecord? {
        let access = TabAccess(grant: activeAccess, root: authorizedParentRootURL)
        let item = missingLocation?.currentItemID ?? session.currentEntry?.id
        switch session.accessMode {
        case .folder(let url, _):
            guard url.path != "/" else { return madeFor }
            return ClosedTabRecord(location: .folder(ContainerLocation.canonicalize(url)), currentItemID: item, viewMode: viewMode, grant: access)
        case .archive(let url, _):
            let archive = ContainerLocation.canonicalize(url)
            return ClosedTabRecord(location: .archive(archive, parentFolder: archive.deletingLastPathComponent()), currentItemID: item,
                                   viewMode: viewMode, grant: access)
        case .singleFile(let url):
            return ClosedTabRecord(location: .folder(ContainerLocation.canonicalize(url.deletingLastPathComponent())),
                                   currentItemID: url.lastPathComponent, viewMode: viewMode, grant: access, openedAsSingleFile: true)
        }
    }

    /// Shows the location that a new tab was made for.
    func openMadeForPlace() {
        guard let place = madeFor else { return }
        madeFor = nil
        let access = place.grant as? TabAccess
        replaceAccess(with: access?.grant)
        viewMode = place.viewMode
        guard ClosedTabStack.exists(place) else {
            // It went away after the tab was made. The tab stays and says so.
            authorizedParentRootURL = access?.root
            let mode: AccessMode = place.openedAsSingleFile ? .singleFile(url: place.url)
                : place.location.isArchive ? .archive(archiveURL: place.url, entryCount: 0) : .folder(rootURL: place.url, bookmarkState: .none)
            session = ViewerSession(accessMode: mode, entries: [], currentIndex: nil, slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
                                    localePreference: settings.locale, isSidebarVisible: session.isSidebarVisible)
            return showMissing(place.url, watch: FileWatch(path: FolderChange.path(of: place.url)), currentItemID: place.currentItemID)
        }
        if place.openedAsSingleFile {
            if DirectoryEnumerator.videoExtensions.contains(place.url.pathExtension.lowercased()) {
                openSingleVideo(url: place.url, keepsAccess: true)
            } else {
                openSingleFile(url: place.url, keepsAccess: true)
            }
        } else if place.location.isArchive {
            authorizedParentRootURL = access?.root
            // Outside an allowed folder the archive has its own grant, which the registry finds again.
            openArchive(url: place.url, acquireSecurityScope: access?.grant != nil, authorizedRoot: access?.root, selectedItemID: place.currentItemID)
        } else {
            openFolder(url: place.url, persistBookmark: false, authorizedParentRoot: access?.root ?? place.url, selectedItemID: place.currentItemID)
        }
    }
}
