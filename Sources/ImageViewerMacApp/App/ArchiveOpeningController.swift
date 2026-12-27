import Foundation
import ImageViewerCore
import SwiftUI

/// An archive that is being read while the window still shows what it showed (`019` T105, spec Edge
/// Case "Opening takes time").
struct ArchiveOpening {
    let id = UUID()
    let name: String
    /// Decides whether the archive is still the same one when it has been read.
    var watch: FileWatch
    let tornDownVideoID: String?
    var isNoticeVisible = false

    init(url: URL, tornDownVideoID: String?) {
        name = LogRedactor.sanitize(url.lastPathComponent)
        watch = FileWatch(path: FolderChange.path(of: url))
        self.tornDownVideoID = tornDownVideoID
    }
}

enum OpeningOutcome {
    case opened
    case failed
    /// Another opening, a prompt, Cancel, or the closed window came first. Nothing was changed.
    case givenUp
}

/// Opening `.zip`/`.cbz` archives (`012`, `017` R1). Until an archive has been read, the window keeps its
/// content, folder access, password, Undo step, and history.
extension MacViewerModel {
    static let openingNoticeDelay: Duration = .seconds(1)

    var isOpeningArchive: Bool { archiveOpening != nil }

    /// Shown while an archive has been read for more than 1 s.
    var archiveOpeningNotice: String? {
        guard let archiveOpening, archiveOpening.isNoticeVisible else { return nil }
        return String(format: localized("archive.opening.notice"), archiveOpening.name)
    }

    /// The files of the window must stay where they are until the archive is open.
    func refuseWhileOpeningArchive() -> Bool {
        guard isOpeningArchive else { return false }
        diagnostic = .key("archive.opening.wait")
        return true
    }

    /// The user opens it. A tab that only comes back takes the way below and keeps its bookmark.
    public func openArchive(url: URL, acquireSecurityScope: Bool = false) {
        context.locations.forgetBookmark(of: url)
        openArchive(url: url, acquireSecurityScope: acquireSecurityScope, authorizedRoot: nil, selectedItemID: nil)
    }

    func openArchive(url: URL, acquireSecurityScope: Bool, authorizedRoot: URL?, selectedItemID: String?) {
        guard let id = beginArchiveOpening(url) else { return }  // at once, so that a later opening comes later
        Task { @MainActor [weak self] in
            await self?.readArchive(id, url: url, acquireSecurityScope: acquireSecurityScope, authorizedRoot: authorizedRoot,
                                    selectedItemID: selectedItemID)
        }
    }

    /// Indexes an archive inside `DecoderService.xpc` and shows it as a read-only container.
    /// Inside the authorized root the root's security-scope lease is kept (R1, contract C2);
    /// a directly opened archive releases it and runs without folder consent (Q25).
    /// `willLeave` runs just before the window leaves its present location.
    @discardableResult
    func loadArchive(
        url: URL,
        acquireSecurityScope: Bool,
        authorizedRoot: URL?,
        landing: BoundaryLandingPosition = .first,
        selectedItemID: String? = nil,
        willLeave: () -> Void = {}
    ) async -> OpeningOutcome {
        guard let id = beginArchiveOpening(url) else { return .failed }
        return await readArchive(id, url: url, acquireSecurityScope: acquireSecurityScope, authorizedRoot: authorizedRoot,
                                 landing: landing, selectedItemID: selectedItemID, willLeave: willLeave)
    }

    /// The Cancel button of the notice.
    func cancelArchiveOpening() {
        let tornDownVideoID = archiveOpening?.tornDownVideoID
        archiveOpening = nil
        reopenReturnedLocation()
        if let tornDownVideoID { restoreTornDownVideoIfCurrent(tornDownVideoID) }
        askForWaitingPassword()
    }

    private func beginArchiveOpening(_ url: URL) -> UUID? {
        guard !refuseWhileBatchRuns() else { return nil }
        let tornDownVideoID = closeFilePrompts()
        gallery.arbiter.disarm()
        let opening = ArchiveOpening(url: url, tornDownVideoID: tornDownVideoID)
        archiveOpening = opening
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.openingNoticeDelay)
            guard let self, archiveOpening?.id == opening.id else { return }
            archiveOpening?.isNoticeVisible = true
            if let archiveOpeningNotice { gallery.announce(archiveOpeningNotice, .low) }
        }
        return opening.id
    }

    @discardableResult
    private func readArchive(
        _ id: UUID,
        url: URL,
        acquireSecurityScope: Bool,
        authorizedRoot: URL?,
        landing: BoundaryLandingPosition = .first,
        selectedItemID: String? = nil,
        willLeave: () -> Void = {}
    ) async -> OpeningOutcome {
        defer { askForWaitingPassword() }
        let replacesAccess = SecurityScopePolicy.shouldReleaseScope(openingArchive: url, authorizedRoot: authorizedRoot)
        let access = replacesAccess && acquireSecurityScope ? context.access.grant(for: url) : nil
        let index = try? await isolatedDecoderClient.indexArchive(
            url: url,
            generationID: 1,
            maxEntries: ZipArchiveReader.maxAllowedEntries,
            sortMode: settings.naturalSortMode
        )
        guard let opening = archiveOpening, opening.id == id else { return .givenUp }
        archiveOpening = nil
        guard opening.watch.isPresent else {
            // The window waits already for this very archive.
            if missingLocation?.path == opening.watch.path { return .givenUp }
            willLeave()
            leaveForArchive(url, entries: [], replacesAccess: replacesAccess, access: access)
            showMissing(url, watch: opening.watch, currentItemID: nil)
            return .opened
        }
        guard let index else {
            diagnostic = .key("error.archiveCorrupt")
            reopenReturnedLocation()
            if let tornDownVideoID = opening.tornDownVideoID { restoreTornDownVideoIfCurrent(tornDownVideoID) }
            return .failed
        }
        willLeave()
        let entries = index.entries.map { desc in
            ImageEntry(
                id: desc.id,
                url: url,
                detectedFormat: nil,
                fileSizeBytes: Int64(min(desc.uncompressedSize, UInt64(Int64.max))),
                archiveDescriptor: desc
            )
        }
        leaveForArchive(url, entries: entries, currentIndex: landingIndex(in: entries, landing: landing, selectedItemID: selectedItemID),
                        replacesAccess: replacesAccess, access: access)
        diagnostic = nil
        if index.hasEncryptedEntries {
            pendingEncryptedArchiveURL = url
            archivePasswordFailure = nil
            showNoPicture()  // until the password is there
        } else if let current = session.currentEntry {
            scheduleDecode(url: current.url, isSlideshowAdvance: false)
        }
        return .opened
    }

    /// Everything the window gives up for the archive, in one step.
    private func leaveForArchive(_ url: URL, entries: [ImageEntry], currentIndex: Int? = nil, replacesAccess: Bool, access: FolderAccessGrant?) {
        stopSlideshow()
        videoController.teardown()
        decodeTask?.cancel()
        clearSpreadPartner()
        if replacesAccess {
            replaceAccess(with: access)
            authorizedParentRootURL = nil
        }
        clearActiveArchivePassword()
        gallery.pendingRestore = nil
        gallery.pendingPush = nil
        session = ViewerSession(
            accessMode: .archive(archiveURL: url, entryCount: entries.count),
            entries: entries,
            currentIndex: currentIndex,
            slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
            localePreference: settings.locale,
            isSidebarVisible: session.isSidebarVisible
        )
        leavePlace()
        forgetDetails()
        thumbnailCoordinator.resetForNewSession()
        scanCoordinator.reset()
        browserSelectedID = nil
        browserSelection.clear()
        setUndoableAction(nil)
        closeFilePrompts()  // no prompt is left, but a look for the next location can have begun during the reading
    }
}

/// Says that an archive is still being opened, with Cancel. It lies over the content and blocks nothing.
struct ArchiveOpeningNotice: View {
    let text: String
    let cancelTitle: String
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small).accessibilityHidden(true)
            Text(text).font(.callout).lineLimit(1).truncationMode(.middle)
            Button(cancelTitle, action: cancel)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .frame(maxWidth: 480)
        .accessibilityElement(children: .contain)
    }
}
