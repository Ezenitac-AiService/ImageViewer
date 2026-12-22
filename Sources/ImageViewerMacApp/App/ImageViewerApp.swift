import AppKit
import Combine
import CoreGraphics
import Foundation
import ImageIO
import ImageViewerCore
import SwiftUI
import UniformTypeIdentifiers

/// Main actor view model coordinating viewer session, settings, bookmarks,
/// cancellable background decoding, EXIF orientation, rotation, drag-and-drop,
/// Info HUD, sidebar, and live slideshow transitions (`008-core-viewer-ux`).
@MainActor
public final class MacViewerModel: ObservableObject {
    @Published public var session: ViewerSession
    @Published public var settings: AppSettings
    @Published public var currentImage: CGImage?
    @Published public var currentSurface: IsolatedDecodedFrame?
    @Published public var currentInfo: ImageInfoSnapshot?
    @Published public var diagnosticMessage: String?
    @Published public var isFullscreen: Bool = false
    @Published public var isTopHovering: Bool = false
    @Published public var isBottomHovering: Bool = false
    @Published public var isDropTargeted: Bool = false
    @Published public var viewMode: BrowserViewMode = .singleImage
    @Published public var authorizedParentRootURL: URL?
    @Published public var trashConfirmation: TrashConfirmationState? {
        didSet { if trashConfirmation != nil { noteNonBoundaryInput() } }
    }
    @Published public var lastUndoableAction: UndoableActionRecord?
    /// `018` hold-to-zoom: the transform to restore exactly on release (contract C1).
    @Published public internal(set) var holdRestoreTransform: ViewTransform?
    /// `018` live right-drag hint (contract C2).
    @Published public var gestureHint: DragDirection?
    /// Goes up when a file action may have changed folders or archives; the sidebar tree then lists
    /// its loaded folders again (`018` T113).
    @Published var folderTreeRevision = 0
    /// `018` US4 browser multi-selection (contract C6).
    /// Any change closes Show Info and cancels its folder-size task (contract C9, T074).
    @Published public var browserSelection = BrowserSelection() {
        didSet { if browserSelection != oldValue { closeSelectionInfo() } }
    }
    /// `018` batch runner shared by batch actions and New Folder from Selection (FR-015a).
    public let batchRunner = BatchOperationRunner()
    /// `018` New Folder from Selection prompt (contract C8).
    @Published public var newFolderPrompt: NewFolderPromptState?
    /// `018` batch Trash confirmation (contract C7).
    @Published public var batchTrashConfirmation: BatchTrashConfirmation?
    /// `018` Show Info popover target (contract C9).
    @Published public var selectionInfo: SelectionInfoSummary?
    /// The card the Show Info popover points at.
    @Published public var selectionInfoAnchorID: String?
    var selectionInfoTask: Task<Void, Never>?
    /// Debounced persistence of lock values that follow the user's zoom/rotation (Q4: A).
    var lockPersistTask: Task<Void, Never>?
    /// The saved locked zoom was out of range; the first image it applies to posts a notice (T076).
    var hasPendingZoomClampNotice = false
    public var lastTrashedRecord: LastTrashedRecord? {
        get {
            guard case .trash(let entry, let idx, let orig, let trashed, let single) = lastUndoableAction else {
                return nil
            }
            return LastTrashedRecord(
                entry: entry,
                originalIndex: idx,
                originalURL: orig,
                trashedURL: trashed,
                isSingleFileMode: single
            )
        }
        set {
            if let r = newValue {
                setUndoableAction(.trash(
                    entry: r.entry,
                    originalIndex: r.originalIndex,
                    originalURL: r.originalURL,
                    trashedURL: r.trashedURL,
                    isSingleFileMode: r.isSingleFileMode
                ))
            } else {
                setUndoableAction(nil)
            }
        }
    }
    @Published var renameTarget: ImageEntry?
    @Published public var isRenamePresented: Bool = false {
        didSet { if isRenamePresented { noteNonBoundaryInput() } }
    }
    @Published public var renameBaseNameInput: String = ""
    @Published public var renameError: String?
    @Published public var entryTags: [String: Set<FinderColorTag>] = [:]
    @Published public var tagFilter: TagFilterState = TagFilterState() {
        didSet { if tagFilter != oldValue { browserSelection.clear() } }
    }
    /// `⌘F` bar state (`017`, FR-008): text and kind join `tagFilter` in one `BrowserFilter`.
    @Published public var filterText: String = "" {
        didSet { if filterText != oldValue { browserSelection.clear() } }
    }
    @Published public var filterKind: MediaKindFilter = .all {
        didSet { if filterKind != oldValue { browserSelection.clear() } }
    }
    @Published public var isFilterBarVisible: Bool = false
    @Published public var sidebarMode: SidebarMode = .folders
    /// Folded filenames by entry id, so filtering never re-folds every name per keystroke (R6).
    var foldedNameCache: [String: String] = [:]

    public var browserFilter: BrowserFilter {
        BrowserFilter(text: filterText, tags: tagFilter, kind: filterKind)
    }

    /// The single navigation set (Q7): browser, strip, `[Files]`, and `←`/`→` all use it.
    public var filteredEntries: [(index: Int, entry: ImageEntry)] {
        let filter = browserFilter
        guard filter.isActive else { return session.entries.enumerated().map { ($0.offset, $0.element) } }
        return session.entries.enumerated().compactMap { idx, entry in
            let key: String
            if let cached = foldedNameCache[entry.id] {
                key = cached
            } else {
                key = BrowserItem.foldedSearchKey(URL(fileURLWithPath: entry.id).lastPathComponent)
                foldedNameCache[entry.id] = key
            }
            let matches = filter.matchesMedia(searchKey: key, isVideo: entry.mediaKind == .video, tags: entryTags[entry.id] ?? [])
            return matches ? (idx, entry) : nil
        }
    }
    private var undoMoveDestinationScopeURL: URL?
    /// The recursive mode the list still shows after the setting changed during a file operation.
    var deferredRecursiveListing: Bool?
    @Published public var pendingEncryptedArchiveURL: URL?
    @Published public var archivePasswordError: String?
    @Published public var archivePasswordInput: String = ""
    var activeArchivePassword: Data?
    private var isTrashInFlight: Bool = false
    public var isTrashConfirmationPresented: Bool { trashConfirmation != nil || batchTrashConfirmation != nil }
    public var isArchivePasswordPresented: Bool { pendingEncryptedArchiveURL != nil }
    public var isArchiveSession: Bool {
        if case .archive = session.accessMode { return true }
        return false
    }
    public let thumbnailCoordinator = ThumbnailCoordinator()
    public let videoController = VideoPlayerController()
    /// `017` container / history / boundary state (`GalleryNavigationModel.swift`).
    public let gallery: GalleryNavigationModel
    /// `017` browser background fill (counts, collages, archive covers, durations).
    public let scanCoordinator: ContainerScanCoordinator
    /// Keyboard (`↑`/`↓`) selection in the browser; `nil` follows the current entry.
    @Published public var browserSelectedID: String?
    /// Number of single re-sorts after EXIF loading (Q22; observable in tests).
    @Published public internal(set) var captureDateResortCount = 0
    /// Width of the browser content area, reported by `ThumbnailBrowserView`.
    public var browserContentWidth: CGFloat = 0
    /// Size of the single-image canvas, reported by `MainViewerView` (keyboard pan clamping).
    public var canvasViewportSize: CGSize = .zero
    /// Set by text fields (`⌘F` bar) so `ShortcutGate` suppresses navigation keys.
    @Published public var isTextInputFocused: Bool = false {
        didSet { if isTextInputFocused { noteNonBoundaryInput() } }
    }
    @Published public var transitionTrigger: Int = 0
    @Published public var activeTransitionEffect: SlideshowTransitionEffect = .none

    let settingsStore: SettingsPersisting
    let bookmarkStore: FolderBookmarkStoring
    private let enumerator: DirectoryEnumerating
    private let decoder: ImageDecoding
    let filePanel: FilePanelPresenting?
    private let generationCoordinator = GenerationCoordinator()
    let isolatedDecoderClient: IsolatedDecoderClient
    let trashOperator: TrashFileOperator
    let fileOrganizer: FileOrganizing
    let finderTagOperator: FinderTagging
    let clipboardPresenter: ClipboardAndFinderPresenting
    private let animationPlayer = AnimationPlayer()
    var decodeTask: Task<Void, Never>?
    private var slideshowTask: Task<Void, Never>?
    public private(set) var activeSecurityScopedURL: URL?
    private var lastRandomTransition: SlideshowTransitionEffect?
    private var galleryChangeForwarder: AnyCancellable?
    private var batchStateForwarder: AnyCancellable?
    private var transitionSeed: UInt64 = 1

    public init(
        settingsStore: SettingsPersisting = SettingsStore(fileURL: SettingsStore.defaultContainerURL()),
        bookmarkStore: FolderBookmarkStoring = MacBookmarkStore(),
        enumerator: DirectoryEnumerating = DirectoryEnumerator(),
        decoder: ImageDecoding = ImageIODecoder(),
        filePanel: FilePanelPresenting? = nil,
        isolatedDecoderClient: IsolatedDecoderClient = IsolatedDecoderClient(),
        trashOperator: TrashFileOperator = SystemTrashFileOperator(),
        fileOrganizer: FileOrganizing = SystemFileOrganizer(),
        finderTagOperator: FinderTagging = SystemFinderTagOperator(),
        clipboardPresenter: ClipboardAndFinderPresenting? = nil,
        archiveQualifier: ArchiveQualifying? = nil
    ) {
        self.gallery = GalleryNavigationModel(
            qualifier: archiveQualifier ?? XPCArchiveQualifier(client: isolatedDecoderClient)
        )
        self.scanCoordinator = ContainerScanCoordinator(client: isolatedDecoderClient)
        self.settingsStore = settingsStore
        self.bookmarkStore = bookmarkStore
        self.enumerator = enumerator
        self.decoder = decoder
        self.filePanel = filePanel
        self.isolatedDecoderClient = isolatedDecoderClient
        self.trashOperator = trashOperator
        self.fileOrganizer = fileOrganizer
        self.finderTagOperator = finderTagOperator
        self.clipboardPresenter = clipboardPresenter ?? SystemClipboardAndFinderPresenter()
        let loadResult = settingsStore.load()
        self.settings = loadResult.settings
        self.hasPendingZoomClampNotice = loadResult.didClampLockedZoom
        self.session = ViewerSession(
            accessMode: .folder(rootURL: URL(fileURLWithPath: "/"), bookmarkState: .none),
            slideshowIntervalSeconds: loadResult.settings.slideshowIntervalSeconds,
            localePreference: loadResult.settings.locale
        )
        if let err = loadResult.recoveredFromError {
            self.diagnosticMessage = LocalizedStrings.message(for: err, locale: loadResult.settings.locale)
        }
        // Menus and overlays read `batchRunner.isRunning` through this model (FR-015b, FR-019).
        batchStateForwarder = batchRunner.$state
            .map(\.isRunning)
            .removeDuplicates()
            .sink { [weak self] _ in self?.objectWillChange.send() }
        // Menu enablement (Back/Forward) observes the viewer model only.
        galleryChangeForwarder = gallery.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    public static func filterLaunchArguments(_ args: [String]) -> [String] {
        args.filter { !$0.hasPrefix("-psn_") }
    }

    public func openSelectedURL(_ url: URL, acquireSecurityScope: Bool = true) {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            openFolder(url: url, persistBookmark: true, acquireSecurityScope: acquireSecurityScope)
        } else if DirectoryEnumerator.archiveExtensions.contains(url.pathExtension.lowercased()) {
            openArchive(url: url, acquireSecurityScope: acquireSecurityScope)
        } else if DirectoryEnumerator.videoExtensions.contains(url.pathExtension.lowercased()) {
            openSingleVideo(url: url, acquireSecurityScope: acquireSecurityScope)
        } else {
            openSingleFile(url: url, acquireSecurityScope: acquireSecurityScope)
        }
    }

    /// Containers never change under a running batch (`018` T071).
    func refuseWhileBatchRuns() -> Bool {
        guard batchRunner.isRunning else { return false }
        diagnosticMessage = localized("batch.busy")
        return true
    }

    public func openSingleVideo(url: URL, acquireSecurityScope: Bool = false) {
        guard !refuseWhileBatchRuns() else { return }
        stopSlideshow()
        videoController.teardown()
        releaseActiveSecurityScope()
        if acquireSecurityScope, url.startAccessingSecurityScopedResource() {
            activeSecurityScopedURL = url
        }
        session = ViewerSession(
            accessMode: .singleFile(url: url),
            entries: [ImageEntry(id: url.lastPathComponent, url: url, detectedFormat: nil, fileSizeBytes: 0, mediaKind: .video)],
            currentIndex: 0,
            slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
            localePreference: settings.locale,
            isSidebarVisible: session.isSidebarVisible
        )
        thumbnailCoordinator.resetForNewSession()
        scanCoordinator.reset()
        browserSelectedID = nil
        browserSelection.clear()
        clearActiveArchivePassword()
        currentImage = nil
        currentSurface = nil
        currentInfo = nil
        if !videoController.load(
            url: url,
            autoplay: settings.videoAutoplayEnabled,
            muted: settings.videoMutedByDefault,
            loop: settings.videoLoopEnabled
        ) {
            diagnosticMessage = localized("error.videoUnsupported")
        } else {
            diagnosticMessage = nil
        }
    }

    public func toggleSpaceAction() {
        guard !isTrashConfirmationPresented, !isRenamePresented else { return }
        if session.currentEntry?.mediaKind == .video {
            videoController.togglePlayPause()
        } else {
            toggleSlideshow()
        }
    }

    public func openSingleFile(url: URL, acquireSecurityScope: Bool = false) {
        guard !refuseWhileBatchRuns() else { return }
        stopSlideshow()
        videoController.teardown()
        releaseActiveSecurityScope()
        if acquireSecurityScope, url.startAccessingSecurityScopedResource() {
            activeSecurityScopedURL = url
        }
        session = ViewerSession(
            accessMode: .singleFile(url: url),
            entries: [ImageEntry(id: url.lastPathComponent, url: url, detectedFormat: nil, fileSizeBytes: 0)],
            currentIndex: 0,
            slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
            localePreference: settings.locale,
            isSidebarVisible: session.isSidebarVisible
        )
        thumbnailCoordinator.resetForNewSession()
        scanCoordinator.reset()
        browserSelectedID = nil
        browserSelection.clear()
        clearActiveArchivePassword()
        lastTrashedRecord = nil
        trashConfirmation = nil
        scheduleDecode(url: url, isSlideshowAdvance: false)
    }

    public func openFolder(
        url: URL,
        persistBookmark: Bool = true,
        acquireSecurityScope: Bool = false,
        authorizedParentRoot: URL? = nil,
        landing: BoundaryLandingPosition = .first,
        selectedItemID: String? = nil
    ) {
        guard !refuseWhileBatchRuns() else { return }
        stopSlideshow()
        gallery.arbiter.disarm()
        videoController.teardown()
        if authorizedParentRoot == nil {
            releaseActiveSecurityScope()
            if acquireSecurityScope, url.startAccessingSecurityScopedResource() {
                activeSecurityScopedURL = url
            }
            authorizedParentRootURL = url
        } else {
            authorizedParentRootURL = authorizedParentRoot
        }
        do {
            var entries: [ImageEntry]
            if let dirEnum = enumerator as? DirectoryEnumerator {
                entries = try dirEnum.enumerateImages(
                    in: url,
                    sortMode: settings.naturalSortMode,
                    recursive: settings.recursiveSubfoldersEnabled
                )
            } else {
                entries = try enumerator.enumerateImages(in: url)
            }
            var bookmarkState: BookmarkState = .none
            if persistBookmark, let bookmark = try? bookmarkStore.createBookmark(for: url) {
                settings.lastFolderBookmarkData = bookmark
                try? settingsStore.save(settings)
                bookmarkState = .active
            }
            browserSelectedID = nil
            browserSelection.clear()
            scanCoordinator.scan(folder: url, sortMode: settings.naturalSortMode, previewStyle: settings.folderPreviewStyle)
            entries = sortedForBrowser(entries)  // FR-002 Sort, before choosing the landing entry
            session = ViewerSession(
                accessMode: .folder(rootURL: url, bookmarkState: bookmarkState),
                entries: entries,
                currentIndex: landingIndex(in: entries, landing: landing, selectedItemID: selectedItemID),
                slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
                localePreference: settings.locale,
                isSidebarVisible: session.isSidebarVisible
            )
            thumbnailCoordinator.resetForNewSession()
            startCaptureDateLoadingIfNeeded()
            clearActiveArchivePassword()
            lastTrashedRecord = nil
            trashConfirmation = nil
            if let first = session.currentEntry {
                scheduleDecode(url: first.url, isSlideshowAdvance: false)
            } else {
                currentImage = nil
                currentInfo = nil
            }
        } catch {
            diagnosticMessage = LocalizedStrings.message(for: .sandboxAccessDenied, locale: settings.locale)
        }
    }

    /// Handles dropped URLs strictly: local `isFileURL` only, capped at 64 items,
    /// opening the first existing valid item (`FR-003`, `T037`).
    public func handleDroppedURLs(_ urls: [URL]) -> Bool {
        for candidate in urls.prefix(64) {
            guard candidate.isFileURL else { continue }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir) else {
                continue
            }
            if isDir.boolValue {
                openFolder(url: candidate, persistBookmark: true, acquireSecurityScope: true)
            } else if DirectoryEnumerator.archiveExtensions.contains(candidate.pathExtension.lowercased()) {
                openArchive(url: candidate, acquireSecurityScope: true)
            } else if DirectoryEnumerator.videoExtensions.contains(candidate.pathExtension.lowercased()) {
                openSingleVideo(url: candidate, acquireSecurityScope: true)
            } else {
                openSingleFile(url: candidate, acquireSecurityScope: true)
            }
            return true
        }
        diagnosticMessage = LocalizedStrings.message(for: .unsupportedFormat, locale: settings.locale)
        return false
    }

    public func grantParentFolderFromPanel() {
        let suggested: URL?
        if case .singleFile(let fileURL) = session.accessMode {
            suggested = fileURL.deletingLastPathComponent()
        } else {
            suggested = nil
        }
        guard let folderURL = filePanel?.chooseParentFolder(suggestedURL: suggested) else { return }
        openFolder(url: folderURL, persistBookmark: true, acquireSecurityScope: true)
    }

    public func nextImage(isSlideshowAdvance: Bool = false) {
        guard !isTrashConfirmationPresented else { return }
        guard session.nextImage(), let entry = session.currentEntry else { return }
        scheduleDecode(url: entry.url, isSlideshowAdvance: isSlideshowAdvance)
    }

    public func previousImage() {
        guard !isTrashConfirmationPresented else { return }
        guard session.previousImage(), let entry = session.currentEntry else { return }
        scheduleDecode(url: entry.url, isSlideshowAdvance: false)
    }

    public func selectEntry(at index: Int) {
        guard !isTrashConfirmationPresented else { return }
        guard session.selectIndex(index), let entry = session.currentEntry else { return }
        scheduleDecode(url: entry.url, isSlideshowAdvance: false)
    }

    public func zoomBy(factor: Double) {
        guard factor.isFinite, factor > 0 else { return }
        session.setZoom(session.zoomScale * factor)
        refreshInfoZoom()
        recordUserTransformForLocks()
    }

    public func panBy(delta: CGPoint) {
        guard delta.x.isFinite, delta.y.isFinite else { return }
        session.setPan(CGPoint(x: session.panOffset.x + delta.x, y: session.panOffset.y + delta.y))
    }

    public func fitToWindow() {
        session.fitToWindow()
        refreshInfoZoom()
        recordUserTransformForLocks()
    }

    public func actualSize() {
        session.actualSize()
        refreshInfoZoom()
        recordUserTransformForLocks()
    }

    public func rotateClockwise() {
        guard !isTrashConfirmationPresented else { return }
        session.rotateClockwise()
        recordUserTransformForLocks()
    }

    public func rotateCounterClockwise() {
        guard !isTrashConfirmationPresented else { return }
        session.rotateCounterClockwise()
        recordUserTransformForLocks()
    }

    public func toggleInfoHUD() {
        session.isInfoHUDVisible.toggle()
    }

    public func toggleSidebar() {
        session.isSidebarVisible.toggle()
    }

    public func cycleThumbnailStripMode() {
        guard !isTrashConfirmationPresented, !isArchivePasswordPresented else { return }
        let next = settings.thumbnailStripMode.nextMode()
        updateSettings(
            maxPixelMegapixels: settings.maxPixelMegapixels,
            slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
            locale: settings.locale,
            thumbnailStripMode: next
        )
    }

    public func toggleBrowserMode() {
        guard !isTrashConfirmationPresented, !isArchivePasswordPresented else { return }
        viewMode = (viewMode == .singleImage) ? .browser : .singleImage
    }

    public func toggleHDRDisplay() {
        updateSettings(
            maxPixelMegapixels: settings.maxPixelMegapixels,
            slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
            locale: settings.locale,
            hdrDisplayEnabled: !settings.hdrDisplayEnabled
        )
    }

    public func openEntryFromBrowser(at index: Int) {
        guard !isTrashConfirmationPresented, !isArchivePasswordPresented else { return }
        guard session.selectIndex(index), let entry = session.currentEntry else { return }
        viewMode = .singleImage
        scheduleDecode(url: entry.url, isSlideshowAdvance: false)
    }

    public func navigateSiblingFolder(direction: FolderNavigationDirection) {
        guard !isTrashConfirmationPresented, !isArchivePasswordPresented else { return }
        guard case .folder(let currentRoot, _) = session.accessMode,
              let authRoot = authorizedParentRootURL,
              let target = SiblingFolderNavigator.adjacentImageFolder(
                  from: currentRoot,
                  insideAuthorizedRoot: authRoot,
                  direction: direction,
                  sortMode: settings.naturalSortMode
              ) else {
            diagnosticMessage = localized("error.folderJumpNeedsParent")
            return
        }
        openFolder(url: target, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: authRoot)
    }

    public func clearActiveArchivePassword() {
        if var pw = activeArchivePassword {
            for i in pw.indices { pw[i] = 0 }
        }
        activeArchivePassword = nil
        archivePasswordInput = ""
        thumbnailCoordinator.activeArchivePasswordData = nil
        pendingEncryptedArchiveURL = nil
        archivePasswordError = nil
    }

    public func openArchive(url: URL, acquireSecurityScope: Bool = false) {
        Task { @MainActor [weak self] in
            await self?.loadArchive(url: url, acquireSecurityScope: acquireSecurityScope, authorizedRoot: nil)
        }
    }

    /// Indexes an archive inside `DecoderService.xpc` and shows it as a read-only container.
    /// Inside the authorized root the root's security-scope lease is kept (R1, contract C2);
    /// a directly opened archive releases it and runs without folder consent (Q25).
    public func loadArchive(
        url: URL,
        acquireSecurityScope: Bool,
        authorizedRoot: URL?,
        landing: BoundaryLandingPosition = .first,
        selectedItemID: String? = nil
    ) async {
        guard !refuseWhileBatchRuns() else { return }
        stopSlideshow()
        videoController.teardown()
        gallery.arbiter.disarm()
        if SecurityScopePolicy.shouldReleaseScope(openingArchive: url, authorizedRoot: authorizedRoot) {
            releaseActiveSecurityScope()
            authorizedParentRootURL = nil
            if acquireSecurityScope, url.startAccessingSecurityScopedResource() {
                activeSecurityScopedURL = url
            }
        }
        clearActiveArchivePassword()
        let sortMode = settings.naturalSortMode
        do {
            let index = try await isolatedDecoderClient.indexArchive(
                url: url,
                generationID: 1,
                maxEntries: ZipArchiveReader.maxAllowedEntries,
                sortMode: sortMode
            )
            let entries = index.entries.map { desc in
                ImageEntry(
                    id: desc.id,
                    url: url,
                    detectedFormat: nil,
                    fileSizeBytes: Int64(min(desc.uncompressedSize, UInt64(Int64.max))),
                    archiveDescriptor: desc
                )
            }
            session = ViewerSession(
                accessMode: .archive(archiveURL: url, entryCount: entries.count),
                entries: entries,
                currentIndex: landingIndex(in: entries, landing: landing, selectedItemID: selectedItemID),
                slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
                localePreference: settings.locale,
                isSidebarVisible: session.isSidebarVisible
            )
            thumbnailCoordinator.resetForNewSession()
            scanCoordinator.reset()
            browserSelectedID = nil
            browserSelection.clear()
            lastTrashedRecord = nil
            trashConfirmation = nil
            diagnosticMessage = nil

            if index.hasEncryptedEntries {
                pendingEncryptedArchiveURL = url
                archivePasswordError = nil
            } else if let current = session.currentEntry {
                scheduleDecode(url: current.url, isSlideshowAdvance: false)
            }
        } catch {
            diagnosticMessage = localized("error.archiveCorrupt")
        }
    }

    public func submitArchivePassword(_ password: String) {
        let data = Data(password.utf8.prefix(ZipArchiveReader.maxPasswordBytes))
        activeArchivePassword = data
        thumbnailCoordinator.activeArchivePasswordData = data
        pendingEncryptedArchiveURL = nil
        archivePasswordError = nil
        commitPendingArchiveHistory()
        if let first = session.currentEntry {
            scheduleDecode(url: first.url, isSlideshowAdvance: false)
        }
    }

    public func cancelArchivePasswordPrompt() {
        guard gallery.pendingRestore != nil else {
            clearActiveArchivePassword()
            return
        }
        Task { @MainActor [weak self] in
            await self?.cancelArchivePasswordAndRestore()
        }
    }

    public func requestMoveToTrash() {
        guard !isBrowserInputBlocked, !isTrashInFlight else { return }
        // In-archive entries are strictly read-only (`012-archive-viewer`, `FR-007`, `Z3`).
        if isArchiveSession {
            diagnosticMessage = localized("error.archiveReadOnly")
            return
        }
        guard let entry = session.currentEntry else { return }
        // Stop slideshow immediately to prevent background index changes (`E1`).
        stopSlideshow()
        videoController.teardown()
        let captured = TrashConfirmationState(
            entryID: entry.id,
            url: entry.url,
            focusedButton: .cancel,
            rememberChoice: false
        )
        if settings.confirmBeforeTrash {
            trashConfirmation = captured
        } else {
            executeMoveToTrash(target: captured, persistRememberChoice: false)
        }
    }

    public func toggleTrashFocusedButton() {
        guard var state = trashConfirmation else { return }
        state.focusedButton = state.focusedButton.toggled()
        trashConfirmation = state
    }

    public func setTrashRememberChoice(_ remember: Bool) {
        guard var state = trashConfirmation else { return }
        state.rememberChoice = remember
        trashConfirmation = state
    }

    public func cancelTrashConfirmation() {
        // Never persist suppression when the user clicks Cancel (`FR-002`).
        trashConfirmation = nil
    }

    public func activateFocusedTrashAction() {
        guard let state = trashConfirmation else { return }
        if state.focusedButton == .moveToTrash {
            confirmMoveToTrash()
        } else {
            cancelTrashConfirmation()
        }
    }

    public func confirmMoveToTrash() {
        guard let state = trashConfirmation, !isTrashInFlight else { return }
        let persistSuppress = state.rememberChoice
        trashConfirmation = nil
        executeMoveToTrash(target: state, persistRememberChoice: persistSuppress)
    }

    public func undoLastTrash() {
        undoLastAction()
    }

    public func undoLastAction() {
        guard !isBrowserInputBlocked, let action = lastUndoableAction else { return }
        switch action {
        case .trash(_, _, _, _, let isSingleFileMode):
            if isSingleFileMode {
                diagnosticMessage = localized("error.trashUndoFinder")
                return
            }
            do {
                try restoreUndoRecord(action)
                setUndoableAction(nil)
                diagnosticMessage = nil
            } catch let err as TrashDeletionError {
                diagnosticMessage = localizedTrashError(err)
            } catch {
                diagnosticMessage = localized("error.trashUndoFinder")
            }

        case .rename, .move:
            do {
                try restoreUndoRecord(action)
                setUndoableAction(nil)
                diagnosticMessage = nil
            } catch let err as FileOrganizationError {
                diagnosticMessage = localizedOrganizeError(err)
            } catch {
                diagnosticMessage = localized("error.organizeFailed")
            }

        case .batch, .groupIntoFolder, .containerTrash, .containerMove:
            undoMultiItemRecord(action)
        }
    }

    /// Partial Undo (`018` follow-up Q3: A): restores every restorable item, never overwrites,
    /// never re-trashes, reports the failed count and the first three names, and clears the slot.
    /// The files are restored off the main actor and the session changes once (T081, FR-015b).
    private func undoMultiItemRecord(_ action: UndoableActionRecord) {
        let records: [UndoableActionRecord]
        var groupFolder: URL?
        if case .groupIntoFolder(let folderURL, let moves) = action {
            groupFolder = folderURL
            records = moves.reversed().map {
                .move(entry: $0.entry, originalIndex: $0.originalIndex, originalURL: $0.originalURL, movedURL: $0.movedURL)
            }
        } else {
            records = action.undoReplayOrder
        }
        guard batchRunner.begin(.undo, total: records.count) else { return }
        decodeTask?.cancel()
        Task { await performMultiItemUndo(action, records: records, groupFolder: groupFolder) }
    }

    private func performMultiItemUndo(_ action: UndoableActionRecord, records: [UndoableActionRecord], groupFolder: URL?) async {
        let trash = trashOperator
        let organizer = fileOrganizer
        let results = await batchRunner.performAll(records, prepare: { _ in }, perform: { _, record, _ in
            try Self.restoreFile(of: record, trash: trash, organizer: organizer)
        })
        if let groupFolder {
            // Only an empty folder goes to the Trash; a non-empty one stays (Constitution VII).
            await Task.detached(priority: .userInitiated) {
                _ = try? organizer.trashFolderIfEmpty(groupFolder, trash: trash)
            }.value
        }
        var restored: [(entry: ImageEntry, index: Int)] = []
        var failures: [String] = []
        for (record, result) in zip(records, results) {
            guard case .success = result else {
                failures.append(LogRedactor.sanitize(record.originalURL?.lastPathComponent ?? "?"))
                continue
            }
            switch record {
            case .trash(let entry, let index, _, _, _), .move(let entry, let index, _, _): restored.append((entry, index))
            default: break
            }
        }
        session.insertRestoredEntries(restored)
        if action.affectsContainers { await refreshBrowserAfterFileChange() }
        setUndoableAction(nil)
        if failures.isEmpty {
            diagnosticMessage = nil
        } else {
            let names = failures.prefix(3).joined(separator: ", ")
            diagnosticMessage = String(format: localized("batch.undoPartial"), failures.count, names)
        }
        batchRunner.finish()
        if let url = session.currentEntry?.url {
            scheduleDecode(url: url, isSlideshowAdvance: false, keepsMessage: true)
        }
        applyDeferredRecursiveListing()
    }

    /// Moves one item of a multi-item record back. Never overwrites and never touches the session.
    private nonisolated static func restoreFile(
        of record: UndoableActionRecord, trash: TrashFileOperator, organizer: FileOrganizing
    ) throws {
        switch record {
        case .trash(_, _, let originalURL, let trashedURL, _), .containerTrash(let originalURL, let trashedURL):
            try trash.restoreFromTrash(at: trashedURL, to: originalURL)
        case .move(_, _, let originalURL, let movedURL), .containerMove(let originalURL, let movedURL):
            try organizer.moveItem(at: movedURL, to: originalURL)
        case .rename, .batch, .groupIntoFolder:
            throw FileOrganizationError.failed
        }
    }

    /// Reverses one single-item record and updates the session (`015` semantics).
    func restoreUndoRecord(_ record: UndoableActionRecord) throws {
        switch record {
        case .trash(let entry, let originalIndex, let originalURL, let trashedURL, _):
            try trashOperator.restoreFromTrash(at: trashedURL, to: originalURL)
            session.insertRestoredEntry(entry, at: min(originalIndex, session.entries.count))
            scheduleDecode(url: originalURL, isSlideshowAdvance: false)

        case .rename(let oldEntryID, let originalURL, let renamedURL):
            let listed = session.entries.first { $0.url == renamedURL }
            let newEntryID = listed?.id ?? renamedURL.lastPathComponent
            let isCurrent = listed != nil && listed?.id == session.currentEntry?.id
            if isCurrent { decodeTask?.cancel() }
            try fileOrganizer.renameItem(at: renamedURL, to: originalURL)
            guard let restoredEntry = listed?.relocated(to: originalURL) else { return }
            thumbnailCoordinator.purgeThumbnail(for: newEntryID)
            if let tags = entryTags.removeValue(forKey: newEntryID) {
                entryTags[oldEntryID] = tags
            }
            session.replaceEntry(id: newEntryID, with: restoredEntry)
            followRename(from: newEntryID, to: oldEntryID)
            if isCurrent { scheduleDecode(url: originalURL, isSlideshowAdvance: false) }

        case .move(let entry, let originalIndex, let originalURL, let movedURL):
            decodeTask?.cancel()
            try fileOrganizer.moveItem(at: movedURL, to: originalURL)
            if !session.entries.contains(where: { $0.id == entry.id }) {
                session.insertRestoredEntry(entry, at: min(originalIndex, session.entries.count))
            }
            scheduleDecode(url: originalURL, isSlideshowAdvance: false)

        case .containerTrash, .containerMove, .batch, .groupIntoFolder:
            undoMultiItemRecord(record)
        }
    }

    // MARK: - 015 Finder Reveal, Clipboard, Organize & Color Tags

    public func revealCurrentInFinder() {
        switch session.accessMode {
        case .archive(let archiveURL, _):
            clipboardPresenter.revealInFinder(url: archiveURL)
        case .singleFile(let url):
            clipboardPresenter.revealInFinder(url: url)
        case .folder:
            guard let entry = session.currentEntry else { return }
            clipboardPresenter.revealInFinder(url: entry.url)
        }
    }

    public func copyCurrentFile() async {
        if isArchiveSession {
            diagnosticMessage = localized("error.archiveReadOnly")
            return
        }
        guard let entry = session.currentEntry else { return }
        if await !clipboardPresenter.copyFileReferences(urls: [entry.url]) {
            diagnosticMessage = localized("error.organizeFailed")
        }
    }

    public func copyCurrentImage() async {
        let cgImage: CGImage?
        if let current = currentImage {
            cgImage = current
        } else if let frame = currentSurface {
            cgImage = CanvasHostNSView.copyCGImage(from: frame)
        } else {
            cgImage = nil
        }
        guard let cgImage else {
            diagnosticMessage = localized("error.copyImageUnavailable")
            return
        }
        if await !clipboardPresenter.copyImage(cgImage) {
            diagnosticMessage = localized("error.organizeFailed")
        }
    }

    /// The entry the Rename overlay is about: the given card, else the current entry.
    var renameEntry: ImageEntry? { renameTarget ?? session.currentEntry }

    public func requestRename() { requestRename(nil) }

    func requestRename(_ target: ImageEntry?) {
        guard !isBrowserInputBlocked else { return }
        if isArchiveSession {
            diagnosticMessage = localized("error.archiveReadOnly")
            return
        }
        guard let entry = target ?? session.currentEntry else { return }
        stopSlideshow()
        videoController.teardown()
        renameTarget = target
        renameBaseNameInput = entry.url.deletingPathExtension().lastPathComponent
        renameError = nil
        isRenamePresented = true
    }

    public func cancelRename() {
        isRenamePresented = false
        renameTarget = nil
        renameError = nil
    }

    public func confirmRename() {
        guard isRenamePresented, let entry = renameEntry else { return }
        if isArchiveSession {
            cancelRename()
            diagnosticMessage = localized("error.archiveReadOnly")
            return
        }
        let originalURL = entry.url
        do {
            let renamedURL = try RenameFilenameValidator.buildRenamedURL(for: originalURL, newBaseName: renameBaseNameInput)
            // Cancel in-flight decode & purge stale thumbnail cache before renaming (`A2`).
            let isCurrent = entry.id == session.currentEntry?.id
            if isCurrent { decodeTask?.cancel() }
            thumbnailCoordinator.purgeThumbnail(for: entry.id)

            try fileOrganizer.renameItem(at: originalURL, to: renamedURL)
            let updatedEntry = entry.relocated(to: renamedURL)
            let newID = updatedEntry.id
            if let tags = entryTags.removeValue(forKey: entry.id) {
                entryTags[newID] = tags
            }
            session.replaceEntry(id: entry.id, with: updatedEntry)
            followRename(from: entry.id, to: newID)
            setUndoableAction(.rename(entryID: entry.id, originalURL: originalURL, renamedURL: renamedURL))
            cancelRename()
            diagnosticMessage = nil
            if isCurrent { scheduleDecode(url: renamedURL, isSlideshowAdvance: false) }
        } catch let err as FileOrganizationError {
            renameError = localizedOrganizeError(err)
        } catch {
            renameError = localized("error.organizeFailed")
        }
    }

    public func moveCurrentToFolder(destinationFolderURL: URL? = nil) {
        guard !isBrowserInputBlocked else { return }
        if isArchiveSession {
            diagnosticMessage = localized("error.archiveReadOnly")
            return
        }
        guard let entry = session.currentEntry else { return }
        stopSlideshow()
        let pickedFolder = destinationFolderURL ?? clipboardPresenter.chooseDestinationFolder(suggestedURL: entry.url.deletingLastPathComponent())
        guard let folderURL = pickedFolder else { return }

        let scoped = folderURL.startAccessingSecurityScopedResource()
        let destinationURL = folderURL.appendingPathComponent(entry.url.lastPathComponent, isDirectory: false)
        do {
            // Cancel in-flight decode & purge stale thumbnail cache before moving (`A2`).
            decodeTask?.cancel()
            thumbnailCoordinator.purgeThumbnail(for: entry.id)

            try fileOrganizer.moveItem(at: entry.url, to: destinationURL)
            if let removed = session.removeEntry(id: entry.id) {
                // Retain destination folder security scope while `.move` occupies Undo slot (`A3`).
                setUndoableAction(
                    .move(entry: removed.entry, originalIndex: removed.index, originalURL: entry.url, movedURL: destinationURL),
                    retainedScopeURL: scoped ? folderURL : nil
                )
            } else if scoped {
                folderURL.stopAccessingSecurityScopedResource()
            }
            diagnosticMessage = nil
            if let next = session.currentEntry {
                scheduleDecode(url: next.url, isSlideshowAdvance: false)
            } else {
                currentImage = nil
                currentSurface = nil
                currentInfo = nil
            }
        } catch let err as FileOrganizationError {
            if scoped { folderURL.stopAccessingSecurityScopedResource() }
            diagnosticMessage = localizedOrganizeError(err)
        } catch {
            if scoped { folderURL.stopAccessingSecurityScopedResource() }
            diagnosticMessage = localized("error.organizeFailed")
        }
    }

    public func copyCurrentToFolder(destinationFolderURL: URL? = nil) {
        guard !isBrowserInputBlocked else { return }
        if isArchiveSession {
            diagnosticMessage = localized("error.archiveReadOnly")
            return
        }
        guard let entry = session.currentEntry else { return }
        let pickedFolder = destinationFolderURL ?? clipboardPresenter.chooseDestinationFolder(suggestedURL: entry.url.deletingLastPathComponent())
        guard let folderURL = pickedFolder else { return }
        let scoped = folderURL.startAccessingSecurityScopedResource()
        defer { if scoped { folderURL.stopAccessingSecurityScopedResource() } }
        let destinationURL = folderURL.appendingPathComponent(entry.url.lastPathComponent, isDirectory: false)
        do {
            try fileOrganizer.copyItem(at: entry.url, to: destinationURL, cleaningUpWith: trashOperator)
            diagnosticMessage = nil
        } catch let err as FileOrganizationError {
            diagnosticMessage = localizedOrganizeError(err)
        } catch let err as PartialCopyError {
            diagnosticMessage = localizedFailures(err.failures(itemName: entry.url.lastPathComponent))
        } catch {
            diagnosticMessage = localized("error.organizeFailed")
        }
    }

    public func toggleColorTag(_ color: FinderColorTag, for entry: ImageEntry? = nil) {
        guard !isBrowserInputBlocked else { return }
        if isArchiveSession {
            diagnosticMessage = localized("error.archiveReadOnly")
            return
        }
        guard let target = entry ?? session.currentEntry else { return }
        do {
            let existing = try finderTagOperator.readTagNames(at: target.url)
            let preferred = localized("tag.\(color.rawValue)")
            let updated = FinderColorTag.toggleTag(color, in: existing, preferredName: preferred)
            try finderTagOperator.writeTagNames(updated, at: target.url)
            entryTags[target.id] = FinderColorTag.canonicalSet(from: updated)
            diagnosticMessage = nil
        } catch {
            diagnosticMessage = localized("error.tagFailed")
        }
    }

    public func toggleTagFilter(_ color: FinderColorTag) {
        if tagFilter.selectedColors.contains(color) {
            tagFilter.selectedColors.remove(color)
        } else {
            tagFilter.selectedColors.insert(color)
        }
    }

    public func toggleUntaggedFilter() {
        tagFilter.includeUntagged.toggle()
    }

    public func clearTagFilter() {
        tagFilter = TagFilterState()
    }

    func setUndoableAction(_ action: UndoableActionRecord?, retainedScopeURL: URL? = nil) {
        if let prev = undoMoveDestinationScopeURL {
            prev.stopAccessingSecurityScopedResource()
            undoMoveDestinationScopeURL = nil
        }
        lastUndoableAction = action
        undoMoveDestinationScopeURL = retainedScopeURL
    }

    func localizedOrganizeError(_ error: FileOrganizationError) -> String {
        switch error {
        case .invalidFileName: return localized("error.organizeInvalidName")
        case .nameCollision: return localized("error.organizeCollision")
        case .crossVolumeMoveUnsupported: return localized("error.organizeCrossVolume")
        case .outsideAuthorizedRoot: return localized("error.trashOutsideRoot")
        case .symlinkRejected: return localized("error.trashOutsideRoot")
        case .archiveReadOnly: return localized("error.archiveReadOnly")
        case .fileMissing: return localized("error.trashMissing")
        case .permissionDenied: return localized("error.trashPermissionDenied")
        case .undoCollision: return localized("error.trashUndoCollision")
        case .destinationInsideSource: return localized("error.organizeIntoItself")
        case .failed: return localized("error.organizeFailed")
        }
    }

    private func executeMoveToTrash(target: TrashConfirmationState, persistRememberChoice: Bool) {
        guard !isTrashInFlight else { return }
        isTrashInFlight = true
        defer { isTrashInFlight = false }

        // Validate regular file strictly inside authorized scope (`FR-008`).
        let isSingleFile: Bool
        switch session.accessMode {
        case .singleFile(let authorizedURL):
            isSingleFile = true
            guard target.url.standardizedFileURL == authorizedURL.standardizedFileURL,
                  (try? PathGuard.rejectSymlink(at: target.url)) != nil else {
                diagnosticMessage = localized("error.trashOutsideRoot")
                return
            }
        case .folder(let rootURL, _):
            isSingleFile = false
            guard (try? PathGuard.validateContainedRegularFile(target.url, inside: rootURL)) != nil else {
                diagnosticMessage = localized("error.trashOutsideRoot")
                return
            }
        case .archive:
            diagnosticMessage = localized("error.archiveReadOnly")
            return
        }

        // Cancel in-flight decode and purge thumbnail before touching the file (`FR-004`).
        decodeTask?.cancel()
        thumbnailCoordinator.purgeThumbnail(for: target.entryID)

        do {
            let trashedURL = try trashOperator.moveToTrash(at: target.url)
            if persistRememberChoice {
                updateSettings(
                    maxPixelMegapixels: settings.maxPixelMegapixels,
                    slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
                    locale: settings.locale,
                    confirmBeforeTrash: false
                )
            }
            if let removed = session.removeEntry(id: target.entryID) {
                lastTrashedRecord = LastTrashedRecord(
                    entry: removed.entry,
                    originalIndex: removed.index,
                    originalURL: target.url,
                    trashedURL: trashedURL,
                    isSingleFileMode: isSingleFile
                )
            }
            diagnosticMessage = nil
            if let next = session.currentEntry {
                scheduleDecode(url: next.url, isSlideshowAdvance: false)
            } else {
                currentImage = nil
                currentSurface = nil
                currentInfo = nil
            }
        } catch let err as TrashDeletionError {
            diagnosticMessage = localizedTrashError(err)
        } catch {
            diagnosticMessage = localized("error.trashFailed")
        }
    }

    func localizedTrashError(_ error: TrashDeletionError) -> String {
        switch error {
        case .outsideAuthorizedRoot: return localized("error.trashOutsideRoot")
        case .trashUnsupportedOnVolume: return localized("error.trashUnsupported")
        case .permissionDenied: return localized("error.trashPermissionDenied")
        case .fileMissing: return localized("error.trashMissing")
        case .undoCollision: return localized("error.trashUndoCollision")
        case .undoRequiresFinder: return localized("error.trashUndoFinder")
        case .failed: return localized("error.trashFailed")
        }
    }

    public func toggleFullscreen() {
        guard let window = NSApp.keyWindow ?? NSApp.windows.first else { return }
        window.toggleFullScreen(nil)
    }

    public func toggleSlideshow() {
        guard !isTrashConfirmationPresented else { return }
        if session.isSlideshowActive {
            stopSlideshow()
            return
        }
        session.isSlideshowActive = true
        slideshowTask = Task { [weak self] in
            while !Task.isCancelled {
                let interval = await MainActor.run { self?.session.slideshowIntervalSeconds ?? 3.0 }
                let nanos = UInt64(max(interval, 0.5) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled else { break }
                await MainActor.run {
                    self?.nextImage(isSlideshowAdvance: true)
                }
            }
        }
    }

    public func stopSlideshow() {
        slideshowTask?.cancel()
        slideshowTask = nil
        session.isSlideshowActive = false
        activeTransitionEffect = .none
    }

    public func updateSettings(
        maxPixelMegapixels: Int,
        slideshowIntervalSeconds: Double,
        locale: AppLocale,
        slideshowTransitionEffect: SlideshowTransitionEffect? = nil,
        slideshowTransitionDurationSeconds: Double? = nil,
        thumbnailStripMode: ThumbnailStripMode? = nil,
        confirmBeforeTrash: Bool? = nil,
        naturalSortMode: NaturalSortMode? = nil,
        browserLayoutStyle: BrowserLayoutStyle? = nil,
        recursiveSubfoldersEnabled: Bool? = nil,
        hdrDisplayEnabled: Bool? = nil,
        videoAutoplayEnabled: Bool? = nil,
        videoMutedByDefault: Bool? = nil,
        videoLoopEnabled: Bool? = nil
    ) {
        let recursiveChanged = (recursiveSubfoldersEnabled != nil && recursiveSubfoldersEnabled != settings.recursiveSubfoldersEnabled)
        // Start from the current settings so every field this form does not edit (the `017`
        // gallery fields and the `018` input/lock fields) is carried over unchanged.
        var updated = settings
        updated.schemaVersion = AppSettings.currentSchemaVersion
        updated.locale = locale
        updated.maxPixelMegapixels = maxPixelMegapixels
        updated.slideshowIntervalSeconds = slideshowIntervalSeconds
        updated.slideshowTransitionEffect = slideshowTransitionEffect ?? settings.slideshowTransitionEffect
        updated.slideshowTransitionDurationSeconds = slideshowTransitionDurationSeconds ?? settings.slideshowTransitionDurationSeconds
        updated.thumbnailStripMode = thumbnailStripMode ?? settings.thumbnailStripMode
        updated.confirmBeforeTrash = confirmBeforeTrash ?? settings.confirmBeforeTrash
        updated.naturalSortMode = naturalSortMode ?? settings.naturalSortMode
        if updated.naturalSortMode != settings.naturalSortMode { browserSelection.clear() }
        updated.browserLayoutStyle = browserLayoutStyle ?? settings.browserLayoutStyle
        updated.recursiveSubfoldersEnabled = recursiveSubfoldersEnabled ?? settings.recursiveSubfoldersEnabled
        updated.hdrDisplayEnabled = hdrDisplayEnabled ?? settings.hdrDisplayEnabled
        updated.videoAutoplayEnabled = videoAutoplayEnabled ?? settings.videoAutoplayEnabled
        updated.videoMutedByDefault = videoMutedByDefault ?? settings.videoMutedByDefault
        updated.videoLoopEnabled = videoLoopEnabled ?? settings.videoLoopEnabled
        updated = updated.normalized()
        if recursiveChanged, batchRunner.isRunning {
            // The list keeps its old mode until the operation ends (`018` T105).
            deferredRecursiveListing = deferredRecursiveListing ?? settings.recursiveSubfoldersEnabled
        }
        settings = updated
        session.setSlideshowInterval(updated.slideshowIntervalSeconds)
        session.localePreference = updated.locale
        if recursiveChanged, deferredRecursiveListing == nil, case .folder(let currentRoot, _) = session.accessMode {
            openFolder(url: currentRoot, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: authorizedParentRootURL)
        }
        do {
            try settingsStore.save(updated)
        } catch let err as ViewerError {
            diagnosticMessage = LocalizedStrings.message(for: err, locale: updated.locale)
        } catch {
            diagnosticMessage = LocalizedStrings.message(for: .settingsCorruptedOrOversized, locale: updated.locale)
        }
    }

    /// Reloads the list for a recursive-subfolders change made while a file operation ran (`018` T105).
    /// The finished operation keeps its Undo record and its message.
    func applyDeferredRecursiveListing() {
        guard let listed = deferredRecursiveListing, !batchRunner.isRunning else { return }
        deferredRecursiveListing = nil
        guard listed != settings.recursiveSubfoldersEnabled, case .folder(let root, _) = session.accessMode else { return }
        let (action, scope, message) = (lastUndoableAction, undoMoveDestinationScopeURL, diagnosticMessage)
        undoMoveDestinationScopeURL = nil
        openFolder(url: root, persistBookmark: false, acquireSecurityScope: false,
                   authorizedParentRoot: authorizedParentRootURL ?? root, selectedItemID: session.currentEntry?.id)
        setUndoableAction(action, retainedScopeURL: scope)
        guard let message else { return }
        diagnosticMessage = message
        if let entry = session.currentEntry { scheduleDecode(url: entry.url, isSlideshowAdvance: false, keepsMessage: true) }
    }

    /// Ends a running file operation safely before quitting (`018` T099): a batch is cancelled and
    /// rolled back, Undo and tagging finish. Returns `false` when a rollback failed, so the app stays
    /// open with the message.
    func endFileOperationsForQuit() async -> Bool {
        batchRunner.cancel()
        await batchRunner.waitUntilIdle()
        if case .rollbackFailed = batchRunner.state { return false }
        return true
    }

    public func localized(_ key: String) -> String {
        let bundle: Bundle
        if Bundle.main.bundleURL.pathExtension == "app",
           Bundle.main.path(forResource: "Localizable", ofType: "strings") != nil {
            bundle = .main
        } else {
            bundle = .module
        }
        return NSLocalizedString(key, bundle: bundle, comment: "")
    }

    func refreshInfoZoom() {
        guard let info = currentInfo, let entry = session.currentEntry else { return }
        currentInfo = ImageInfoSnapshot(
            url: entry.url,
            metadata: ImageMetadata(
                format: info.format,
                pixelWidth: info.pixelWidth,
                pixelHeight: info.pixelHeight,
                frameCount: info.frameCount,
                fileSizeBytes: info.fileSizeBytes,
                exifOrientation: info.exifOrientation
            ),
            zoomScale: session.zoomScale
        )
    }

    /// `keepsMessage`: a file action just posted its result (for example a rollback), so decoding the
    /// current image must not clear or replace that message (`018` T097).
    func scheduleDecode(url: URL, isSlideshowAdvance: Bool, keepsMessage: Bool = false) {
        let keepsMessage = keepsMessage && diagnosticMessage != nil
        decodeTask?.cancel()
        applyViewLocksForNewImage()
        if session.currentEntry?.mediaKind == .video {
            currentImage = nil
            currentSurface = nil
            currentInfo = nil
            if !videoController.load(
                url: url,
                autoplay: settings.videoAutoplayEnabled,
                muted: settings.videoMutedByDefault,
                loop: settings.videoLoopEnabled
            ) {
                if !keepsMessage { diagnosticMessage = localized("error.videoUnsupported") }
            } else if !keepsMessage {
                diagnosticMessage = nil
            }
            return
        }
        videoController.teardown()
        let limits = ResourceLimits(maxPixelCount: Int64(settings.maxPixelMegapixels) * 1_000_000)
        let locale = settings.locale
        let coordinator = self.generationCoordinator
        let player = self.animationPlayer
        let decoderClient = self.isolatedDecoderClient
        let configuredEffect = settings.slideshowTransitionEffect
        let activeEntryDescriptor = session.currentEntry?.archiveDescriptor
        let archivePassword = activeArchivePassword

        decodeTask = Task { [weak self] in
            await player.stop()
            let token = await coordinator.advance()
            do {
                // Route decoding through the standalone sandboxed XPC helper (`FR-001`, `FR-007`).
                // Zero silent fallback to unrestricted in-process parsing in production.
                let frame: IsolatedDecodedFrame
                if let activeEntryDescriptor {
                    frame = try await decoderClient.decodeArchiveEntry(
                        url: url,
                        generationID: token,
                        descriptor: activeEntryDescriptor,
                        passwordData: archivePassword,
                        limits: limits
                    )
                } else {
                    frame = try await decoderClient.decodeFrame(
                        url: url,
                        generationID: token,
                        frameIndex: 0,
                        limits: limits
                    )
                }

                guard await coordinator.isCurrent(token), !Task.isCancelled else { return }

                let meta = frame.metadata.imageMetadata

                if isSlideshowAdvance {
                    let chosen = SlideshowTransitionSelector.nextEffect(
                        configured: configuredEffect,
                        previous: self?.lastRandomTransition,
                        seed: self?.transitionSeed ?? 1
                    )
                    self?.transitionSeed &+= 1
                    self?.lastRandomTransition = chosen
                    self?.activeTransitionEffect = chosen
                    self?.transitionTrigger &+= 1
                } else {
                    self?.activeTransitionEffect = .none
                }

                if !keepsMessage { self?.diagnosticMessage = nil }
                self?.currentImage = nil
                self?.currentSurface = frame
                self?.currentInfo = ImageInfoSnapshot(url: url, metadata: meta, zoomScale: self?.session.zoomScale ?? 1.0)

                // Restore multi-frame animated playback strictly over the isolated XPC boundary (`FR-006`, `T023`).
                if meta.frameCount > 1 {
                    var nextIndex = 1 % meta.frameCount
                    var delaySeconds = AnimationTiming.normalizedDuration(frame.metadata.frameDurationSeconds, fallback: 0.1)
                    while !Task.isCancelled {
                        try await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
                        guard await coordinator.isCurrent(token), !Task.isCancelled else { return }
                        let nextFrame = try await decoderClient.decodeFrame(
                            url: url,
                            generationID: token,
                            frameIndex: nextIndex,
                            limits: limits
                        )
                        guard await coordinator.isCurrent(token), !Task.isCancelled else { return }
                        self?.currentSurface = nextFrame
                        delaySeconds = AnimationTiming.normalizedDuration(nextFrame.metadata.frameDurationSeconds, fallback: 0.1)
                        nextIndex = (nextIndex + 1) % meta.frameCount
                    }
                }
            } catch is CancellationError {
                return
            } catch let err as ViewerError {
                guard await coordinator.isCurrent(token), !Task.isCancelled else { return }
                self?.currentImage = nil
                self?.currentSurface = nil
                self?.currentInfo = nil
                if let desc = activeEntryDescriptor, desc.isEncrypted, err == .decodeFailed {
                    self?.pendingEncryptedArchiveURL = url
                    self?.archivePasswordError = self?.localized("error.archiveWrongPassword")
                } else if !keepsMessage {
                    self?.diagnosticMessage = LocalizedStrings.message(for: err, locale: locale)
                }
            } catch {
                guard await coordinator.isCurrent(token), !Task.isCancelled else { return }
                self?.currentImage = nil
                self?.currentSurface = nil
                self?.currentInfo = nil
                if !keepsMessage { self?.diagnosticMessage = LocalizedStrings.message(for: .helperCrashed, locale: locale) }
            }
        }
    }

    public func releaseActiveSecurityScope() {
        activeSecurityScopedURL?.stopAccessingSecurityScopedResource()
        activeSecurityScopedURL = nil
        if let undoScope = undoMoveDestinationScopeURL {
            undoScope.stopAccessingSecurityScopedResource()
            undoMoveDestinationScopeURL = nil
        }
    }
}

/// Application delegate receiving Finder "Open With", running re-delivery,
/// Dock drag-and-drop, and IINA-style fullscreen presentation notifications.
@MainActor
public final class ImageViewerAppDelegate: NSObject, NSApplicationDelegate {
    public weak var model: MacViewerModel? {
        didSet {
            guard model !== oldValue else { return }
            lastWindowGuard = model.map { LastWindowGuard(model: $0) }
        }
    }
    private var lastWindowGuard: LastWindowGuard?
    /// AppKit's answer channel for a delayed quit (tests record the reply instead).
    var replyToTerminate: @MainActor (Bool) -> Void = { NSApp.reply(toApplicationShouldTerminate: $0) }
    private var observers: [NSObjectProtocol] = []
    private var mouseMonitor: Any?
    private var keyMonitor: Any?
    private var moveMonitor: Any?
    private let cursorHider = CursorAutoHider()

    private func refreshCursorHider() {
        guard let model else { return }
        let suspended = model.shortcutContext.hasBlockingFocus
        cursorHider.update(isFullscreen: model.isFullscreen, isEnabled: model.settings.autoHideCursorInFullscreen, isSuspended: suspended)
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { [weak self] event in
            guard let model = self?.model else { return event }
            if event.buttonNumber == 3 {
                Task { @MainActor in await model.handleSideButton(.previous) }
                return nil
            } else if event.buttonNumber == 4 {
                Task { @MainActor in await model.handleSideButton(.next) }
                return nil
            }
            return event
        }

        // Fullscreen cursor auto-hide restarts its 2 s idle timer on every movement (R11).
        moveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .keyDown, .leftMouseDown, .scrollWheel]) { [weak self] event in
            self?.refreshCursorHider()
            // FR-005: a key other than the confirming `←`/`→`, or a click, disarms the boundary hint.
            if event.type == .leftMouseDown {
                // An edge click is boundary input like `←`/`→` and keeps the hint armed (`018` C5).
                if CanvasHostNSView.edgeAction(for: event) == nil {
                    self?.model?.noteNonBoundaryInput()
                }
            } else if event.type == .keyDown {
                let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    .subtracting([.capsLock, .numericPad, .function])
                if !GalleryKeyMap.keepsBoundaryArmed(keyCode: event.keyCode, hasModifiers: !modifiers.isEmpty) {
                    self?.model?.noteNonBoundaryInput()
                }
            }
            return event
        }

        // `A`/`D` container jump (Q18). Never while a text field edits (`ShortcutGate`, FR-023).
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if TextFieldUndo.handle(event, firstResponder: event.window?.firstResponder) { return nil }
            // `018` C6: `⌘A` selects every visible card and `Esc` clears, browser only, through the gate.
            if let model = self?.model, model.viewMode == .browser, !(NSApp.keyWindow?.firstResponder is NSText) {
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
                if flags == .command, GalleryKeyMap.shortcutLetter(for: event) == "a" {
                    return model.selectAllBrowserItems() ? nil : event
                }
                if flags.isEmpty, event.keyCode == 53, !model.shortcutContext.hasBlockingFocus {
                    return model.clearBrowserSelection() ? nil : event
                }
            }
            guard let model = self?.model,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function]).isEmpty,
                  !(NSApp.keyWindow?.firstResponder is NSText)
            else { return event }
            // Delete moves the shown target to the Trash, wherever the focus is in a viewer window (T082).
            if event.keyCode == 51, ViewerWindows.contains(event.window) {
                return model.handleDeleteKey() ? nil : event
            }
            // `↑`/`↓`: browser row selection, or a vertical pan step in the zoomed single view (FR-012).
            if let vertical = GalleryArrowKey.direction(forKeyCode: event.keyCode) {
                if model.viewMode == .browser {
                    model.moveBrowserSelection(vertical)
                    return nil
                }
                if ShortcutGate.allows(vertical == .up ? .panUp : .panDown, context: model.shortcutContext) {
                    model.panVertically(vertical)
                    return nil
                }
                return event
            }
            if let command = GalleryKeyMap.keyCommand(for: GalleryKeyMap.shortcutLetter(for: event)) {
                Task { @MainActor in await model.runInputCommand(command) }
                return nil
            }
            guard let direction = GalleryKeyMap.containerJumpDirection(for: GalleryKeyMap.shortcutLetter(for: event)) else { return event }
            Task { @MainActor in await model.jumpContainer(direction) }
            return nil
        }

        let enterObs = NotificationCenter.default.addObserver(
            forName: NSWindow.didEnterFullScreenNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.model?.isFullscreen = true
                NSApp.keyWindow?.acceptsMouseMovedEvents = true
                self?.refreshCursorHider()
                NSApp.presentationOptions = [.fullScreen, .autoHideMenuBar, .autoHideDock]
            }
        }
        let exitObs = NotificationCenter.default.addObserver(
            forName: NSWindow.didExitFullScreenNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.model?.isFullscreen = false
                self?.cursorHider.stop()
                self?.model?.isTopHovering = false
                NSApp.presentationOptions = []
            }
        }
        observers.append(contentsOf: [enterObs, exitObs])
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        guard let first = urls.first(where: { $0.isFileURL }) else { return }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: first.path, isDirectory: &isDir), isDir.boolValue {
            model?.openFolder(url: first, persistBookmark: true, acquireSecurityScope: true)
        } else if DirectoryEnumerator.archiveExtensions.contains(first.pathExtension.lowercased()) {
            model?.openArchive(url: first, acquireSecurityScope: true)
        } else {
            model?.openSingleFile(url: first, acquireSecurityScope: true)
        }
    }

    /// A file operation always ends safely before the app quits (`018` T099, FR-015a).
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.batchRunner.isRunning else { return .terminateNow }
        Task { replyToTerminate(await model.endFileOperationsForQuit()) }
        return .terminateLater
    }

    public func applicationWillTerminate(_ notification: Notification) {
        model?.videoController.teardown()
        model?.releaseActiveSecurityScope()
        if let monitor = mouseMonitor {
            NSEvent.removeMonitor(monitor)
            mouseMonitor = nil
        }
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        if let monitor = moveMonitor {
            NSEvent.removeMonitor(monitor)
            moveMonitor = nil
        }
        cursorHider.stop()
        for obs in observers {
            NotificationCenter.default.removeObserver(obs)
        }
        observers.removeAll()
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

/// Native macOS SwiftUI application entry point.
@main
public struct ImageViewerApp: App {
    @NSApplicationDelegateAdaptor(ImageViewerAppDelegate.self) private var appDelegate
    @StateObject private var model = MacViewerModel(filePanel: MacFilePanel())

    public init() {
        _ = MacStartupAllowlist.enforce()
        _ = MacViewerModel.filterLaunchArguments(CommandLine.arguments)
    }

    public var body: some Scene {
        WindowGroup {
            MainViewerView(model: model)
                .environment(\.hoverTooltipsEnabled, model.settings.hoverTooltipsEnabled)
                .frame(minWidth: 640, minHeight: 420)
                .onAppear {
                    appDelegate.model = model
                    NSApp.activate(ignoringOtherApps: true)
                    if let window = NSApp.keyWindow ?? NSApp.windows.first {
                        window.makeKeyAndOrderFront(nil)
                    }
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button(model.localized("menu.open")) {
                    if let url = MacFilePanel().chooseImageOrFolder() {
                        model.openSelectedURL(url, acquireSecurityScope: true)
                    }
                }
                .keyboardShortcut("o", modifiers: .command)
                Divider()
                Button(model.localized("menu.moveToTrash")) { Task { await model.perform(.trash) } }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(!model.canPerform(.trash))
                Button(model.localized("menu.undoTrash")) { Task { await model.perform(.undo) } }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!model.canPerform(.undo))
                Divider()
                Button(model.localized("menu.revealInFinder")) { Task { await model.perform(.reveal) } }
                    .disabled(!model.canPerform(.reveal))
                Button(model.localized("menu.copyFile")) { Task { await model.perform(.copyFile) } }
                    .disabled(!model.canPerform(.copyFile))
                Button(model.localized("menu.copyImage")) { Task { await model.perform(.copyImage) } }
                    .disabled(!model.canPerform(.copyImage))
                Divider()
                Button(model.localized("menu.rename")) { Task { await model.perform(.rename) } }
                    .disabled(!model.canPerform(.rename))
                if let reason = model.renameDisabledReason { Text(reason) }
                Button(model.localized("menu.moveToFolder")) { Task { await model.perform(.move) } }
                    .disabled(!model.canPerform(.move))
                Button(model.localized("menu.copyToFolder")) { Task { await model.perform(.copy) } }
                    .disabled(!model.canPerform(.copy))
            }
            CommandMenu("Tags") {
                ForEach(FinderColorTag.allCases, id: \.self) { color in
                    Button(model.localized("tag.\(color.rawValue)")) {
                        model.performTag(color)
                    }
                    .disabled(!model.canPerform(.tags))
                }
                Divider()
                Button(model.localized("menu.filterUntagged")) { model.toggleUntaggedFilter() }
                Button(model.localized("menu.clearTagFilter")) { model.clearTagFilter() }
                    .disabled(!model.tagFilter.isActive)
            }
            CommandMenu("Navigation") {
                Button(model.localized("menu.previous")) { Task { await model.navigateItem(.previous) } }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .disabled(!model.session.canNavigateSiblings || !ShortcutGate.allows(.previousItem, context: model.shortcutContext))
                Button(model.localized("menu.next")) { Task { await model.navigateItem(.next) } }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .disabled(!model.session.canNavigateSiblings || !ShortcutGate.allows(.nextItem, context: model.shortcutContext))
                Divider()
                Button(model.localized("menu.filter")) { model.toggleFilterBar() }
                    .keyboardShortcut("f", modifiers: .command)
                    .disabled(!model.isFilterBarVisible && !ShortcutGate.allows(.openFilter, context: model.shortcutContext))
                Button(model.localized("menu.back")) { Task { await model.navigateBack() } }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(!model.gallery.history.canGoBack || !ShortcutGate.allows(.historyBack, context: model.shortcutContext))
                Button(model.localized("menu.forward")) { Task { await model.navigateForward() } }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(!model.gallery.history.canGoForward || !ShortcutGate.allows(.historyForward, context: model.shortcutContext))
                Button(model.localized("menu.goUp")) { Task { await model.goUp() } }
                    .keyboardShortcut(.upArrow, modifiers: .command)
                    .disabled(ShortcutGate.decide(.goUp, context: model.shortcutContext) == .deny)
                Divider()
                Button(model.localized("menu.slideshow")) { model.toggleSpaceAction() }
                    .keyboardShortcut(" ", modifiers: [])
                    .disabled((!model.session.canNavigateSiblings && model.session.currentEntry?.mediaKind != .video) || model.isTrashConfirmationPresented)
                Divider()
                Button(model.localized("menu.sidebar")) { model.toggleSidebar() }
                    .keyboardShortcut("l", modifiers: .command)
                    .disabled(model.isTrashConfirmationPresented)
                Button(model.localized("menu.infoHUD")) { model.toggleInfoHUD() }
                    .keyboardShortcut("i", modifiers: .command)
                    .disabled(model.isTrashConfirmationPresented)
            }
            CommandMenu("View") {
                Button(model.localized("menu.zoomIn")) { model.zoomBy(factor: 1.25) }
                    .keyboardShortcut("+", modifiers: .command)
                Button(model.localized("menu.zoomOut")) { model.zoomBy(factor: 0.8) }
                    .keyboardShortcut("-", modifiers: .command)
                Button(model.localized("menu.fitToWindow")) { model.fitToWindow() }
                    .keyboardShortcut("0", modifiers: .command)
                Button(model.localized("menu.actualSize")) { model.actualSize() }
                    .keyboardShortcut("1", modifiers: .command)
                Divider()
                Button(model.localized("menu.rotateCW")) { model.rotateClockwise() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(model.isTrashConfirmationPresented)
                Button(model.localized("menu.rotateCCW")) { model.rotateCounterClockwise() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(model.isTrashConfirmationPresented)
                Divider()
                Toggle(model.localized("menu.rotationLock"), isOn: Binding(
                    get: { model.settings.rotationLockEnabled },
                    set: { _ in model.toggleRotationLock() }
                ))
                .keyboardShortcut("r", modifiers: [.option, .command])
                .disabled(model.shortcutContext.hasBlockingFocus)
                Toggle(model.localized("menu.zoomLock"), isOn: Binding(
                    get: { model.settings.zoomLockEnabled },
                    set: { _ in model.toggleZoomLock() }
                ))
                .keyboardShortcut("z", modifiers: [.option, .command])
                .disabled(model.shortcutContext.hasBlockingFocus)
                Divider()
                Button(model.localized("menu.fullscreen")) { model.toggleFullscreen() }
                    .keyboardShortcut("f", modifiers: [.control, .command])
                Button(model.localized("menu.thumbnailStrip")) { model.cycleThumbnailStripMode() }
                    .keyboardShortcut("t", modifiers: [.option, .command])
                    .disabled(model.isTrashConfirmationPresented || model.isArchivePasswordPresented)
                Button(model.localized("menu.hdrDisplay")) { model.toggleHDRDisplay() }
                    .disabled(model.isTrashConfirmationPresented || model.isArchivePasswordPresented)
                Divider()
                Button(model.localized("menu.browserMode")) { model.toggleBrowserMode() }
                    .keyboardShortcut("g", modifiers: .command)
                    .disabled(model.isTrashConfirmationPresented || model.isArchivePasswordPresented)
                Button(model.localized("menu.prevFolder")) { Task { await model.jumpContainer(.previous) } }
                    .keyboardShortcut(.leftArrow, modifiers: .option)
                    .disabled(ShortcutGate.decide(.containerJumpPrevious, context: model.shortcutContext) == .deny)
                Button(model.localized("menu.nextFolder")) { Task { await model.jumpContainer(.next) } }
                    .keyboardShortcut(.rightArrow, modifiers: .option)
                    .disabled(ShortcutGate.decide(.containerJumpNext, context: model.shortcutContext) == .deny)
            }
        }

        Settings {
            SettingsView(model: model)
        }
    }
}

/// Main viewer shell with drag-and-drop, Info HUD (`⌘I`), lazy sidebar (`⌘L`),
/// and IINA-style auto-hiding top chrome during fullscreen.
public struct MainViewerView: View {
    @ObservedObject var model: MacViewerModel

    public var body: some View {
        HStack(spacing: 0) {
            if model.session.isSidebarVisible {
                GallerySidebarView(model: model)
                    .frame(width: 240)
                Divider()
            }

            VStack(spacing: 0) {
                let showTopChrome = !model.isFullscreen || model.isTopHovering
                if showTopChrome {
                    UnifiedToolbarView(model: model)
                    Divider()
                    if model.isFilterBarVisible {
                        FilterBarView(model: model)
                        Divider()
                    }
                    if case .singleFile = model.session.accessMode {
                        HStack {
                            Text(model.localized("banner.singleFile"))
                                .font(.callout)
                            Spacer()
                            Button(model.localized("menu.grantFolder")) {
                                model.grantParentFolderFromPanel()
                            }
                        }
                        .padding(8)
                        .background(Color.accentColor.opacity(0.12))
                    }
                    if let diagnostic = model.diagnosticMessage {
                        Text(LogRedactor.sanitize(diagnostic))
                            .foregroundColor(.red)
                            .padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.08))
                    }
                }

                ZStack(alignment: .topTrailing) {
                    if model.viewMode == .browser {
                        ThumbnailBrowserView(model: model, coordinator: model.thumbnailCoordinator)
                    } else if model.session.currentEntry?.mediaKind == .video {
                        VideoCanvasView(
                            player: model.videoController.player,
                            mouseOptions: CanvasMouseOptions(settings: model.settings),
                            isPointerInputSuppressed: model.shortcutContext.hasBlockingFocus,
                            onGestureCommand: { command in Task { await model.runInputCommand(command) } },
                            onGestureHint: { model.gestureHint = $0 }
                        )
                    } else {
                        ImageCanvasView(
                        image: model.currentImage,
                        surfaceFrame: model.currentSurface,
                        transform: model.session.transform,
                        transitionTrigger: model.transitionTrigger,
                        activeTransitionEffect: model.activeTransitionEffect,
                        transitionDuration: model.settings.slideshowTransitionDurationSeconds,
                        hdrDisplayEnabled: model.settings.hdrDisplayEnabled,
                        onMagnify: { model.zoomBy(factor: $0) },
                        onPanDelta: { model.panBy(delta: $0) },
                        onWheelNavigate: { action in
                            if action == .next { model.nextImage() } else { model.previousImage() }
                        },
                        onDoubleClick: { model.toggleFullscreen() },
                        onHoldBegin: { button, pan in model.beginHold(button, anchoredPan: pan) },
                        onHoldEnd: { model.endHold() },
                        isPointerInputSuppressed: model.shortcutContext.hasBlockingFocus,
                        mouseOptions: CanvasMouseOptions(settings: model.settings),
                        onGestureCommand: { command in Task { await model.runInputCommand(command) } },
                        onGestureHint: { model.gestureHint = $0 },
                        onWheelZoom: { scale, pan in model.zoomAnchored(scale: scale, pan: pan) },
                        onEdgeClick: { edge in Task { await model.runEdgeClick(edge) } },
                        contextMenuProvider: { model.canvasContextMenu() }
                    )
                    }

                    if model.viewMode == .singleImage, let hint = model.gestureHint {
                        Text(model.gestureHintText(hint))
                            .font(.title3.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.regularMaterial, in: Capsule())
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .allowsHitTesting(false)
                            .accessibilityAddTraits(.updatesFrequently)
                    }

                    if model.viewMode == .singleImage && model.session.currentEntry?.mediaKind != .video && model.currentImage == nil && model.currentSurface == nil {
                        Text(model.localized("empty.prompt"))
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                    CanvasStatusColumn(model: model)

                    GalleryNoticeOverlay(gallery: model.gallery)

                    // 12 pt top-edge hover zone revealing fullscreen chrome cleanly (`FR-002`, `T036`).
                    if model.isFullscreen {
                        VStack {
                            Color.clear
                                .frame(height: 12)
                                .contentShape(Rectangle())
                                .onHover { hovering in
                                    model.isTopHovering = hovering
                                }
                            Spacer(minLength: 0)
                        }
                    }

                    // 12 pt bottom-edge hover zone revealing thumbnail strip in `autoHide` mode (`010-thumbnail-strip`).
                    if model.settings.thumbnailStripMode == .autoHide {
                        VStack {
                            Spacer(minLength: 0)
                            Color.clear
                                .frame(height: 12)
                                .contentShape(Rectangle())
                                .onHover { hovering in
                                    model.isBottomHovering = hovering
                                }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    model.canvasViewportSize = size
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(model.isDropTargeted ? Color.accentColor : Color.clear, lineWidth: 3)
                        .padding(4)
                )

                // Auto-hide bottom thumbnail strip while Thumbnail Browser is active (`P3`).
                let showStrip = model.viewMode == .singleImage
                    && ((model.settings.thumbnailStripMode == .alwaysShow)
                        || (model.settings.thumbnailStripMode == .autoHide && model.isBottomHovering))
                if showStrip && !model.session.entries.isEmpty {
                    Divider()
                    ThumbnailStripView(model: model, coordinator: model.thumbnailCoordinator)
                }
            }
        }
        .overlay {
            if let trashState = model.trashConfirmation {
                TrashConfirmationOverlay(model: model, state: trashState)
            } else if let batchState = model.batchTrashConfirmation {
                BatchTrashConfirmationOverlay(model: model, state: batchState)
            } else if model.newFolderPrompt != nil {
                NewFolderPromptOverlay(model: model)
            } else if model.isRenamePresented, let entry = model.renameEntry {
                RenameOverlay(model: model, originalExtension: entry.url.pathExtension)
            } else if let archiveURL = model.pendingEncryptedArchiveURL {
                ArchivePasswordOverlay(
                    model: model,
                    archiveDisplayName: archiveURL.lastPathComponent,
                    errorMessage: model.archivePasswordError
                )
            }
            BatchProgressOverlay(runner: model.batchRunner, localize: model.localized)
        }
        .background(ViewerWindowMarker())
        .onDrop(of: [.fileURL], isTargeted: $model.isDropTargeted) { providers in
            // Cap inspected providers to prevent DoS on massive drops (`FR-003`, `T037`).
            let capped = Array(providers.prefix(64))
            guard !capped.isEmpty else { return false }
            Task { @MainActor in
                for provider in capped {
                    let url: URL? = await withCheckedContinuation { continuation in
                        _ = provider.loadObject(ofClass: URL.self) { loadedURL, _ in
                            continuation.resume(returning: loadedURL)
                        }
                    }
                    if let url, model.handleDroppedURLs([url]) {
                        return
                    }
                }
                _ = model.handleDroppedURLs([])
            }
            return true
        }
    }
}

/// Sanitized Info HUD overlay (`⌘I`) displaying basename only (never full host path).
public struct InfoHUDView: View {
    @ObservedObject var model: MacViewerModel
    let info: ImageInfoSnapshot

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(info.basename).font(.headline).lineLimit(2)
            Text("\(model.localized("info.dimensions")): \(info.pixelWidth) × \(info.pixelHeight)")
            Text("\(model.localized("info.format")): \(info.format.rawValue)")
            Text("\(model.localized("info.size")): \(ByteCountFormatter.string(fromByteCount: info.fileSizeBytes, countStyle: .file))")
            Text("\(model.localized("info.frames")): \(info.frameCount)")
            Text("\(model.localized("info.orientation")): \(info.exifOrientation.rawValue)")
            Text("\(model.localized("info.zoom")): \(info.zoomPercent)%")
            if let entryID = model.session.currentEntry?.id,
               let tags = model.entryTags[entryID],
               !tags.isEmpty {
                let labels = FinderColorTag.allCases
                    .filter { tags.contains($0) }
                    .map { model.localized("tag.\($0.rawValue)") }
                    .joined(separator: ", ")
                Text("● \(labels)")
                    .foregroundColor(.accentColor)
            }
        }
        .font(.caption.monospacedDigit())
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Lazy virtualized folder file list sidebar (`⌘L`).
public struct SidebarView: View {
    @ObservedObject var model: MacViewerModel

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.localized("sidebar.title"))
                .font(.headline)
                .padding(10)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(model.filteredEntries, id: \.entry.id) { idx, entry in
                        Button {
                            model.selectEntry(at: idx)
                        } label: {
                            HStack(spacing: 6) {
                                Text(LogRedactor.sanitize(entry.id))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 4)
                                if let tags = model.entryTags[entry.id], !tags.isEmpty {
                                    Text("●")
                                        .font(.caption2)
                                        .foregroundColor(.accentColor)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(model.session.currentIndex == idx ? Color.accentColor.opacity(0.2) : Color.clear)
                            .cornerRadius(4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
            }
            if case .singleFile = model.session.accessMode {
                Divider()
                Button(model.localized("menu.grantFolder")) {
                    model.grantParentFolderFromPanel()
                }
                .padding(8)
            }
        }
    }
}

/// Wrapped bilingual Settings & About view (`480 pt`, single outer container width,
/// full-width About section outside `Form` so left labels and right text never clip).
public struct SettingsView: View {
    @ObservedObject var model: MacViewerModel

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("\(model.localized("settings.maxPixels")): \(model.settings.maxPixelMegapixels)")
                    Spacer()
                    Stepper(
                        "",
                        value: Binding(
                            get: { model.settings.maxPixelMegapixels },
                            set: { model.updateSettings(maxPixelMegapixels: $0, slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: model.settings.locale) }
                        ),
                        in: AppSettings.minMegapixels...AppSettings.maxMegapixels,
                        step: 10
                    )
                    .labelsHidden()
                }

                HStack {
                    Text("\(model.localized("settings.slideshowInterval")): \(String(format: "%.1f", model.settings.slideshowIntervalSeconds))")
                    Spacer()
                    Stepper(
                        "",
                        value: Binding(
                            get: { model.settings.slideshowIntervalSeconds },
                            set: { model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels, slideshowIntervalSeconds: $0, locale: model.settings.locale) }
                        ),
                        in: AppSettings.minSlideshowInterval...AppSettings.maxSlideshowInterval,
                        step: 0.5
                    )
                    .labelsHidden()
                }

                HStack {
                    Text(model.localized("settings.transitionEffect"))
                    Spacer()
                    Picker(
                        "",
                        selection: Binding(
                            get: { model.settings.slideshowTransitionEffect },
                            set: { model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels, slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: model.settings.locale, slideshowTransitionEffect: $0) }
                        )
                    ) {
                        ForEach(SlideshowTransitionEffect.allCases, id: \.self) { effect in
                            Text(model.localized("transition.\(effect.rawValue)")).tag(effect)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                HStack {
                    Text("\(model.localized("settings.transitionDuration")): \(String(format: "%.1f", model.settings.slideshowTransitionDurationSeconds))")
                    Spacer()
                    Stepper(
                        "",
                        value: Binding(
                            get: { model.settings.slideshowTransitionDurationSeconds },
                            set: { model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels, slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: model.settings.locale, slideshowTransitionDurationSeconds: $0) }
                        ),
                        in: SlideshowTransitionSettings.minDuration...SlideshowTransitionSettings.maxDuration,
                        step: 0.2
                    )
                    .labelsHidden()
                }

                HStack {
                    Text(model.localized("settings.thumbnailStripMode"))
                    Spacer()
                    Picker(
                        "",
                        selection: Binding(
                            get: { model.settings.thumbnailStripMode },
                            set: { model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels, slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: model.settings.locale, thumbnailStripMode: $0) }
                        )
                    ) {
                        ForEach(ThumbnailStripMode.allCases, id: \.self) { mode in
                            Text(model.localized("thumbnail.\(mode.rawValue)")).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                HStack {
                    Toggle(
                        model.localized("settings.confirmBeforeTrash"),
                        isOn: Binding(
                            get: { model.settings.confirmBeforeTrash },
                            set: { model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels, slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: model.settings.locale, confirmBeforeTrash: $0) }
                        )
                    )
                    .toggleStyle(.checkbox)
                    Spacer()
                }

                HStack {
                    Text(model.localized("settings.browserLayoutStyle"))
                    Spacer()
                    Picker(
                        "",
                        selection: Binding(
                            get: { model.settings.browserLayoutStyle },
                            set: { model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels, slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: model.settings.locale, browserLayoutStyle: $0) }
                        )
                    ) {
                        ForEach(BrowserLayoutStyle.allCases, id: \.self) { style in
                            Text(model.localized("browser.\(style.rawValue)")).tag(style)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                HStack {
                    Toggle(
                        model.localized("settings.recursiveSubfolders"),
                        isOn: Binding(
                            get: { model.settings.recursiveSubfoldersEnabled },
                            set: { model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels, slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: model.settings.locale, recursiveSubfoldersEnabled: $0) }
                        )
                    )
                    .toggleStyle(.checkbox)
                    Spacer()
                }

                HStack {
                    Toggle(
                        model.localized("settings.hdrDisplay"),
                        isOn: Binding(
                            get: { model.settings.hdrDisplayEnabled },
                            set: { model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels, slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: model.settings.locale, hdrDisplayEnabled: $0) }
                        )
                    )
                    .toggleStyle(.checkbox)
                    Spacer()
                }

                HStack {
                    Toggle(
                        model.localized("settings.videoAutoplay"),
                        isOn: Binding(
                            get: { model.settings.videoAutoplayEnabled },
                            set: { model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels, slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: model.settings.locale, videoAutoplayEnabled: $0) }
                        )
                    )
                    .toggleStyle(.checkbox)
                    Spacer()
                }

                HStack {
                    Toggle(
                        model.localized("settings.videoMuted"),
                        isOn: Binding(
                            get: { model.settings.videoMutedByDefault },
                            set: { model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels, slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: model.settings.locale, videoMutedByDefault: $0) }
                        )
                    )
                    .toggleStyle(.checkbox)
                    Spacer()
                }

                HStack {
                    Toggle(
                        model.localized("settings.videoLoop"),
                        isOn: Binding(
                            get: { model.settings.videoLoopEnabled },
                            set: { model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels, slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: model.settings.locale, videoLoopEnabled: $0) }
                        )
                    )
                    .toggleStyle(.checkbox)
                    Spacer()
                }

                HStack {
                    Text(model.localized("settings.naturalSortMode"))
                    Spacer()
                    Picker(
                        "",
                        selection: Binding(
                            get: { model.settings.naturalSortMode },
                            set: { model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels, slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: model.settings.locale, naturalSortMode: $0) }
                        )
                    ) {
                        ForEach(NaturalSortMode.allCases, id: \.self) { mode in
                            Text(model.localized("sort.\(mode.rawValue)")).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                Divider()
                GallerySettingsSection(model: model)
                Divider()
                MouseSettingsSection(model: model)
                Divider()

                HStack {
                    Text(model.localized("settings.language"))
                    Spacer()
                    Picker(
                        "",
                        selection: Binding(
                            get: { model.settings.locale },
                            set: { model.updateSettings(maxPixelMegapixels: model.settings.maxPixelMegapixels, slideshowIntervalSeconds: model.settings.slideshowIntervalSeconds, locale: $0) }
                        )
                    ) {
                        Text(model.localized("settings.localeSystem")).tag(AppLocale.system)
                        Text("한국어").tag(AppLocale.ko)
                        Text("English").tag(AppLocale.en)
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text(model.localized("about.license"))
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(model.localized("about.adHocBookmark"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Link(
                    model.localized("about.sourceLink"),
                    destination: URL(string: "https://github.com/Ezenitac-AiService/ImageViewer")!
                )
                .padding(.top, 2)
            }
        }
        .padding(20)
        .frame(width: 480, alignment: .leading)
    }
}
