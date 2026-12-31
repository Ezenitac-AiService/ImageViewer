import Foundation
import ImageViewerCore
import SwiftUI
import Synchronization

/// A place (folder, archive, or search) that is being read while the window still shows what it showed
/// (`019` T105, `027` T012, T014, spec Edge Case "Opening takes time").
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
    /// Set when `1 s` elapsed while the tab was hidden; spoken when the tab is shown again.
    var isWaitingAnnouncementPending = false
    /// Waiter token in `PlaceReader` so cancelling/replacing ends waiting immediately.
    var waiterID: UInt64?
    /// One-shot hook to wake any suspended `loadFolder` continuation when cancelled or timed out.
    var cancelWait: (@Sendable () -> Void)?

    init(
        id: UUID = UUID(),
        name: String,
        kind: Kind,
        startedAt: ContinuousClock.Instant = .now,
        watch: FileWatch,
        tornDownVideoID: String? = nil,
        isNoticeVisible: Bool = false,
        isWaitingAnnouncementPending: Bool = false,
        waiterID: UInt64? = nil,
        cancelWait: (@Sendable () -> Void)? = nil
    ) {
        self.id = id
        self.name = LogRedactor.sanitize(name)
        self.kind = kind
        self.startedAt = startedAt
        self.watch = watch
        self.tornDownVideoID = tornDownVideoID
        self.isNoticeVisible = isNoticeVisible
        self.isWaitingAnnouncementPending = isWaitingAnnouncementPending
        self.waiterID = waiterID
        self.cancelWait = cancelWait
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

/// Waiting state for a picture, video, or secondary spread page whose decode exceeds `1 s` (`027` T055).
struct DecodeWaitingNotice: Equatable, Sendable {
    let id: UUID
    let name: String
    let isPartner: Bool
    var isNoticeVisible: Bool
}

/// Compatibility alias so existing callers keep compiling until T014 migrates them to `PlaceOpening`.
typealias ArchiveOpening = PlaceOpening

/// Injectable time source for scheduling the delayed opening notice and folder timeout.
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
             .helperUnavailable,
             .unsupportedCodec:
            return "error.archiveCorrupt"
        }
    }
    return "error.archiveCorrupt"
}

enum OpeningOutcome: Sendable {
    case opened
    case failed
    /// Another opening, a prompt, Cancel, or the closed window came first. Nothing was changed.
    case givenUp
}

/// Opening folders, searches, and `.zip`/`.cbz` archives (`012`, `017` R1, `027` T012, T014).
/// Until the target has been read, the window keeps its content, folder access, password, Undo step, and history.
extension MacViewerModel {
    static let openingNoticeDelay: Duration = .seconds(1)
    static let folderTimeoutDelay: Duration = .seconds(30)
    static var openingNoticeClock: PlaceOpeningClock = .live

    var isOpeningArchive: Bool { archiveOpening != nil }

    /// Shown while a place, decode, or refresh has been waiting for more than `openingNoticeDelay`.
    /// Priority (`027` T055): opening > primary decode > partner spread decode > refresh.
    var archiveOpeningNotice: String? {
        if let archiveOpening {
            guard archiveOpening.isNoticeVisible else { return nil }
            let key = archiveOpening.kind == .search ? "tab.waiting" : "archive.opening.notice"
            return String(format: localized(key), archiveOpening.name)
        }
        if let decodeWaiting, decodeWaiting.isNoticeVisible {
            return String(format: localized("tab.waiting"), decodeWaiting.name)
        }
        if let spreadPartnerWaiting, spreadPartnerWaiting.isNoticeVisible {
            return String(format: localized("tab.waiting"), spreadPartnerWaiting.name)
        }
        if let refreshWaitingNotice {
            return refreshWaitingNotice
        }
        return nil
    }

    /// Cancels whichever waiting notice currently holds priority in the overlay (`027` T055).
    func cancelActiveWaitingNotice() {
        if archiveOpening?.isNoticeVisible == true {
            cancelArchiveOpening()
        } else if decodeWaiting?.isNoticeVisible == true || spreadPartnerWaiting?.isNoticeVisible == true {
            cancelDecodeWaiting()
        } else {
            refreshWaitingNotice = nil
        }
    }

    /// Cancels the in-flight picture/video or partner spread decode notice without unselecting the item
    /// or marking the file as failed so choosing it again reads it anew (`027` T055).
    func cancelDecodeWaiting() {
        if decodeWaiting?.isNoticeVisible == true {
            decodeTask?.cancel()
            decodeTask = nil
            endDecodeWaitingNotice(isPartner: false)
            endDecodeWaitingNotice(isPartner: true)
            spreadPartnerDecodeTask?.cancel()
            spreadPartnerDecodeTask = nil
        } else if spreadPartnerWaiting?.isNoticeVisible == true {
            spreadPartnerDecodeTask?.cancel()
            spreadPartnerDecodeTask = nil
            endDecodeWaitingNotice(isPartner: true)
        }
    }

    @discardableResult
    func beginDecodeWaitingNotice(
        name: String,
        isSlideshowAdvance: Bool,
        isPartner: Bool,
        clock: PlaceOpeningClock = MacViewerModel.openingNoticeClock,
        delay: Duration = MacViewerModel.openingNoticeDelay
    ) -> UUID {
        endDecodeWaitingNotice(isPartner: isPartner)
        let notice = DecodeWaitingNotice(
            id: UUID(),
            name: LogRedactor.sanitize(name),
            isPartner: isPartner,
            isNoticeVisible: false
        )
        if isPartner {
            spreadPartnerWaiting = notice
        } else {
            decodeWaiting = notice
        }
        let task = Task { @MainActor [weak self] in
            try? await clock.sleep(delay)
            guard !Task.isCancelled, let self else { return }
            if isPartner {
                guard self.spreadPartnerWaiting?.id == notice.id else { return }
                self.spreadPartnerWaiting?.isNoticeVisible = true
                if !isSlideshowAdvance, !self.isTabHidden,
                   self.archiveOpening == nil,
                   self.decodeWaiting?.isNoticeVisible != true {
                    let text = String(format: self.localized("tab.waiting"), notice.name)
                    self.gallery.announce(text, .low)
                }
            } else {
                guard self.decodeWaiting?.id == notice.id else { return }
                self.decodeWaiting?.isNoticeVisible = true
                if !isSlideshowAdvance, !self.isTabHidden,
                   self.archiveOpening == nil {
                    let text = String(format: self.localized("tab.waiting"), notice.name)
                    self.gallery.announce(text, .low)
                }
            }
        }
        if isPartner {
            spreadPartnerNoticeTask = task
        } else {
            decodeNoticeTask = task
        }
        return notice.id
    }

    func endDecodeWaitingNotice(id: UUID? = nil, isPartner: Bool) {
        if isPartner {
            if let id, spreadPartnerWaiting?.id != id { return }
            spreadPartnerNoticeTask?.cancel()
            spreadPartnerNoticeTask = nil
            spreadPartnerWaiting = nil
        } else {
            if let id, decodeWaiting?.id != id { return }
            decodeNoticeTask?.cancel()
            decodeNoticeTask = nil
            decodeWaiting = nil
        }
    }

    /// The files of the window must stay where they are until the place is open.
    /// During a `.search` opening, file commands end the search and proceed (contract C2).
    func refuseWhileOpeningArchive() -> Bool {
        guard let opening = archiveOpening else { return false }
        if opening.kind == .search {
            gallery.giveUpLooks()
            cancelActiveOpening()
            return false
        }
        diagnostic = .key("archive.opening.wait")
        return true
    }

    /// Cancels any active reader waiter and wakes any suspended continuation without changing shown state.
    func cancelActiveOpening() {
        guard let previous = archiveOpening else { return }
        archiveOpening = nil
        if let waiterID = previous.waiterID {
            context.placeReader.cancel(waiterID: waiterID)
        }
        previous.cancelWait?()
    }

    /// The user opens it. A tab that only comes back takes the way below and keeps its bookmark.
    public func openArchive(url: URL, acquireSecurityScope: Bool = false) {
        context.locations.forgetBookmark(of: url, canonicalPath: ContainerLocation.normalizeCanonicalPath(url.path))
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

    /// Opens a folder asynchronously through `PlaceReader` (`027` T014, FR-007).
    /// Until the reading completes, the window keeps its shown picture, video, slideshow, access,
    /// history, filter, and saved bookmark.
    @discardableResult
    func loadFolder(
        url: URL,
        persistBookmark: Bool = true,
        acquireSecurityScope: Bool = false,
        authorizedParentRoot: URL? = nil,
        landing: BoundaryLandingPosition = .first,
        selectedItemID: String? = nil,
        willLeave: () -> Void = {}
    ) async -> OpeningOutcome {
        guard let id = beginPlaceOpening(url: url, kind: .folder) else { return .failed }
        return await readFolder(
            id,
            url: url,
            persistBookmark: persistBookmark,
            acquireSecurityScope: acquireSecurityScope,
            authorizedParentRoot: authorizedParentRoot,
            landing: landing,
            selectedItemID: selectedItemID,
            willLeave: willLeave
        )
    }

    /// The Cancel button of the notice.
    func cancelArchiveOpening() {
        let tornDownVideoID = archiveOpening?.tornDownVideoID
        cancelActiveOpening()
        reopenReturnedLocation()
        if let tornDownVideoID { restoreTornDownVideoIfCurrent(tornDownVideoID) }
        askForWaitingPassword()
    }

    @discardableResult
    func beginPlaceOpening(
        url: URL,
        kind: PlaceOpening.Kind,
        clock: PlaceOpeningClock = MacViewerModel.openingNoticeClock,
        delay: Duration = MacViewerModel.openingNoticeDelay,
        timeout: Duration = MacViewerModel.folderTimeoutDelay
    ) -> UUID? {
        guard !refuseWhileBatchRuns() else { return nil }
        let tornDownVideoID = closeFilePrompts()
        cancelActiveOpening()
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
            if isTabHidden {
                archiveOpening?.isWaitingAnnouncementPending = true
            } else if let archiveOpeningNotice {
                gallery.announce(archiveOpeningNotice, .low)
            }
        }
        if kind == .folder {
            Task { @MainActor [weak self] in
                try? await clock.sleep(timeout)
                guard let self, let current = archiveOpening, current.id == opening.id else { return }
                cancelActiveOpening()
                diagnostic = .key("missing.noAnswer", name: current.name)
                if let tornDownVideoID = current.tornDownVideoID { restoreTornDownVideoIfCurrent(tornDownVideoID) }
                askForWaitingPassword()
            }
        }
        return opening.id
    }

    private func beginArchiveOpening(_ url: URL) -> UUID? {
        beginPlaceOpening(url: url, kind: .archive)
    }

    @discardableResult
    func readFolder(
        _ id: UUID,
        url: URL,
        persistBookmark: Bool,
        acquireSecurityScope: Bool,
        authorizedParentRoot: URL?,
        landing: BoundaryLandingPosition = .first,
        selectedItemID: String? = nil,
        willLeave: () -> Void = {}
    ) async -> OpeningOutcome {
        defer { askForWaitingPassword() }
        // Beside the old access, which stays when the folder cannot be read (`019` T105).
        let needsAccess = authorizedParentRoot == nil && acquireSecurityScope
        let access = needsAccess ? await context.access.grantAsync(for: url) : nil
        let bookmarkRoot = authorizedParentRoot ?? url
        let readerAccess = context.placeReader.access
        let plainError = Mutex<Error?>(nil)
        let savedError = Mutex<Error?>(nil)
        let store = bookmarkStore
        let placeAccess: PlaceAccess
        do {
            let createSaved: @Sendable (URL) throws -> Data
            if persistBookmark {
                createSaved = { target in
                    do {
                        return try store.createBookmark(for: target)
                    } catch {
                        savedError.withLock { $0 = error }
                        throw error
                    }
                }
            } else {
                createSaved = { _ in Data() }
            }
            placeAccess = try await PlaceAccess.make(
                for: bookmarkRoot,
                savedBookmark: persistBookmark ? nil : Data(),
                createPlain: { target in
                    do {
                        return try readerAccess.plainBookmark(target)
                    } catch {
                        plainError.withLock { $0 = error }
                        throw error
                    }
                },
                createSaved: createSaved
            )
        } catch {
            guard let opening = archiveOpening, opening.id == id else { return .givenUp }
            archiveOpening = nil
            let underlying = plainError.withLock { $0 } ?? savedError.withLock { $0 } ?? error
            diagnostic = Self.folderDiagnostic(for: underlying, name: opening.name)
            if let tornDownVideoID = opening.tornDownVideoID { restoreTornDownVideoIfCurrent(tornDownVideoID) }
            return .failed
        }

        guard archiveOpening?.id == id else { return .givenUp }

        let result: Result<PlaceReading, PlaceReaderError> = await withCheckedContinuation { continuation in
            let resolved = Mutex<Bool>(false)
            let finish: @Sendable (Result<PlaceReading, PlaceReaderError>) -> Void = { outcome in
                let shouldResume = resolved.withLock { done -> Bool in
                    guard !done else { return false }
                    done = true
                    return true
                }
                if shouldResume { continuation.resume(returning: outcome) }
            }
            let waiterID = context.placeReader.listFolder(
                bookmark: placeAccess.forReader,
                url: url,
                recursive: settings.recursiveSubfoldersEnabled,
                sortMode: settings.naturalSortMode,
                readingClass: .chosen,
                accessID: nil
            ) { outcome in
                finish(outcome)
            }
            if archiveOpening?.id == id {
                archiveOpening?.waiterID = waiterID
                archiveOpening?.cancelWait = { finish(.failure(.cancelled)) }
            } else {
                context.placeReader.cancel(waiterID: waiterID)
                finish(.failure(.cancelled))
            }
        }

        guard let opening = archiveOpening, opening.id == id else { return .givenUp }
        archiveOpening = nil

        switch result {
        case .failure(let error):
            guard error != .cancelled else { return .givenUp }
            diagnostic = Self.folderDiagnostic(for: error, name: opening.name)
            if let tornDownVideoID = opening.tornDownVideoID { restoreTornDownVideoIfCurrent(tornDownVideoID) }
            return .failed
        case .success(let reading):
            willLeave()
            applyFolderReading(
                reading,
                requestedURL: url,
                persistBookmark: persistBookmark,
                placeAccess: placeAccess,
                authorizedParentRoot: authorizedParentRoot,
                access: access,
                landing: landing,
                selectedItemID: selectedItemID
            )
            return .opened
        }
    }

    private func applyFolderReading(
        _ reading: PlaceReading,
        requestedURL: URL,
        persistBookmark: Bool,
        placeAccess: PlaceAccess,
        authorizedParentRoot: URL?,
        access: FolderAccessGrant?,
        landing: BoundaryLandingPosition,
        selectedItemID: String?
    ) {
        stopSlideshow()
        videoController.teardown()
        decodeTask?.cancel()
        clearSpreadPartner()

        let savedBookmark = placeAccess.saved
        let canonicalURL = reading.url
        if authorizedParentRoot == nil {
            replaceAccess(with: access)
            if let savedBookmark, !savedBookmark.isEmpty {
                access?.setPlaceAccess(placeAccess)
            }
            context.locations.forgetBookmark(of: requestedURL, canonicalPath: canonicalURL.path)
        }
        if let savedBookmark, !savedBookmark.isEmpty {
            activePlaceAccess = placeAccess
        } else if activePlaceAccess == nil {
            activePlaceAccess = placeAccess
        }
        authorizedParentRootURL = authorizedParentRoot ?? requestedURL
        gallery.pendingRestore = nil
        gallery.pendingPush = nil
        forgetDetails()

        var bookmarkState: BookmarkState = .none
        if persistBookmark, let savedBookmark, !savedBookmark.isEmpty {
            settings.lastFolderBookmarkData = savedBookmark
            try? context.settings.save()
            bookmarkState = .active
        }

        browserSelectedID = nil
        browserSelection.clear()
        scanCoordinator.applyReading(
            folder: requestedURL,
            cards: reading.cards,
            entries: reading.entries,
            sortMode: settings.naturalSortMode,
            previewStyle: settings.folderPreviewStyle
        )
        let builtEntries = reading.entries.compactMap { item -> ImageEntry? in
            let mediaKind: MediaKind
            switch item.kind {
            case .image: mediaKind = .image
            case .video: mediaKind = .video
            case .folder, .archive, .unsupported: return nil
            }
            return ImageEntry(
                id: item.id,
                url: requestedURL.appendingPathComponent(item.id, isDirectory: false),
                detectedFormat: nil,
                fileSizeBytes: item.fileSize,
                mediaKind: mediaKind
            )
        }
        let entries = sortedForBrowser(builtEntries)
        session = ViewerSession(
            accessMode: .folder(rootURL: requestedURL, bookmarkState: bookmarkState),
            entries: entries,
            currentIndex: landingIndex(in: entries, landing: landing, selectedItemID: selectedItemID),
            slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
            localePreference: settings.locale,
            isSidebarVisible: session.isSidebarVisible
        )
        leavePlace()
        mountedVolumes.refresh()
        shownPlace = ShownPlace(url: canonicalURL, root: reading.root, isWritable: reading.isWritable)
        thumbnailCoordinator.resetForNewSession()
        startCaptureDateLoadingIfNeeded()
        clearActiveArchivePassword()
        setUndoableAction(nil)
        if let first = session.currentEntry {
            scheduleDecode(url: first.url, isSlideshowAdvance: false)
        } else {
            showNoPicture()
            diagnostic = nil  // an image does this once it is decoded (`019` T130)
        }
    }

    private static func folderDiagnostic(for error: Error, name: String) -> LocalizedMessage {
        if let readerError = error as? PlaceReaderError {
            switch readerError {
            case .notReachable:
                return .key("missing.noAnswer", name: name)
            case .readingFailed(let diskError):
                switch diskError {
                case .accessDenied:
                    return .error(.sandboxAccessDenied)
                case .notFound:
                    return .key("missing.notFound", name: name)
                case .bookmarkUnresolvable, .pathEscapeRejected, .symlinkRejected,
                     .unsupportedFormat, .readFailed, .invalidReply, .serviceUnavailable:
                    return .key("error.placeUnread", name: name)
                }
            case .cancelled:
                return .key("error.placeUnread", name: name)
            }
        }
        if let viewerError = error as? ViewerError, viewerError == .sandboxAccessDenied {
            return .error(.sandboxAccessDenied)
        }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            if nsError.code == NSFileNoSuchFileError || nsError.code == NSFileReadNoSuchFileError {
                return .key("missing.notFound", name: name)
            }
            if nsError.code == NSFileReadNoPermissionError {
                return .error(.sandboxAccessDenied)
            }
        }
        return .key("error.placeUnread", name: name)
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
        // Ask the reader boundary for the canonical path without blocking archive indexing on failure
        // (corrupt or symlink archives must still report `error.archiveCorrupt`).
        // Always pass the original `url` to `indexArchive` so symlink rejection still triggers.
        let readerAccess = context.placeReader.access
        let bookmarkRoot = authorizedRoot ?? url
        let store = bookmarkStore
        let (archivePlaceAccess, canonicalInfo): (PlaceAccess?, (canonicalPath: String, canonicalRoot: String)?) =
            await withCheckedContinuation { continuation in
                PlaceAccess.runBookmarkWork {
                    guard let plain = try? readerAccess.plainBookmark(bookmarkRoot) else {
                        continuation.resume(returning: (nil, nil))
                        return
                    }
                    let saved = try? store.createBookmark(for: bookmarkRoot)
                    let built = PlaceAccess(forReader: plain, saved: saved)
                    readerAccess.itemKind(plain, url.path) { result in
                        switch result {
                        case .success(let info):
                            continuation.resume(returning: (built, (info.canonicalPath, info.canonicalRoot)))
                        case .failure:
                            continuation.resume(returning: (built, nil))
                        }
                    }
                }
            }
        guard archiveOpening?.id == id else { return .givenUp }
        let replacesAccess: Bool
        if let authorizedRoot {
            let parentPath = canonicalInfo.map {
                ContainerLocation.normalizeCanonicalPath(URL(fileURLWithPath: $0.canonicalPath, isDirectory: false).deletingLastPathComponent().path)
            } ?? ContainerLocation.normalizeCanonicalPath(url.deletingLastPathComponent().path)
            let rootPath = canonicalInfo.map { ContainerLocation.normalizeCanonicalPath($0.canonicalRoot) }
                ?? ContainerLocation.normalizeCanonicalPath(authorizedRoot.path)
            replacesAccess = !ContainerLocation.isCanonicalPath(parentPath, insideCanonicalRoot: rootPath)
        } else {
            replacesAccess = true
        }
        let access = replacesAccess && acquireSecurityScope ? await context.access.grantAsync(for: url) : nil
        guard archiveOpening?.id == id else { return .givenUp }
        let index: ArchiveIndexResult
        do {
            index = try await archiveDecoderClient.indexArchive(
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
        if replacesAccess {
            access?.setPlaceAccess(archivePlaceAccess)
            activePlaceAccess = archivePlaceAccess
        } else if activePlaceAccess == nil {
            activePlaceAccess = archivePlaceAccess
        }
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
