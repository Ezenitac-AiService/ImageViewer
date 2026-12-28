import Foundation
import ImageViewerCore
import ObjectiveC
import SwiftUI
import Synchronization

private nonisolated(unsafe) var activePlaceAccessKey: UInt8 = 0

/// The sandbox access of a tab, and the folder that the user allowed with it. A new, closed, or restored
/// tab on the same folder shares it (`019` R6).
final class TabAccess: Sendable {
    let grant: FolderAccessGrant?
    /// The allowed folder; `nil` for an archive or a file that was opened alone.
    let root: URL?
    /// Set as long as nobody knows whether a saved tab can be opened. The tab is saved again with it.
    let stored: StoredTab?
    private let storedPlaceAccess: Mutex<PlaceAccess?>

    var placeAccess: PlaceAccess? {
        storedPlaceAccess.withLock { $0 } ?? grant?.placeAccess
    }

    init(grant: FolderAccessGrant?, root: URL?, stored: StoredTab? = nil, placeAccess: PlaceAccess? = nil) {
        self.grant = grant
        self.root = root
        self.stored = stored
        self.storedPlaceAccess = Mutex(placeAccess)
    }

    func releasePlaceAccess() {
        storedPlaceAccess.withLock { $0 = nil }
        grant?.setPlaceAccess(nil)
    }
}

/// A tab of the last run as it was saved (`019` FR-008a).
struct StoredTab: Sendable {
    let bookmark: Data
    let tab: SavedWindowList.Tab
}

/// What a tab shows, in one form for `⌘T`, background tabs, `⌘⇧T`, and restoring (`019` FR-007–FR-008a).
extension MacViewerModel {
    /// Retains the tab's `PlaceAccess` even when `activeAccess` (`FolderAccessGrant`) is `nil`
    /// (for example, folders opened without security scope), so quitting never creates bookmarks (`027` T058).
    var activePlaceAccess: PlaceAccess? {
        get { objc_getAssociatedObject(self, &activePlaceAccessKey) as? PlaceAccess }
        set { objc_setAssociatedObject(self, &activePlaceAccessKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    /// The location that this tab shows, never one that is still being opened. A tab that has shown nothing
    /// yet counts with the one that it was made for; an empty tab has none.
    var place: ClosedTabRecord? {
        if let madeFor { return madeFor }
        guard let shownPlace else { return place(canonicalize: ContainerLocation.canonicalize) }
        let access = TabAccess(grant: activeAccess, root: authorizedParentRootURL, placeAccess: activePlaceAccess ?? activeAccess?.placeAccess)
        let item = missingLocation?.currentItemID ?? session.currentEntry?.id
        switch session.accessMode {
        case .folder(let url, _):
            guard url.path != "/" else { return pendingRestoredPlace }
            return ClosedTabRecord(location: .folder(shownPlace.url), currentItemID: item, viewMode: viewMode, grant: access)
        case .archive:
            let archive = shownPlace.url
            return ClosedTabRecord(location: .archive(archive, parentFolder: archive.deletingLastPathComponent()),
                                   currentItemID: item, viewMode: viewMode, grant: access)
        case .singleFile(let url):
            return ClosedTabRecord(location: .folder(shownPlace.url),
                                   currentItemID: url.lastPathComponent, viewMode: viewMode, grant: access, openedAsSingleFile: true)
        }
    }

    /// `canonicalize` asks the volume, which can take any time.
    func place(canonicalize: (URL) -> URL) -> ClosedTabRecord? {
        if let madeFor { return madeFor }
        let access = TabAccess(grant: activeAccess, root: authorizedParentRootURL, placeAccess: activePlaceAccess ?? activeAccess?.placeAccess)
        let item = missingLocation?.currentItemID ?? session.currentEntry?.id
        switch session.accessMode {
        case .folder(let url, _):
            guard url.path != "/" else { return pendingRestoredPlace }
            return ClosedTabRecord(location: .folder(canonicalize(url)), currentItemID: item, viewMode: viewMode, grant: access)
        case .archive(let url, _):
            let archive = canonicalize(url)
            return ClosedTabRecord(location: .archive(archive, parentFolder: archive.deletingLastPathComponent()), currentItemID: item,
                                   viewMode: viewMode, grant: access)
        case .singleFile(let url):
            return ClosedTabRecord(location: .folder(canonicalize(url.deletingLastPathComponent())),
                                   currentItemID: url.lastPathComponent, viewMode: viewMode, grant: access, openedAsSingleFile: true)
        }
    }

    /// Shows the location that a tab was made for once it answers. Until then, and when it cannot be opened, the
    /// tab keeps it, so it is tried again whenever the tab is shown (`019` data-model §3).
    func openMadeForPlace() {
        guard let place = madeFor else { return }
        let check = UUID()
        placeCheck = check
        context.locations.check(place, connectsVolume: true) { [weak self] answer in
            // Also after the limit, unless the tab is hidden or the user has opened something else in it.
            guard let self, placeCheck == check, !isTabHidden, !isOpeningArchive else { return }
            stopWaitingForPlace()
            switch answer {
            case .available(let place): showPlace(place)
            case .missing(let reason, let parent): showMissingPlace(place, reason: reason, nearestParent: parent)
            }
        }
        Task { [weak self] in
            try? await Task.sleep(for: LocationChecks.startLimit)
            guard let self, placeCheck == check else { return }
            isWaitingForPlace = missingLocation == nil
            try? await Task.sleep(for: LocationChecks.announcedAfter - LocationChecks.startLimit)
            if placeCheck == check, !isTabHidden, !isOpeningArchive, let waitingText { gallery.announce(waitingText, .low) }
            try? await Task.sleep(for: LocationChecks.shownLimit - LocationChecks.announcedAfter)
            guard placeCheck == check, !isTabHidden, !isOpeningArchive else { return }
            showMissingPlace(place, reason: .noAnswer, nearestParent: nil)
        }
    }

    /// Which location the tab waits for (`019` T136, contract C6).
    var waitingText: String? {
        guard isWaitingForPlace, let madeFor else { return nil }
        return String(format: localized("tab.waiting"), LogRedactor.sanitize(madeFor.url.lastPathComponent))
    }

    private func stopWaitingForPlace() {
        placeCheck = nil
        isWaitingForPlace = false
    }

    /// Cancels waiting for a restored or reopened tab's place and moves it to its "not reachable" screen.
    /// `madeFor` stays set so switching back to the tab retries (`027` T021, contract C1).
    func cancelWaitingForPlace() {
        guard isWaitingForPlace || placeCheck != nil, let place = madeFor else { return }
        stopWaitingForPlace()
        showMissingPlace(place, reason: .noAnswer, nearestParent: nil)
    }

    /// The window shows something now, or starts to: what it was made for or waited for does not matter any more.
    func leavePlace() {
        stopWaitingForPlace()
        missingLocation = nil
        madeFor = nil
        pendingRestoredPlace = nil
    }

    /// Opens a location that has just answered.
    func showPlace(_ place: ClosedTabRecord) {
        leavePlace()
        let access = place.grant as? TabAccess
        replaceAccess(with: access?.grant)
        viewMode = place.viewMode
        switch place.kind {
        case .file:
            if let existing = access?.placeAccess {
                activePlaceAccess = existing
            }
            if DirectoryEnumerator.videoExtensions.contains(place.url.pathExtension.lowercased()) {
                openSingleVideo(url: place.url, keepsAccess: true)
            } else {
                openSingleFile(url: place.url, keepsAccess: true)
            }
        case .archive:
            authorizedParentRootURL = access?.root
            // Outside an allowed folder the archive has its own grant, which the registry finds again.
            openArchive(url: place.url, acquireSecurityScope: access?.grant != nil, authorizedRoot: access?.root, selectedItemID: place.currentItemID)
        case .folder:
            if let existing = access?.placeAccess {
                activePlaceAccess = existing
            }
            pendingRestoredPlace = place
            guard let id = beginPlaceOpening(url: place.url, kind: .folder) else { return }
            let task = Task { @MainActor [weak self] () -> OpeningOutcome in
                guard let self else { return .givenUp }
                let outcome = await self.readFolder(
                    id,
                    url: place.url,
                    persistBookmark: false,
                    acquireSecurityScope: false,
                    authorizedParentRoot: access?.root ?? place.url,
                    selectedItemID: place.currentItemID
                )
                if self.pendingRestoredPlace?.url == place.url {
                    self.pendingRestoredPlace = nil
                }
                if outcome == .failed {
                    // Distinguish timeout ("missing.noAnswer") from other listing failures (`027` contract C1).
                    let wasNoAnswer = self.diagnostic == .key("missing.noAnswer", name: LogRedactor.sanitize(place.url.lastPathComponent))
                    self.madeFor = place
                    self.diagnostic = nil  // the state below says it
                    if wasNoAnswer {
                        self.showMissingPlace(place, reason: .noAnswer, nearestParent: nil)
                    } else {
                        self.showMissingPlace(place, reason: .unreadable, nearestParent: place.url.deletingLastPathComponent())
                    }
                }
                return outcome
            }
            folderOpeningTask = task
        }
    }

    /// The tab stays and says what is known about its location.
    func showMissingPlace(_ place: ClosedTabRecord, reason: MissingLocation.Reason, nearestParent: URL?) {
        isWaitingForPlace = false
        viewMode = place.viewMode
        let access = place.grant as? TabAccess
        replaceAccess(with: access?.grant)
        authorizedParentRootURL = reason == .noAnswer ? nil : access?.root
        // Views look at the folder of the session. One that does not answer would stop the whole app.
        let folder = reason == .noAnswer ? URL(fileURLWithPath: "/", isDirectory: true) : place.url
        let mode: AccessMode = switch reason == .noAnswer ? .folder : place.kind {
        case .file: .singleFile(url: folder)
        case .archive: .archive(archiveURL: folder, entryCount: 0)
        case .folder: .folder(rootURL: folder, bookmarkState: .none)
        }
        session = ViewerSession(accessMode: mode, entries: [], currentIndex: nil, slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
                                localePreference: settings.locale, isSidebarVisible: session.isSidebarVisible)
        show(MissingLocation(name: LogRedactor.sanitize(place.url.lastPathComponent), reason: reason, watch: FileWatch(path: place.url.path),
                             nearestParent: nearestParent, currentItemID: place.currentItemID))
    }
}

/// Shown while a tab waits for its location. No black canvas is behind it.
struct WaitingPlaceView: View {
    let text: String
    /// Not in tests that look at the text alone.
    var showsIndicator = true
    var cancelTitle: String? = nil
    var onCancel: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            if showsIndicator { ProgressView() }
            Text(text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 420)
            if let cancelTitle, let onCancel {
                Button(cancelTitle, action: onCancel)
                    .accessibilityLabel(cancelTitle)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
