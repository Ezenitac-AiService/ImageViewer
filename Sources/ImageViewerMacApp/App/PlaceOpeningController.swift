import Foundation
import ImageViewerCore
import SwiftUI

/// A place (folder, archive, or search) that is being read while the window still shows what it showed
/// (`019` T105, `027` T012, spec Edge Case "Opening takes time").
struct PlaceOpening: Sendable {
    enum Kind: String, Equatable, Sendable {
        case folder
        case archive
        case search
    }

    let id: UUID
    let name: String
    let kind: Kind
    let startedAt: ContinuousClock.Instant
    /// Decides whether the target is still the same one when it has been read.
    var watch: FileWatch
    let tornDownVideoID: String?
    var isNoticeVisible = false

    init(
        id: UUID = UUID(),
        name: String,
        kind: Kind,
        startedAt: ContinuousClock.Instant = .now,
        watch: FileWatch,
        tornDownVideoID: String? = nil,
        isNoticeVisible: Bool = false
    ) {
        self.id = id
        self.name = LogRedactor.sanitize(name)
        self.kind = kind
        self.startedAt = startedAt
        self.watch = watch
        self.tornDownVideoID = tornDownVideoID
        self.isNoticeVisible = isNoticeVisible
    }

    init(
        url: URL,
        kind: Kind = .archive,
        startedAt: ContinuousClock.Instant = .now,
        tornDownVideoID: String?
    ) {
        self.init(
            name: url.lastPathComponent,
            kind: kind,
            startedAt: startedAt,
            watch: FileWatch(path: FolderChange.path(of: url)),
            tornDownVideoID: tornDownVideoID
        )
    }
}

/// Compatibility alias so existing callers keep compiling until T014 migrates them to `PlaceOpening`.
typealias ArchiveOpening = PlaceOpening

/// Injectable time source for scheduling the delayed opening notice.
struct PlaceOpeningClock: Sendable {
    var now: @Sendable () -> ContinuousClock.Instant = { .now }
    var sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }

    static let live = PlaceOpeningClock()
}

/// Classifies an archive-indexing failure into either `"error.placeUnread"` (transient I/O, helper, or access
/// failure) or `"error.archiveCorrupt"` (content refused, symlink, unsupported, or corrupt archive).
func archiveErrorMessageKey(for error: Error) -> String {
    if let viewerError = error as? ViewerError {
        switch viewerError {
        case .fileReadFailed, .helperTimedOut, .helperCrashed, .sandboxAccessDenied:
            return "error.placeUnread"
        case .unsupportedFormat,
             .spoofedOrScriptablePayload,
             .fileTooLarge,
             .pixelLimitExceeded,
             .arithmeticOverflow,
             .symlinkRejected,
             .pathEscapeRejected,
             .decodeFailed,
             .bookmarkInvalidated,
             .settingsCorruptedOrOversized,
             .helperUnavailable:
            return "error.archiveCorrupt"
        }
    }
    return "error.archiveCorrupt"
}

enum OpeningOutcome {
    case opened
    case failed
    /// Another opening, a prompt, Cancel, or the closed window came first. Nothing was changed.
    case givenUp
}

/// Opening folders, searches, and `.zip`/`.cbz` archives (`012`, `017` R1, `027` T012).
/// Until the target has been read, the window keeps its content, folder access, password, Undo step, and history.
extension MacViewerModel {
    static let openingNoticeDelay: Duration = .seconds(1)
    static var openingNoticeClock: PlaceOpeningClock = .live

    var isOpeningArchive: Bool { archiveOpening != nil }

    /// Shown while a place has been opening for more than `openingNoticeDelay`.
    var archiveOpeningNotice: String? {
        guard let archiveOpening, archiveOpening.isNoticeVisible else { return nil }
        return String(format: localized("archive.opening.notice"), archiveOpening.name)
    }

    /// The files of the window must stay where they are until the place is open.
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

    @discardableResult
    func beginPlaceOpening(
        url: URL,
        kind: PlaceOpening.Kind,
        clock: PlaceOpeningClock = MacViewerModel.openingNoticeClock,
        delay: Duration = MacViewerModel.openingNoticeDelay
    ) -> UUID? {
        guard !refuseWhileBatchRuns() else { return nil }
        let tornDownVideoID = closeFilePrompts()
        gallery.arbiter.disarm()
        let opening = PlaceOpening(
            url: url,
            kind: kind,
            startedAt: clock.now(),
            tornDownVideoID: tornDownVideoID
        )
        archiveOpening = opening
        Task { @MainActor [weak self] in
            try? await clock.sleep(delay)
            guard let self, archiveOpening?.id == opening.id else { return }
            archiveOpening?.isNoticeVisible = true
            if let archiveOpeningNotice { gallery.announce(archiveOpeningNotice, .low) }
        }
        return opening.id
    }

    private func beginArchiveOpening(_ url: URL) -> UUID? {
        beginPlaceOpening(url: url, kind: .archive)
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
        let index: ArchiveIndexResult
        do {
            index = try await isolatedDecoderClient.indexArchive(
                url: url,
                generationID: 1,
                maxEntries: ZipArchiveReader.maxAllowedEntries,
                sortMode: settings.naturalSortMode
            )
        } catch {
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
            let key = archiveErrorMessageKey(for: error)
            diagnostic = key == "error.placeUnread" ? .key(key, name: opening.name) : .key(key)
            reopenReturnedLocation()
            if let tornDownVideoID = opening.tornDownVideoID { restoreTornDownVideoIfCurrent(tornDownVideoID) }
            return .failed
        }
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

/// Says that a place is still being opened, with Cancel. It lies over the content and blocks nothing.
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
