import AppKit
import Combine
import CoreGraphics
import Foundation
import ImageViewerCore
import SwiftUI
import UniformTypeIdentifiers

/// Main actor view model coordinating viewer session, settings, bookmarks,
/// cancellable background decoding, EXIF orientation, rotation, drag-and-drop,
/// Info HUD, sidebar, and live slideshow transitions (`008-core-viewer-ux`).
@MainActor
public final class MacViewerModel: ObservableObject {
    @Published public var session: ViewerSession {
        didSet { syncShownPlaceForArchiveTransition(from: oldValue.accessMode) }
    }

    /// Keeps `shownPlace` consistent when `ArchiveOpeningController` switches `session.accessMode`
    /// to `.archive` without directly updating `shownPlace` (`027` T009).
    private func syncShownPlaceForArchiveTransition(from previousMode: AccessMode) {
        guard case .archive(let url, _) = session.accessMode, let shown = shownPlace else { return }
        let normalized = ContainerLocation.normalizeCanonicalPath(url.path)
        guard shown.path != normalized else { return }
        let parent = ContainerLocation.normalizeCanonicalPath(url.deletingLastPathComponent().path)
        if case .folder = previousMode, shown.path == parent {
            shownPlace = ShownPlace(
                url: URL(fileURLWithPath: FolderChange.join(shown.path, url.lastPathComponent), isDirectory: false),
                root: shown.root,
                isWritable: false
            )
        } else if case .archive = previousMode {
            let shownParent = ContainerLocation.normalizeCanonicalPath(shown.url.deletingLastPathComponent().path)
            if shownParent == parent {
                shownPlace = ShownPlace(
                    url: URL(fileURLWithPath: FolderChange.join(shownParent, url.lastPathComponent), isDirectory: false),
                    root: shown.root,
                    isWritable: false
                )
            } else {
                shownPlace = nil
            }
        } else {
            shownPlace = nil
        }
    }
    /// Identifies this window or tab for the file-operation lock and change notices (`019`).
    public let id = UUID()
    /// What this window shares with the others (`019`).
    let context: ViewerAppContext
    /// The window that shows this session.
    weak var window: NSWindow?
    /// This window's own share of the settings (`019`, FR-001).
    @Published var viewOptions: SessionViewOptions
    /// The app's settings with this window's own options laid over them. Setting it changes memory
    /// only; `context.settings.save()` writes the file.
    public var settings: AppSettings {
        get { viewOptions.overlay(on: context.settings.settings) }
        set { context.settings.assign(newValue, from: self) }
    }
    @Published public var currentImage: CGImage?
    @Published public var currentSurface: IsolatedDecodedFrame? {
        // A recognition belongs to one displayed picture (`019` FR-015).
        didSet { if currentSurface?.metadata.generationID != oldValue?.metadata.generationID { endRecognition() } }
    }
    /// `020` two-page spread partner page state and viewport tracking.
    @Published public var secondaryImage: CGImage?
    @Published public var secondarySurface: IsolatedDecodedFrame?
    @Published public var secondaryEntryID: String?
    @Published public var spreadViewportSize: CGSize = .zero
    public var knownSpreadMetadata: [String: ImageMetadata] = [:]
    var lastSpreadDecodeToken: UInt64 = 0
    var spreadPartnerDecodeTask: Task<Void, Never>?
    /// Active display color/EDR capability snapshot (`029`, updated live by `DisplayCapabilityMonitor`).
    @Published public var displayCapability: DisplayCapabilitySnapshot = .sdrDefault
    /// Monotonic counter incremented on display/profile changes to force immediate canvas redraws.
    @Published public var displayChangeRevision: Int = 0
    /// Tracks whether the active `currentSurface`/`secondarySurface` were requested with `decodeToHDR`.
    var lastDecodedToHDR: Bool?
    /// Whether full-frame decoding should request HDR (`kCGImageSourceDecodeToHDR`).
    public var shouldDecodeToHDR: Bool {
        settings.hdrDisplayEnabled && displayCapability.supportsHDR
    }

    public func updateDisplayCapability(_ snapshot: DisplayCapabilitySnapshot) {
        let previousDecodeToHDR = shouldDecodeToHDR
        displayCapability = snapshot
        displayChangeRevision &+= 1
        handleDynamicRangePreferenceChange(previousDecodeToHDR: previousDecodeToHDR)
    }
    /// Recognizing text in the displayed picture (`019` data-model §4).
    @Published var recognition: RecognitionState = .idle
    /// What is selected in the recognized text.
    @Published var recognitionSelection: ImageViewerCore.TextSelection?
    /// Which of the found QR codes is shown.
    @Published var chosenCodeIndex = 0
    /// The question before an address opens in the browser.
    @Published var addressConfirmation: AddressConfirmation?
    var recognitionTask: Task<Void, Never>?
    var recognitionProgress: Task<Void, any Error>?
    var recognitionKind = RecognitionKind.text
    var recognitionDelays = RecognitionDelays()
    @Published public var currentInfo: ImageInfoSnapshot?
    @Published var diagnostic: LocalizedMessage? {
        didSet { messageDidChange(from: oldValue) }
    }
    var messageBar = MessageBarState()
    /// `currentSurface` shows the current item, not the one before, which stays until the next one is decoded (`019` T172).
    var isPictureOfCurrentItem = false
    /// `Space` then presses the button of the message bar, not the menu item Slideshow.
    @Published var isMessageButtonFocused = false
    /// `diagnostic` in the current language. The app itself sets `diagnostic`.
    public var diagnosticMessage: String? {
        get { diagnostic?.text(in: settings.locale) }
        set { diagnostic = newValue.map(LocalizedMessage.verbatim) }
    }
    @Published public var isFullscreen: Bool = false {
        didSet {
            if !isFullscreen {
                isTopHovering = false
                isTopToolbarHovering = false
                topChrome = .init()
            } else {
                followTopChrome()  // a new tab gets here with the pointer in the tab bar
            }
        }
    }
    @Published public var isTopHovering: Bool = false {
        didSet { if isTopHovering != oldValue { followTopChrome() } }
    }
    @Published public var isTopToolbarHovering: Bool = false
    /// Kept by `followTopChrome` while the toolbar is shown in fullscreen.
    @Published var topChrome = FullscreenTopChrome()
    var topChromeTask: Task<Void, Never>?
    /// Tests set their own.
    lazy var readTopChrome: @MainActor () -> FullscreenTopChrome? = { [weak self] in FullscreenTopChrome(window: self?.window) }
    public var shouldShowTopChrome: Bool {
        !isFullscreen || isTopHovering || isTopToolbarHovering || topChrome.isPointerAtTop || topChrome.covered > 0
    }
    @Published public var isBottomHovering: Bool = false
    @Published public var isDropTargeted: Bool = false
    @Published public var viewMode: BrowserViewMode = .singleImage {
        didSet {
            if viewMode != .singleImage {
                endRecognition()
                clearSpreadPartner()
            }
        }
    }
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
    public let batchRunner: BatchOperationRunner
    /// Unified single-item off-main-actor command tracking (`028` FR-005, FR-006, FR-008a).
    private var activeSingleCommandTask: Task<Void, Never>?
    private var activeSingleCommandGeneration: UInt64 = 0
    private var activeSingleCommandDepth = 0
    @Published public private(set) var isSingleCommandWaitingNoticeVisible = false
    /// `true` while any batch or single-item file command is running on this window/tab (`028` FR-008a).
    public var hasActiveFileCommand: Bool {
        batchRunner.isRunning || activeSingleCommandDepth > 0 || activeSingleCommandTask != nil || isFinishingOperation
    }
    /// Waits until both active batch and single-item file commands finish.
    public func waitForActiveFileCommand() async {
        while let task = activeSingleCommandTask {
            await task.value
            if activeSingleCommandTask == nil { break }
        }
        await batchRunner.waitUntilIdle()
    }
    func launchSingleCommand(_ work: @escaping @MainActor () async -> Void) {
        activeSingleCommandGeneration &+= 1
        let generation = activeSingleCommandGeneration
        let previous = activeSingleCommandTask
        activeSingleCommandTask = Task { @MainActor [weak self] in
            if let previous { await previous.value }
            guard let self else { return }
            await work()
            if self.activeSingleCommandGeneration == generation && self.activeSingleCommandDepth == 0 {
                self.activeSingleCommandTask = nil
            }
        }
    }
    func runSingleFileCommand<T: Sendable>(
        volumeKey: VolumeLockKey,
        _ operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        activeSingleCommandDepth += 1
        let noticeText = localized("fileCommand.waiting")
        let ticker = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, self.activeSingleCommandDepth > 0 else { return }
            self.isSingleCommandWaitingNoticeVisible = true
            BatchProgressOverlay.announce(noticeText)
        }
        defer {
            ticker.cancel()
            activeSingleCommandDepth = max(0, activeSingleCommandDepth - 1)
            if activeSingleCommandDepth == 0 {
                isSingleCommandWaitingNoticeVisible = false
            }
        }
        return try await context.fileCommandExecutor.run(volumeKey: volumeKey, operation)
    }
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
    /// The entry the Rename overlay is about, fixed when it opens. Never the current entry instead: that
    /// may be a neighbor by now (`019` T084).
    @Published var renameTarget: ImageEntry?
    @Published public var isRenamePresented: Bool = false {
        didSet { if isRenamePresented { noteNonBoundaryInput() } }
    }
    @Published public var renameBaseNameInput: String = ""
    @Published var renameFailure: LocalizedMessage?
    public var renameError: String? { renameFailure?.text(in: settings.locale) }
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
            if filter.text.isEmpty {
                key = ""  // folding 10,000 names takes about 200 ms, and only a text needs them
            } else if let cached = foldedNameCache[entry.id] ?? scanCoordinator.info(for: entry.id)?.searchKey {
                key = cached
            } else {
                key = BrowserItem.foldedSearchKey((entry.id as NSString).lastPathComponent)
                foldedNameCache[entry.id] = key
            }
            let matches = filter.matchesMedia(searchKey: key, isVideo: entry.mediaKind == .video, tags: fileTags(entry.id))
            return matches ? (idx, entry) : nil
        }
    }
    /// Keeps the destination of a Move accessible while `⌘Z` can still undo it.
    private var undoDestinationAccess: FolderAccessGrant?
    /// The operation that the Undo step reverses, and where its files are now (`019` T099, T100).
    private var undoOperation: OperationID?
    var undoFiles = WatchedFiles()
    /// Whether the list showed subfolders when the step was made: the step's list positions are of that list.
    private var isUndoListRecursive = false

    /// The complete Undo step, to keep it while the same location is opened again (`019` T098).
    struct UndoStep {
        fileprivate let action: UndoableActionRecord?
        fileprivate let operation: OperationID?
        fileprivate let files: WatchedFiles
        fileprivate let access: FolderAccessGrant?
        fileprivate let isListRecursive: Bool
    }

    var undoStep: UndoStep {
        get {
            UndoStep(action: lastUndoableAction, operation: undoOperation, files: undoFiles, access: undoDestinationAccess,
                     isListRecursive: isUndoListRecursive)
        }
        set {
            lastUndoableAction = newValue.action
            undoOperation = newValue.operation
            undoFiles = newValue.files
            undoDestinationAccess = newValue.access
            isUndoListRecursive = newValue.isListRecursive
        }
    }
    /// The files of the open Trash confirmation or New Folder prompt (`019` T099).
    var promptFiles = WatchedFiles()
    /// The files of a batch are in place, but the list does not show it yet.
    var isFinishingOperation = false
    /// The archive or folder that is being read while the window still shows something else (`019` T105, `027` T014).
    @Published var archiveOpening: ArchiveOpening?
    /// Waiting notice for a picture or video whose decode takes longer than `1 s` (`027` T055).
    @Published var decodeWaiting: DecodeWaitingNotice?
    var decodeNoticeTask: Task<Void, Never>?
    /// Waiting notice for the secondary spread page (`027` T055). Shown picture always takes priority.
    @Published var spreadPartnerWaiting: DecodeWaitingNotice?
    var spreadPartnerNoticeTask: Task<Void, Never>?
    /// Refresh waiting notice text (`027` T023/T055). Shown only when no opening or decode waiting notice is visible.
    @Published var refreshWaitingNotice: String?
    /// In-flight folder opening task, awaited by tests and helpers (`027` T013, T014).
    var folderOpeningTask: Task<OpeningOutcome, Never>?
    /// Generation token for external choices (`openSelectedURL`, `handleDroppedURLs`, `WindowCoordinator.open`).
    /// Ends earlier waiting immediately before kind lookup finishes (SC-002, `027` T017).
    var externalChoiceID = UUID()
    /// Generation token for async `takeAccess` calls so superseded starts stay balanced (`027` T017).
    private var accessRequestID = UUID()
    /// Keeps a restored tab's place while `showPlace` reads its folder asynchronously (`027` T014).
    var pendingRestoredPlace: ClosedTabRecord?
    var lostDetails: [LostDetails] = []
    /// The recursive mode the list still shows after the setting changed during a file operation.
    var deferredRecursiveListing: Bool?
    @Published public var pendingEncryptedArchiveURL: URL?
    @Published var archivePasswordFailure: LocalizedMessage?
    /// The archive whose password was wrong for the current item, until the prompt opens.
    var waitingPasswordURL: URL?
    public var archivePasswordError: String? { archivePasswordFailure?.text(in: settings.locale) }
    @Published public var archivePasswordInput: String = ""
    var activeArchivePassword: Data?
    private var isTrashInFlight: Bool = false
    public var isTrashConfirmationPresented: Bool { trashConfirmation != nil || batchTrashConfirmation != nil }
    public var isArchivePasswordPresented: Bool { pendingEncryptedArchiveURL != nil }
    public var isArchiveSession: Bool {
        if case .archive = session.accessMode { return true }
        return false
    }
    public let thumbnailCoordinator: ThumbnailCoordinator
    public let videoController = VideoPlayerController()
    public let webMController = WebMPlayerController()
    /// `022` `true` when the `.webm` overlay scrubber has keyboard focus (`C4`).
    @Published public var isWebMScrubberFocused: Bool = false
    public var isCurrentEntryWebM: Bool {
        session.currentEntry?.mediaKind == .video
            && session.currentEntry?.url.pathExtension.lowercased() == "webm"
    }
    public func seekActiveWebM(deltaSeconds: Double) {
        guard isCurrentEntryWebM else { return }
        webMController.seekDirectional(deltaSeconds: deltaSeconds, locale: settings.locale)
    }
    func teardownVideoControllers() {
        isWebMScrubberFocused = false
        videoController.teardown()
        webMController.teardown()
    }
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

    var settingsStore: SettingsPersisting { context.settings.store }
    let bookmarkStore: FolderBookmarkStoring
    let filePanel: FilePanelPresenting?
    let generationCoordinator = GenerationCoordinator()
    let isolatedDecoderClient: IsolatedDecoderClient
    let backgroundDecoderClient: IsolatedDecoderClient
    let archiveDecoderClient: IsolatedDecoderClient
    let trashOperator: TrashFileOperator
    let fileOrganizer: FileOrganizing
    let finderTagOperator: FinderTagging
    let clipboardPresenter: ClipboardAndFinderPresenting
    var addressOpener: any WebAddressOpening = SystemWebAddressOpener()
    /// Set while this window's folder or archive no longer exists.
    @Published public internal(set) var missingLocation: MissingLocation?
    /// Cached canonical location and writability of what this window shows (`027` T009).
    @Published public var shownPlace: ShownPlace?
    /// Cached mount table (`getfsstat` + `MNT_NOWAIT`) for disk-free volume identity checks (`027` T009).
    var mountedVolumes = MountedVolumes()
    /// Canonical path of the listed folder, kept because a removed folder cannot be resolved.
    var listedRootPath: String? { shownPlace?.path }
    var relistTask: Task<Void, Never>?
    var relistRequests = 0
    private var fileLockForwarder: AnyCancellable?
    private var fileDetailsForwarder: AnyCancellable?
    var decodeTask: Task<Void, Never>?
    private var slideshowTask: Task<Void, Never>?
    private(set) var activeAccess: FolderAccessGrant?
    /// The location that a new tab is going to show when it is first seen, or that could not be opened yet
    /// (`019` T048, T114).
    @Published var madeFor: ClosedTabRecord?
    /// `macOS` asked the app to open what this window or tab was made for, for example from Finder (`019` T164).
    @Published var wasOpenedByMacOS = false
    /// The check of that location that this tab waits for.
    var placeCheck: UUID?
    /// That check takes long enough to say so.
    @Published var isWaitingForPlace = false
    /// Opens tabs behind this one, in the given order; the window coordinator sets it (`019` FR-006).
    var openTabs: ([ClosedTabRecord]) -> Void = { _ in }
    /// Another tab of the window is in front (`019` FR-011).
    @Published var isTabHidden = false
    /// What a hidden tab goes on with when it is shown.
    var whileHidden = HiddenTabState()
    /// The folder may have changed while the tab was hidden.
    var isListStale = false
    /// The tab is shown, but its list is not current yet: file commands wait (FR-004).
    @Published var isCatchingUp = false
    public var activeSecurityScopedURL: URL? { activeAccess?.url }
    private var lastRandomTransition: SlideshowTransitionEffect?
    private var galleryChangeForwarder: AnyCancellable?
    private var webMChangeForwarder: AnyCancellable?
    private var batchStateForwarder: AnyCancellable?
    private var transitionSeed: UInt64 = 1

    public init(
        context: ViewerAppContext? = nil,
        settingsStore: @autoclosure () -> SettingsPersisting = SettingsStore(fileURL: SettingsStore.defaultContainerURL()),
        bookmarkStore: FolderBookmarkStoring = MacBookmarkStore(),
        filePanel: FilePanelPresenting? = nil,
        isolatedDecoderClient: IsolatedDecoderClient? = nil,
        backgroundDecoderClient: IsolatedDecoderClient? = nil,
        archiveDecoderClient: IsolatedDecoderClient? = nil,
        trashOperator: TrashFileOperator = SystemTrashFileOperator(),
        fileOrganizer: FileOrganizing = SystemFileOrganizer(),
        finderTagOperator: FinderTagging = SystemFinderTagOperator(),
        clipboardPresenter: ClipboardAndFinderPresenting? = nil,
        archiveQualifier: ArchiveQualifying? = nil,
        thumbnailCoordinator: ThumbnailCoordinator = ThumbnailCoordinator()
    ) {
        let context = context ?? ViewerAppContext(settingsStore: settingsStore())
        let interactiveClient = isolatedDecoderClient ?? IsolatedDecoderClient(
            placeReader: context.placeReader,
            readingClass: .chosen
        )
        let backgroundClient = backgroundDecoderClient ?? isolatedDecoderClient ?? IsolatedDecoderClient(
            placeReader: context.placeReader,
            readingClass: .background
        )
        let archiveClient = archiveDecoderClient ?? isolatedDecoderClient ?? IsolatedDecoderClient(
            placeReader: context.placeReader,
            readingClass: .chosen
        )
        self.thumbnailCoordinator = thumbnailCoordinator
        self.thumbnailCoordinator.configure(placeReader: context.placeReader, bookmark: nil)
        self.gallery = GalleryNavigationModel(
            qualifier: archiveQualifier ?? XPCArchiveQualifier(client: archiveClient)
        )
        self.scanCoordinator = ContainerScanCoordinator(client: backgroundClient, placeReader: context.placeReader)
        self.bookmarkStore = bookmarkStore
        self.filePanel = filePanel
        self.isolatedDecoderClient = interactiveClient
        self.backgroundDecoderClient = backgroundClient
        self.archiveDecoderClient = archiveClient
        self.trashOperator = trashOperator
        self.fileOrganizer = fileOrganizer
        self.finderTagOperator = finderTagOperator
        self.clipboardPresenter = clipboardPresenter ?? SystemClipboardAndFinderPresenter()
        let settings = context.settings.settings
        self.context = context
        self.batchRunner = BatchOperationRunner(fileCommandExecutor: context.fileCommandExecutor)
        self.viewOptions = SessionViewOptions(defaults: settings)
        self.hasPendingZoomClampNotice = context.settings.takeZoomClampNotice()
        self.gallery.locale = settings.locale
        self.session = ViewerSession(
            accessMode: .folder(rootURL: URL(fileURLWithPath: "/", isDirectory: true), bookmarkState: .none),
            slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
            localePreference: settings.locale
        )
        if let err = context.settings.loadError {
            self.diagnostic = .error(err)
        }
        if diagnostic != nil {
            messageDidChange()  // an initializer does not observe its own changes
            messageBar.settingsError = messageBar.id
        }
        context.settings.register(self)
        // Menus and overlays read `batchRunner.isRunning` through this model (FR-015b, FR-019).
        batchStateForwarder = batchRunner.$state
            .map(\.isRunning)
            .removeDuplicates()
            .sink { [weak self] _ in self?.objectWillChange.send() }
        fileLockForwarder = context.fileLock.$owners.dropFirst().sink { [weak self] _ in self?.objectWillChange.send() }
        // The tag filter, the sidebar, and the Info HUD show tags that the scan has read (`019` T109).
        fileDetailsForwarder = scanCoordinator.$mediaInfo.dropFirst().sink { [weak self] _ in self?.objectWillChange.send() }
        // Menu enablement (Back/Forward) observes the viewer model only.
        galleryChangeForwarder = gallery.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        // WebM playback state/frames/overlay updates must immediately invalidate dependent views (`022` PR 3, `Failure 1`).
        webMChangeForwarder = webMController.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    public static func filterLaunchArguments(_ args: [String]) -> [String] {
        args.filter { !$0.hasPrefix("-psn_") }
    }

    /// Extension-only fallback when the volume has not reported an item's kind within `200 ms` (`027` FR-005).
    /// Names with archive, video, or image endings never count as folders while the kind is unknown.
    public static func fallbackItemKind(for url: URL) -> DiskItemKind {
        let ext = url.pathExtension.lowercased()
        if DirectoryEnumerator.archiveExtensions.contains(ext) {
            return .archive
        }
        if DirectoryEnumerator.videoExtensions.contains(ext) {
            return .video
        }
        if DirectoryEnumerator.candidateExtensions.contains(ext) {
            return .image
        }
        return .folder
    }

    /// Opens an item whose kind has already been looked up (or fallen back by name) (`027` T017).
    func openResolvedURL(_ url: URL, kind: DiskItemKind, acquireSecurityScope: Bool) {
        switch kind {
        case .folder:
            openFolder(url: url, persistBookmark: true, acquireSecurityScope: acquireSecurityScope)
        case .archive:
            openArchive(url: url, acquireSecurityScope: acquireSecurityScope)
        case .video:
            openSingleVideo(url: url, acquireSecurityScope: acquireSecurityScope)
        case .image, .unsupported:
            openSingleFile(url: url, acquireSecurityScope: acquireSecurityScope)
        }
    }

    public func openSelectedURL(_ url: URL, acquireSecurityScope: Bool = true) {
        // SC-002: any choice from outside ends earlier waiting immediately before its own kind is known.
        cancelActiveOpening()
        let choiceID = UUID()
        externalChoiceID = choiceID
        let access = context.placeReader.access
        Task { @MainActor [weak self] in
            let results = await lookUpExternalItems([url], access: access)
            guard let self, self.externalChoiceID == choiceID else { return }
            let kind: DiskItemKind = switch results.first {
            case .exists(let foundKind, _):
                foundKind
            case .missing, .unknown, nil:
                Self.fallbackItemKind(for: url)
            }
            self.openResolvedURL(url, kind: kind, acquireSecurityScope: acquireSecurityScope)
        }
    }

    /// Containers never change under a running batch (`018` T071).
    func refuseWhileBatchRuns() -> Bool {
        guard batchRunner.isRunning || isFinishingOperation else { return false }
        diagnostic = .key("batch.busy")
        return true
    }

    public func openSingleVideo(url: URL, acquireSecurityScope: Bool = false, keepsAccess: Bool = false) {
        guard !refuseWhileBatchRuns() else { return }
        closeFilePrompts()
        cancelActiveOpening()  // the last opening wins
        stopSlideshow()
        teardownVideoControllers()
        // A file that returns keeps its access: a renamed URL could not claim it again.
        if !keepsAccess {
            takeAccess(to: acquireSecurityScope ? url : nil)
            activePlaceAccess = nil
        }
        if activePlaceAccess == nil { retainSingleFilePlaceAccess(for: url) }
        leavePlace()
        forgetDetails()
        let parent = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(url.deletingLastPathComponent().path), isDirectory: true)
        shownPlace = ShownPlace(url: parent, root: parent, isWritable: false)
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
        showNoPicture()
        setUndoableAction(nil)
        pictureWillLoad(session.currentEntry, opensByUser: true)
        if url.pathExtension.lowercased() == "webm" {
            webMController.onFailureAnnouncement = { [weak self] msg in
                self?.gallery.announce(msg, .high)
            }
            webMController.load(
                url: url,
                autoplay: settings.videoAutoplayEnabled && !hasOpenPrompt,
                loop: settings.videoLoopEnabled,
                isHidden: isTabHidden,
                locale: settings.locale
            ) { [weak self] result in
                guard let self else { return }
                switch result {
                case .success:
                    self.pictureDidLoad(error: nil, opensByUser: true)
                case .failure(let failure):
                    self.pictureDidLoad(
                        error: WebMPlayerController.localizedErrorMessage(for: failure),
                        opensByUser: true
                    )
                }
            }
            return
        }
        videoController.setHDRDisplayAllowed(shouldDecodeToHDR)
        videoController.load(
            url: url,
            autoplay: settings.videoAutoplayEnabled && !hasOpenPrompt,
            muted: settings.videoMutedByDefault,
            loop: settings.videoLoopEnabled,
            placeReader: context.placeReader,
            bookmark: (activePlaceAccess ?? activeAccess?.placeAccess)?.forReader,
            isHidden: isTabHidden
        ) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                self.pictureDidLoad(error: nil, opensByUser: true)
            case .failure(let error):
                self.pictureDidLoad(error: VideoPlayerController.errorMessage(for: error), opensByUser: true)
            }
        }
    }

    public func toggleSpaceAction() {
        guard !hasOpenPrompt else { return }
        if isCurrentEntryWebM {
            webMController.togglePlayPause(locale: settings.locale)
        } else if session.currentEntry?.mediaKind == .video {
            videoController.togglePlayPause()
        } else {
            toggleSlideshow()
        }
    }

    public func openSingleFile(url: URL, acquireSecurityScope: Bool = false, keepsAccess: Bool = false) {
        guard !refuseWhileBatchRuns() else { return }
        closeFilePrompts()
        cancelActiveOpening()  // the last opening wins
        stopSlideshow()
        teardownVideoControllers()
        // A file that returns keeps its access: a renamed URL could not claim it again.
        if !keepsAccess {
            takeAccess(to: acquireSecurityScope ? url : nil)
            activePlaceAccess = nil
        }
        if activePlaceAccess == nil { retainSingleFilePlaceAccess(for: url) }
        leavePlace()
        forgetDetails()
        let parent = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(url.deletingLastPathComponent().path), isDirectory: true)
        shownPlace = ShownPlace(url: parent, root: parent, isWritable: false)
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
        setUndoableAction(nil)
        scheduleDecode(url: url, isSlideshowAdvance: false)
    }

    /// Creates and retains `PlaceAccess` off the main actor for a single file or video tab
    /// so quitting saves its bookmark without calling `createBookmark` during quit (`027` T058).
    private func retainSingleFilePlaceAccess(for url: URL) {
        let readerAccess = context.placeReader.access
        let store = bookmarkStore
        let access = activeAccess
        Task { @MainActor [weak self] in
            guard let placeAccess = try? await PlaceAccess.make(
                for: url,
                createPlain: { try readerAccess.plainBookmark($0) },
                createSaved: { try store.createBookmark(for: $0) }
            ) else { return }
            guard let self, case .singleFile(let current) = self.session.accessMode, current == url else { return }
            access?.setPlaceAccess(placeAccess)
            self.activePlaceAccess = placeAccess
        }
    }

    /// Starts opening `url` asynchronously via `PlaceReader` (`027` T014).
    /// Returns whether the opening was started (false only if refused while a batch runs).
    /// Until reading finishes, the window keeps its shown content, access, history, and saved bookmark.
    @discardableResult
    public func openFolder(
        url: URL,
        persistBookmark: Bool = true,
        acquireSecurityScope: Bool = false,
        authorizedParentRoot: URL? = nil,
        landing: BoundaryLandingPosition = .first,
        selectedItemID: String? = nil
    ) -> Bool {
        guard let id = beginPlaceOpening(url: url, kind: .folder) else { return false }
        let task = Task { @MainActor [weak self] () -> OpeningOutcome in
            guard let self else { return .givenUp }
            return await self.readFolder(
                id,
                url: url,
                persistBookmark: persistBookmark,
                acquireSecurityScope: acquireSecurityScope,
                authorizedParentRoot: authorizedParentRoot,
                landing: landing,
                selectedItemID: selectedItemID
            )
        }
        folderOpeningTask = task
        return true
    }

    /// Handles dropped URLs strictly: local `isFileURL` only, capped at 64 items.
    /// Looks at up to `8` items at a time for at most `200 ms` together off the main actor,
    /// opening the first existing or unanswered item and skipping missing ones (`FR-003`, `027` C1/T017).
    public func handleDroppedURLs(_ urls: [URL]) -> Bool {
        let capped = Array(urls.prefix(64).filter(\.isFileURL))
        guard !capped.isEmpty else {
            diagnostic = .error(.unsupportedFormat)
            return false
        }
        // SC-002: a choice from outside ends earlier waiting immediately before its own kind is known.
        cancelActiveOpening()
        let choiceID = UUID()
        externalChoiceID = choiceID
        let access = context.placeReader.access
        Task { @MainActor [weak self] in
            let results = await lookUpExternalItems(capped, access: access)
            guard let self, self.externalChoiceID == choiceID else { return }
            for (index, candidate) in capped.enumerated() {
                switch results[index] {
                case .missing:
                    continue
                case .exists(let kind, _):
                    self.openResolvedURL(candidate, kind: kind, acquireSecurityScope: true)
                    return
                case .unknown:
                    let fallback = Self.fallbackItemKind(for: candidate)
                    self.openResolvedURL(candidate, kind: fallback, acquireSecurityScope: true)
                    return
                }
            }
            self.diagnostic = .error(.unsupportedFormat)
        }
        return true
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
        guard !hasOpenPrompt else { return }
        guard session.nextImage(), let entry = session.currentEntry else { return }
        scheduleDecode(url: entry.url, isSlideshowAdvance: isSlideshowAdvance)
    }

    public func previousImage() {
        guard !hasOpenPrompt else { return }
        guard session.previousImage(), let entry = session.currentEntry else { return }
        scheduleDecode(url: entry.url, isSlideshowAdvance: false)
    }

    public func selectEntry(at index: Int) {
        guard !hasOpenPrompt else { return }
        guard session.selectIndex(index), let entry = session.currentEntry else { return }
        scheduleDecode(url: entry.url, isSlideshowAdvance: false)
    }

    public func zoomBy(factor: Double) {
        guard !hasOpenPrompt else { return }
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
        guard !hasOpenPrompt else { return }
        session.fitToWindow()
        refreshInfoZoom()
        recordUserTransformForLocks()
    }

    public func actualSize() {
        guard !hasOpenPrompt else { return }
        session.actualSize()
        refreshInfoZoom()
        recordUserTransformForLocks()
    }

    public func rotateClockwise() {
        guard !hasOpenPrompt else { return }
        session.rotateClockwise()
        recordUserTransformForLocks()
        syncSpreadPartnerDecode()  // a page that is wide now stands alone
    }

    public func rotateCounterClockwise() {
        guard !hasOpenPrompt else { return }
        session.rotateCounterClockwise()
        recordUserTransformForLocks()
        syncSpreadPartnerDecode()
    }

    public func toggleInfoHUD() {
        guard !hasOpenPrompt else { return }
        session.isInfoHUDVisible.toggle()
    }

    public func toggleSidebar() {
        guard !hasOpenPrompt else { return }
        session.isSidebarVisible.toggle()
    }

    public func cycleThumbnailStripMode() {
        guard !hasOpenPrompt else { return }
        let next = settings.thumbnailStripMode.nextMode()
        updateSettings(
            maxPixelMegapixels: settings.maxPixelMegapixels,
            slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
            locale: settings.locale,
            thumbnailStripMode: next
        )
    }

    public func toggleBrowserMode() {
        guard !hasOpenPrompt else { return }
        viewMode = (viewMode == .singleImage) ? .browser : .singleImage
    }

    public func toggleHDRDisplay() {
        guard !hasOpenPrompt else { return }
        let previousDecodeToHDR = shouldDecodeToHDR
        updateSettings(
            maxPixelMegapixels: settings.maxPixelMegapixels,
            slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
            locale: settings.locale,
            hdrDisplayEnabled: !settings.hdrDisplayEnabled
        )
        handleDynamicRangePreferenceChange(previousDecodeToHDR: previousDecodeToHDR)
    }

    func handleDynamicRangePreferenceChange(previousDecodeToHDR: Bool) {
        let newDecodeToHDR = shouldDecodeToHDR
        videoController.setHDRDisplayAllowed(newDecodeToHDR)
        guard previousDecodeToHDR != newDecodeToHDR else { return }
        let currentIsGainMap = (currentSurface?.metadata.colorProfile?.dynamicRange == .hdrGainMap)
        let secondaryIsGainMap = (secondarySurface?.metadata.colorProfile?.dynamicRange == .hdrGainMap)
        if currentIsGainMap || secondaryIsGainMap {
            whileHidden.preview = nil
            secondaryEntryID = nil
            if currentIsGainMap, let entry = session.currentEntry {
                scheduleDecode(url: entry.url, isSlideshowAdvance: false, keepsMessage: true, isNewImage: false)
            } else if secondaryIsGainMap {
                syncSpreadPartnerDecode(generationToken: lastSpreadDecodeToken)
            }
        }
    }

    public func openEntryFromBrowser(at index: Int) {
        guard !hasOpenPrompt else { return }
        guard session.selectIndex(index), let entry = session.currentEntry else { return }
        viewMode = .singleImage
        scheduleDecode(url: entry.url, isSlideshowAdvance: false)
    }

    public func navigateSiblingFolder(direction: FolderNavigationDirection) {
        guard !hasOpenPrompt else { return }
        guard case .folder(let currentRoot, _) = session.accessMode,
              let authRoot = authorizedParentRootURL,
              let target = SiblingFolderNavigator.adjacentImageFolder(
                  from: currentRoot,
                  insideAuthorizedRoot: authRoot,
                  direction: direction,
                  sortMode: settings.naturalSortMode
              ) else {
            diagnostic = .key("error.folderJumpNeedsParent")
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
        waitingPasswordURL = nil
        archivePasswordFailure = nil
    }

    public func submitArchivePassword(_ password: String) {
        let data = Data(password.utf8.prefix(ZipArchiveReader.maxPasswordBytes))
        activeArchivePassword = data
        thumbnailCoordinator.activeArchivePasswordData = data
        pendingEncryptedArchiveURL = nil
        archivePasswordFailure = nil
        commitPendingArchiveHistory()
        if let first = session.currentEntry {
            scheduleDecode(url: first.url, isSlideshowAdvance: false)
        }
        let failedIDs = Set(thumbnailCoordinator.clearFailedStates())
        if !failedIDs.isEmpty {
            for entry in session.entries where failedIDs.contains(entry.id) {
                thumbnailCoordinator.requestThumbnail(for: entry)
            }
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
        guard !isBrowserInputBlocked, !isTrashInFlight, !refuseWhileOthersWork() else { return }
        // In-archive entries are strictly read-only (`012-archive-viewer`, `FR-007`, `Z3`).
        if isArchiveSession {
            diagnostic = .key("error.archiveReadOnly")
            return
        }
        guard let entry = session.currentEntry else { return }
        // Stop slideshow immediately to prevent background index changes (`E1`).
        stopSlideshow()
        let captured = TrashConfirmationState(
            entryID: entry.id,
            url: entry.url,
            focusedButton: .cancel,
            rememberChoice: false
        )
        if settings.confirmBeforeTrash {
            makeWayForPrompt()
            teardownVideoControllers()
            promptFiles = WatchedFiles([entry.url], knownFolders: knownCanonicalFolders)
            trashConfirmation = captured
        } else {
            teardownVideoControllers()
            launchSingleCommand { [weak self] in
                await self?.executeMoveToTrashAsync(target: captured, persistRememberChoice: false)
                self?.restoreTornDownVideoIfCurrent(captured.entryID)  // when nothing was moved
            }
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
        let askedAbout = trashConfirmation?.entryID
        trashConfirmation = nil
        if let askedAbout { restoreTornDownVideoIfCurrent(askedAbout) }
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
        launchSingleCommand { [weak self] in
            await self?.confirmMoveToTrashAsync()
        }
    }

    public func confirmMoveToTrashAsync() async {
        guard let state = trashConfirmation, !isTrashInFlight else { return }
        let persistSuppress = state.rememberChoice
        trashConfirmation = nil
        defer { restoreTornDownVideoIfCurrent(state.entryID) }  // when nothing was moved
        guard !refuseWhileOthersWork() else { return }
        // Another file may have the name by now (Constitution VII).
        guard promptFiles.paths == [state.url.path], promptFiles.areAllPresent else {
            diagnostic = .key("error.trashMissing")
            return
        }
        await executeMoveToTrashAsync(target: state, persistRememberChoice: persistSuppress)
    }

    public func undoLastTrash() {
        undoLastAction()
    }

    public func undoLastAction() {
        // Multi-item Undo starts `batchRunner.begin(.undo)` immediately so callers (tests/menus/quit)
        // observe `batchRunner.isRunning == true` without an extra Task hop.
        if !isBrowserInputBlocked, missingLocation == nil, let action = lastUndoableAction {
            switch action {
            case .batch, .groupIntoFolder, .containerTrash, .containerMove:
                if beginFileOperation(on: undoLockKeys(for: action)) {
                    undoMultiItemRecord(action)
                }
                return
            default:
                break
            }
        }
        launchSingleCommand { [weak self] in
            await self?.undoLastActionAsync()
        }
    }

    public func undoLastActionAsync() async {
        guard !isBrowserInputBlocked, missingLocation == nil, let action = lastUndoableAction else { return }
        let lockKeys = undoLockKeys(for: action)
        guard beginFileOperation(on: lockKeys) else { return }
        // Another file may have the name by now. A step about one file waits until that file is back.
        if action.itemCount == 1, !undoFiles.areAllPresent {
            diagnostic = .key("error.trashMissing")
            return endFileOperation()
        }
        switch action {
        case .batch, .groupIntoFolder, .containerTrash, .containerMove:
            await undoMultiItemRecordAsync(action)  // ends the operation when its files are back
            return
        default:
            break
        }
        defer { endFileOperation() }
        let primaryKey = lockKeys.first ?? .unknownFallback
        switch action {
        case .trash(let entry, let originalIndex, let originalURL, let trashedURL, let isSingleFileMode):
            if isSingleFileMode {
                diagnostic = .key("error.trashUndoFinder")
                return
            }
            let trash = trashOperator
            do {
                try await runSingleFileCommand(volumeKey: primaryKey) {
                    try trash.restoreFromTrash(at: trashedURL, to: originalURL)
                }
                showRestored(entry, at: originalIndex)
                publishChange(added: [originalURL], undoes: undoOperation)
                setUndoableAction(nil)
                diagnostic = nil
            } catch FileCommandError.timedOutUnverified {
                setUndoableAction(nil)
                diagnostic = .key("fileCommand.timedOutUnverified")
            } catch FileCommandError.tooManyWaiting {
                setUndoableAction(nil)
                diagnostic = .key("fileCommand.tooManyWaiting")
            } catch let err as TrashDeletionError {
                diagnostic = .trash(err)
            } catch {
                diagnostic = .key("error.trashUndoFinder")
            }

        case .rename(let oldEntryID, let originalURL, let renamedURL):
            let listed = session.entries.first { $0.url == renamedURL }
            let newEntryID = listed?.id ?? renamedURL.lastPathComponent
            let isCurrent = listed != nil && listed?.id == session.currentEntry?.id
            if isCurrent { decodeTask?.cancel() }
            let organizer = fileOrganizer
            do {
                try await runSingleFileCommand(volumeKey: primaryKey) {
                    try organizer.renameItem(at: renamedURL, to: originalURL)
                }
                publishChange(renamed: [renamedURL: originalURL], undoes: undoOperation)
                if let restoredEntry = listed?.relocated(to: originalURL) {
                    thumbnailCoordinator.purgeThumbnail(for: newEntryID)
                    session.replaceEntry(id: newEntryID, with: restoredEntry)
                    followRename(from: newEntryID, to: oldEntryID)
                    followOwnSingleFile(from: renamedURL, to: originalURL)
                    if isCurrent { scheduleDecode(url: originalURL, isSlideshowAdvance: false) }
                }
                setUndoableAction(nil)
                diagnostic = nil
            } catch FileCommandError.timedOutUnverified {
                setUndoableAction(nil)
                diagnostic = .key("fileCommand.timedOutUnverified")
                resumePicture()
            } catch FileCommandError.tooManyWaiting {
                setUndoableAction(nil)
                diagnostic = .key("fileCommand.tooManyWaiting")
                resumePicture()
            } catch let err as FileOrganizationError {
                diagnostic = .organize(err)
                resumePicture()
            } catch {
                diagnostic = .key("error.organizeFailed")
                resumePicture()
            }

        case .move(let entry, let originalIndex, let originalURL, let movedURL):
            let organizer = fileOrganizer
            do {
                try await runSingleFileCommand(volumeKey: primaryKey) {
                    try organizer.moveItem(at: movedURL, to: originalURL)
                }
                removeLeftEntries(publishChange(removed: [movedURL], added: [originalURL], undoes: undoOperation))
                showRestored(entry, at: originalIndex)
                setUndoableAction(nil)
                diagnostic = nil
            } catch FileCommandError.timedOutUnverified {
                setUndoableAction(nil)
                diagnostic = .key("fileCommand.timedOutUnverified")
            } catch FileCommandError.tooManyWaiting {
                setUndoableAction(nil)
                diagnostic = .key("fileCommand.tooManyWaiting")
            } catch let err as FileOrganizationError {
                diagnostic = .organize(err)
            } catch {
                diagnostic = .key("error.organizeFailed")
            }

        case .batch, .groupIntoFolder, .containerTrash, .containerMove:
            break
        }
    }

    private func undoLockKeys(for action: UndoableActionRecord) -> [VolumeLockKey] {
        switch action {
        case .trash(_, _, let originalURL, _, _), .containerTrash(let originalURL, _):
            return [volumeLockKey(for: originalURL)]
        case .rename(_, let originalURL, let renamedURL):
            return [volumeLockKey(for: originalURL), volumeLockKey(for: renamedURL)]
        case .move(_, _, let originalURL, let movedURL), .containerMove(let originalURL, let movedURL):
            return [volumeLockKey(for: originalURL), volumeLockKey(for: movedURL)]
        case .groupIntoFolder(let folderURL, _):
            return [volumeLockKey(for: folderURL)]
        case .batch(let records):
            let folders = Set(records.flatMap(\.presentURLs).map { $0.deletingLastPathComponent() })
            return folders.isEmpty ? [activeVolumeLockKey] : folders.map { volumeLockKey(for: $0) }
        }
    }

    /// Partial Undo (`018` follow-up Q3: A): restores every restorable item, never overwrites,
    /// never re-trashes, reports the failed count and the first three names, and clears the slot.
    /// The files are restored off the main actor and the session changes once (T081, FR-015b).
    private func undoMultiItemRecord(_ action: UndoableActionRecord) {
        let (records, groupFolder) = Self.multiItemUndoPlan(for: action)
        guard batchRunner.begin(.undo, total: records.count) else { return endFileOperation() }
        decodeTask?.cancel()
        Task { await performMultiItemUndo(action, records: records, groupFolder: groupFolder) }
    }

    private func undoMultiItemRecordAsync(_ action: UndoableActionRecord) async {
        let (records, groupFolder) = Self.multiItemUndoPlan(for: action)
        guard batchRunner.begin(.undo, total: records.count) else { return endFileOperation() }
        decodeTask?.cancel()
        await performMultiItemUndo(action, records: records, groupFolder: groupFolder)
    }

    private static func multiItemUndoPlan(for action: UndoableActionRecord) -> ([UndoableActionRecord], URL?) {
        if case .groupIntoFolder(let folderURL, let moves) = action {
            let records: [UndoableActionRecord] = moves.reversed().map {
                .move(entry: $0.entry, originalIndex: $0.originalIndex, originalURL: $0.originalURL, movedURL: $0.movedURL)
            }
            return (records, folderURL)
        }
        return (action.undoReplayOrder, nil)
    }

    private func performMultiItemUndo(_ action: UndoableActionRecord, records: [UndoableActionRecord], groupFolder: URL?) async {
        let trash = trashOperator
        let organizer = fileOrganizer
        let (present, operation) = (undoFiles.present, undoOperation)
        let results = await batchRunner.performAll(records, prepare: { _ in }, perform: { _, record, _ in
            guard record.presentURLs.allSatisfy({ present.contains($0.path) }) else { throw FileOrganizationError.fileMissing }
            try Self.restoreFile(of: record, trash: trash, organizer: organizer)
        })
        var trashedFolder: URL?
        if let groupFolder, present.contains(groupFolder.path) {
            // Only an empty folder goes to the Trash; a non-empty one stays (Constitution VII).
            let isTrashed = await Task.detached(priority: .userInitiated) {
                (try? organizer.trashFolderIfEmpty(groupFolder, trash: trash)) ?? false
            }.value
            if isTrashed { trashedFolder = groupFolder }
        }
        var restored: [(entry: ImageEntry, index: Int)] = []
        var failures: [String] = []
        var (returned, left): ([URL], [URL]) = ([], [])
        for (record, result) in zip(records, results) {
            guard case .success = result else {
                failures.append(LogRedactor.sanitize(record.originalURL?.lastPathComponent ?? "?"))
                continue
            }
            switch record {
            case .trash(let entry, let index, _, _, _), .move(let entry, let index, _, _): restored.append((entry, index))
            default: break
            }
            if let url = record.originalURL { returned.append(url) }
            switch record {
            case .move(_, _, _, let movedURL), .containerMove(_, let movedURL): left.append(movedURL)
            default: break
            }
        }
        let (change, _) = await prepareChange(
            directories: groupFolder.map { [$0.deletingLastPathComponent()] } ?? [], removed: left + [trashedFolder].compactMap { $0 },
            added: returned, changesContainers: action.affectsContainers, undoes: operation
        )
        removeLeftEntries(change)
        var canonical = CanonicalPaths(knownFolders: knownCanonicalFolders)
        session.insertRestoredEntries(restored.filter { covers($0.entry.url, &canonical) })
        startCaptureDateLoadingIfNeeded()
        undoFiles = WatchedFiles()  // the step is used up
        applyOwnChange(change)
        if action.affectsContainers { await refreshBrowserAfterFileChange() }
        relistIfUndoneInAnotherMode()
        setUndoableAction(nil)
        if failures.isEmpty {
            diagnostic = nil
        } else {
            diagnostic = .undoPartial(failures)
        }
        await tellOthers(change)
        batchRunner.finish()
        endFileOperation()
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

    /// Whether the list shows a file at `url`: a file of a subfolder only while subfolders are listed.
    private func covers(_ url: URL, _ canonical: inout CanonicalPaths) -> Bool {
        guard case .folder = session.accessMode, let root = listedRootPath else { return true }
        let path = canonical.path(of: url)
        return FolderChange.isDirectChild(path, of: root) || (isRecursiveEffective && FolderChange.contains(path, in: root))
    }

    /// Shows a file that Undo put back, unless the list no longer covers it (`019` T097).
    private func showRestored(_ entry: ImageEntry, at index: Int) {
        var canonical = CanonicalPaths(knownFolders: knownCanonicalFolders)
        guard covers(entry.url, &canonical) else { return }
        decodeTask?.cancel()
        session.insertRestoredEntry(entry, at: min(index, session.entries.count))
        startCaptureDateLoadingIfNeeded()
        scheduleDecode(url: entry.url, isSlideshowAdvance: false)
        relistIfUndoneInAnotherMode()
    }

    /// The positions of the step are of a list with other files: reads the right order again.
    private func relistIfUndoneInAnotherMode() {
        if isUndoListRecursive != isRecursiveEffective { relistCurrentFolder() }
    }

    /// A single opened file that this window renames stays the opened file, so that Trash and changes
    /// made elsewhere still find it.
    private func followOwnSingleFile(from old: URL, to new: URL) {
        guard case .singleFile(let url) = session.accessMode, url.path == old.path else { return }
        session.accessMode = .singleFile(url: new)
    }

    /// Reverses one single-item record and updates the session (`015` semantics).
    func restoreUndoRecord(_ record: UndoableActionRecord) throws {
        switch record {
        case .trash(let entry, let originalIndex, let originalURL, let trashedURL, _):
            try trashOperator.restoreFromTrash(at: trashedURL, to: originalURL)
            showRestored(entry, at: originalIndex)
            publishChange(added: [originalURL], undoes: undoOperation)

        case .rename(let oldEntryID, let originalURL, let renamedURL):
            let listed = session.entries.first { $0.url == renamedURL }
            let newEntryID = listed?.id ?? renamedURL.lastPathComponent
            let isCurrent = listed != nil && listed?.id == session.currentEntry?.id
            if isCurrent { decodeTask?.cancel() }
            do { try fileOrganizer.renameItem(at: renamedURL, to: originalURL) } catch {
                resumePicture()
                throw error
            }
            publishChange(renamed: [renamedURL: originalURL], undoes: undoOperation)
            guard let restoredEntry = listed?.relocated(to: originalURL) else { return }
            thumbnailCoordinator.purgeThumbnail(for: newEntryID)
            session.replaceEntry(id: newEntryID, with: restoredEntry)
            followRename(from: newEntryID, to: oldEntryID)
            followOwnSingleFile(from: renamedURL, to: originalURL)
            if isCurrent { scheduleDecode(url: originalURL, isSlideshowAdvance: false) }

        case .move(let entry, let originalIndex, let originalURL, let movedURL):
            try fileOrganizer.moveItem(at: movedURL, to: originalURL)
            removeLeftEntries(publishChange(removed: [movedURL], added: [originalURL], undoes: undoOperation))
            showRestored(entry, at: originalIndex)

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
            diagnostic = .key("error.archiveReadOnly")
            return
        }
        guard let entry = session.currentEntry else { return }
        if await !clipboardPresenter.copyFileReferences(urls: [entry.url]) {
            diagnostic = .key("error.organizeFailed")
        }
    }

    public func copyCurrentImage() async {
        let cgImage: CGImage?
        if let current = currentImage {
            cgImage = current
        } else if let frame = currentSurface {
            // Re-decode gain-map HDR to its embedded SDR base rendition via XPC (Constitution VII).
            if frame.metadata.colorProfile?.dynamicRange == .hdrGainMap,
               lastDecodedToHDR == true,
               let entry = session.currentEntry {
                let limits = ResourceLimits(maxPixelCount: Int64(settings.maxPixelMegapixels) * 1_000_000)
                let sdrFrame: IsolatedDecodedFrame?
                if let descriptor = entry.archiveDescriptor {
                    sdrFrame = try? await isolatedDecoderClient.decodeArchiveEntry(
                        url: entry.url, generationID: 0, descriptor: descriptor,
                        passwordData: activeArchivePassword, frameIndex: frame.frameIndex,
                        limits: limits, decodeToHDR: false
                    )
                } else {
                    sdrFrame = try? await isolatedDecoderClient.decodeFrame(
                        url: entry.url, generationID: 0, frameIndex: frame.frameIndex,
                        limits: limits, opensByUser: false, decodeToHDR: false
                    )
                }
                cgImage = sdrFrame.flatMap { CanvasHostNSView.copyCGImage(from: $0) }
                    ?? CanvasHostNSView.copyCGImage(from: frame)
            } else {
                cgImage = CanvasHostNSView.copyCGImage(from: frame)
            }
        } else {
            cgImage = nil
        }
        guard let cgImage else {
            diagnostic = .key("error.copyImageUnavailable")
            return
        }
        if await !clipboardPresenter.copyImage(cgImage) {
            diagnostic = .key("error.organizeFailed")
        }
    }

    public func requestRename() { requestRename(nil) }

    func requestRename(_ target: ImageEntry?) {
        guard !isBrowserInputBlocked, !refuseWhileOthersWork() else { return }
        if isArchiveSession {
            diagnostic = .key("error.archiveReadOnly")
            return
        }
        guard let entry = target ?? session.currentEntry else { return }
        makeWayForPrompt()
        teardownVideoControllers()
        renameTarget = entry
        renameBaseNameInput = entry.url.deletingPathExtension().lastPathComponent
        renameFailure = nil
        isRenamePresented = true
    }

    public func cancelRename(reloadVideo: Bool = true) {
        let wasPresented = isRenamePresented
        let cancelledTarget = renameTarget
        isRenamePresented = false
        renameTarget = nil
        renameFailure = nil
        if reloadVideo,
           wasPresented,
           viewMode == .singleImage,
           let entry = session.currentEntry,
           entry.mediaKind == .video,
           cancelledTarget?.id == entry.id {
            scheduleDecode(url: entry.url, isSlideshowAdvance: false)
        }
    }

    public func confirmRename() {
        launchSingleCommand { [weak self] in
            await self?.confirmRenameAsync()
        }
    }

    public func confirmRenameAsync() async {
        guard isRenamePresented, let entry = renameTarget else { return }
        if isArchiveSession {
            cancelRename(reloadVideo: false)
            diagnostic = .key("error.archiveReadOnly")
            return
        }
        let originalURL = entry.url
        let lockKey = volumeLockKey(for: originalURL)
        guard beginFileOperation(on: [lockKey]) else { return cancelRename() }
        defer { endFileOperation() }
        let input = renameBaseNameInput
        let organizer = fileOrganizer
        do {
            let renamedURL = try RenameFilenameValidator.buildRenamedURL(for: originalURL, newBaseName: input)
            // Cancel in-flight decode & purge stale thumbnail cache before renaming (`A2`).
            // Compare URLs: another folder opened meanwhile can list an equal name.
            let isCurrent = originalURL == session.currentEntry?.url
            let isListed = isCurrent || session.entries.contains { $0.url == originalURL }
            if isCurrent { decodeTask?.cancel() }
            if isListed { thumbnailCoordinator.purgeThumbnail(for: entry.id) }

            try await runSingleFileCommand(volumeKey: lockKey) {
                try organizer.renameItem(at: originalURL, to: renamedURL)
            }
            let change = publishChange(renamed: [originalURL: renamedURL])
            let updatedEntry = entry.relocated(to: renamedURL)
            let newID = updatedEntry.id
            if isListed {
                session.replaceEntry(id: entry.id, with: updatedEntry)
                followRename(from: entry.id, to: newID)
            }
            followOwnSingleFile(from: originalURL, to: renamedURL)
            setUndoableAction(.rename(entryID: entry.id, originalURL: originalURL, renamedURL: renamedURL), operation: change.operation)
            cancelRename(reloadVideo: false)
            diagnostic = nil
            if isCurrent { scheduleDecode(url: renamedURL, isSlideshowAdvance: false) }
        } catch FileCommandError.timedOutUnverified {
            setUndoableAction(nil)
            renameFailure = .key("fileCommand.timedOutUnverified")
            diagnostic = .key("fileCommand.timedOutUnverified")
            resumePicture()
        } catch FileCommandError.tooManyWaiting {
            setUndoableAction(nil)
            renameFailure = .key("fileCommand.tooManyWaiting")
            diagnostic = .key("fileCommand.tooManyWaiting")
            resumePicture()
        } catch let err as FileOrganizationError {
            renameFailure = .organize(err)
            resumePicture()
        } catch {
            renameFailure = .key("error.organizeFailed")
            resumePicture()
        }
    }

    public func moveCurrentToFolder(destinationFolderURL: URL? = nil) {
        launchSingleCommand { [weak self] in
            await self?.moveCurrentToFolderAsync(destinationFolderURL: destinationFolderURL)
        }
    }

    public func moveCurrentToFolderAsync(destinationFolderURL: URL? = nil) async {
        guard !isBrowserInputBlocked, !refuseWhileOthersWork(), !refuseWhileOpeningArchive() else { return }
        if isArchiveSession {
            diagnostic = .key("error.archiveReadOnly")
            return
        }
        guard let entry = session.currentEntry else { return }
        stopSlideshow()
        let pickedFolder = destinationFolderURL ?? clipboardPresenter.chooseDestinationFolder(suggestedURL: entry.url.deletingLastPathComponent())
        guard let folderURL = pickedFolder else { return }
        let sourceKey = volumeLockKey(for: entry.url)
        let destKey = volumeLockKey(for: folderURL)
        guard beginFileOperation(on: [sourceKey, destKey]) else { return }
        defer { endFileOperation() }

        let access = context.access.grant(for: folderURL)
        defer { withExtendedLifetime(access) {} }
        let destinationURL = folderURL.appendingPathComponent(entry.url.lastPathComponent, isDirectory: false)
        let organizer = fileOrganizer
        do {
            // Cancel in-flight decode & purge stale thumbnail cache before moving (`A2`).
            decodeTask?.cancel()
            thumbnailCoordinator.purgeThumbnail(for: entry.id)

            try await runSingleFileCommand(volumeKey: sourceKey) {
                try organizer.moveItem(at: entry.url, to: destinationURL)
            }
            let change = publishChange(removed: [entry.url], added: [destinationURL])
            if let removed = session.removeEntry(id: entry.id) {
                // Retain destination folder security scope while `.move` occupies Undo slot (`A3`).
                setUndoableAction(
                    .move(entry: removed.entry, originalIndex: removed.index, originalURL: entry.url, movedURL: destinationURL),
                    operation: change.operation,
                    retaining: access
                )
            }
            diagnostic = nil
            if let next = session.currentEntry {
                scheduleDecode(url: next.url, isSlideshowAdvance: false)
            } else {
                showNoPicture()
            }
        } catch FileCommandError.timedOutUnverified {
            setUndoableAction(nil)
            diagnostic = .key("fileCommand.timedOutUnverified")
            resumePicture()
        } catch FileCommandError.tooManyWaiting {
            setUndoableAction(nil)
            diagnostic = .key("fileCommand.tooManyWaiting")
            resumePicture()
        } catch let err as FileOrganizationError {
            diagnostic = .organize(err)
            resumePicture()
        } catch {
            diagnostic = .key("error.organizeFailed")
            resumePicture()
        }
    }

    public func copyCurrentToFolder(destinationFolderURL: URL? = nil) {
        launchSingleCommand { [weak self] in
            await self?.copyCurrentToFolderAsync(destinationFolderURL: destinationFolderURL)
        }
    }

    public func copyCurrentToFolderAsync(destinationFolderURL: URL? = nil) async {
        guard !isBrowserInputBlocked, !refuseWhileOthersWork(), !refuseWhileOpeningArchive() else { return }
        if isArchiveSession {
            diagnostic = .key("error.archiveReadOnly")
            return
        }
        guard let entry = session.currentEntry else { return }
        let pickedFolder = destinationFolderURL ?? clipboardPresenter.chooseDestinationFolder(suggestedURL: entry.url.deletingLastPathComponent())
        guard let folderURL = pickedFolder else { return }
        let sourceKey = volumeLockKey(for: entry.url)
        let destKey = volumeLockKey(for: folderURL)
        guard beginFileOperation(on: [sourceKey, destKey]) else { return }
        defer { endFileOperation() }
        let access = context.access.grant(for: folderURL)
        defer { withExtendedLifetime(access) {} }
        let destinationURL = folderURL.appendingPathComponent(entry.url.lastPathComponent, isDirectory: false)
        let organizer = fileOrganizer
        let trash = trashOperator
        do {
            try await runSingleFileCommand(volumeKey: destKey) {
                try organizer.copyItem(at: entry.url, to: destinationURL, cleaningUpWith: trash)
            }
            publishChange(added: [destinationURL])
            diagnostic = nil
        } catch FileCommandError.timedOutUnverified {
            setUndoableAction(nil)
            diagnostic = .key("fileCommand.timedOutUnverified")
        } catch FileCommandError.tooManyWaiting {
            setUndoableAction(nil)
            diagnostic = .key("fileCommand.tooManyWaiting")
        } catch let err as FileOrganizationError {
            diagnostic = .organize(err)
        } catch let err as PartialCopyError {
            diagnostic = .failures(err.failures(itemName: entry.url.lastPathComponent))
        } catch {
            diagnostic = .key("error.organizeFailed")
        }
    }

    public func toggleColorTag(_ color: FinderColorTag, for entry: ImageEntry? = nil) {
        launchSingleCommand { [weak self] in
            await self?.toggleColorTagAsync(color, for: entry)
        }
    }

    public func toggleColorTagAsync(_ color: FinderColorTag, for entry: ImageEntry? = nil) async {
        guard !isBrowserInputBlocked, !refuseWhileOthersWork() else { return }
        if isArchiveSession {
            diagnostic = .key("error.archiveReadOnly")
            return
        }
        guard let target = entry ?? session.currentEntry else { return }
        let lockKey = volumeLockKey(for: target.url)
        guard beginFileOperation(on: [lockKey]) else { return }
        defer { endFileOperation() }
        let operatorCopy = finderTagOperator
        let preferred = AppLanguage.text("tag.\(color.rawValue)", in: .system)  // file data, as Finder writes it
        do {
            let updated = try await runSingleFileCommand(volumeKey: lockKey) {
                let existing = try operatorCopy.readTagNames(at: target.url)
                let next = FinderColorTag.toggleTag(color, in: existing, preferredName: preferred)
                try operatorCopy.writeTagNames(next, at: target.url)
                return next
            }
            entryTags[target.id] = FinderColorTag.canonicalSet(from: updated)
            publishChange(tags: [target.url: FinderColorTag.canonicalSet(from: updated)])
            diagnostic = nil
        } catch FileCommandError.timedOutUnverified {
            setUndoableAction(nil)
            diagnostic = .key("fileCommand.timedOutUnverified")
        } catch FileCommandError.tooManyWaiting {
            setUndoableAction(nil)
            diagnostic = .key("fileCommand.tooManyWaiting")
        } catch {
            diagnostic = .key("error.tagFailed")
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
        guard !hasOpenPrompt else { return }
        tagFilter.includeUntagged.toggle()
    }

    public func clearTagFilter() {
        guard !hasOpenPrompt else { return }
        tagFilter = TagFilterState()
    }

    /// `operation` is the number of the change that the action published; `files` are the watches of
    /// `action.presentURLs` when they are made already.
    func setUndoableAction(_ action: UndoableActionRecord?, operation: OperationID? = nil, files: WatchedFiles? = nil,
                           retaining access: FolderAccessGrant? = nil) {
        lastUndoableAction = action
        undoOperation = operation
        undoFiles = files ?? WatchedFiles(action?.presentURLs ?? [], knownFolders: knownCanonicalFolders)
        isUndoListRecursive = isRecursiveEffective
        undoDestinationAccess = access
    }

    private func executeMoveToTrashAsync(target: TrashConfirmationState, persistRememberChoice: Bool) async {
        let lockKey = volumeLockKey(for: target.url)
        guard !isTrashInFlight, beginFileOperation(on: [lockKey]) else { return }
        isTrashInFlight = true
        defer {
            isTrashInFlight = false
            endFileOperation()
        }

        let accessMode = session.accessMode
        let targetURL = target.url
        let trash = trashOperator
        // Pre-checks (`attributesOfItem`, `PathGuard`, `canonicalize`) and Trash move run off `@MainActor`.
        enum TrashStepResult: Sendable {
            case missing
            case outsideRoot
            case archiveReadOnly
            case canonicalPath(String)
        }
        let check: TrashStepResult
        do {
            check = try await runSingleFileCommand(volumeKey: lockKey) {
                guard (try? FileManager.default.attributesOfItem(atPath: targetURL.path)) != nil else {
                    return .missing
                }
                switch accessMode {
                case .singleFile(let authorizedURL):
                    guard ContainerLocation.normalizeCanonicalPath(targetURL.path)
                            == ContainerLocation.normalizeCanonicalPath(authorizedURL.path),
                          (try? PathGuard.rejectSymlink(at: targetURL)) != nil else {
                        return .outsideRoot
                    }
                case .folder(let rootURL, _):
                    guard (try? PathGuard.validateContainedRegularFile(targetURL, inside: rootURL)) != nil else {
                        return .outsideRoot
                    }
                case .archive:
                    return .archiveReadOnly
                }
                return .canonicalPath(ContainerLocation.canonicalize(targetURL).path)
            }
        } catch FileCommandError.timedOutUnverified {
            setUndoableAction(nil)
            diagnostic = .key("fileCommand.timedOutUnverified")
            return
        } catch FileCommandError.tooManyWaiting {
            setUndoableAction(nil)
            diagnostic = .key("fileCommand.tooManyWaiting")
            return
        } catch {
            diagnostic = .key("error.trashFailed")
            return
        }

        let isSingleFile: Bool
        switch accessMode {
        case .singleFile: isSingleFile = true
        case .folder: isSingleFile = false
        case .archive: isSingleFile = false
        }
        let targetCanonicalPath: String
        switch check {
        case .missing:
            diagnostic = .key("error.trashMissing")
            return
        case .outsideRoot:
            diagnostic = .key("error.trashOutsideRoot")
            return
        case .archiveReadOnly:
            diagnostic = .key("error.archiveReadOnly")
            return
        case .canonicalPath(let path):
            targetCanonicalPath = path
        }
        // The subfolder option may have taken it out of the list meanwhile (`019` T097).
        guard session.entries.contains(where: { $0.url.path == targetURL.path || ContainerLocation.canonicalize($0.url).path == targetCanonicalPath }) else {
            diagnostic = .key("error.notListed")
            return
        }

        // Cancel in-flight decode and purge thumbnail before touching the file (`FR-004`).
        decodeTask?.cancel()
        thumbnailCoordinator.purgeThumbnail(for: target.entryID)

        do {
            let trashedURL = try await runSingleFileCommand(volumeKey: lockKey) {
                try trash.moveToTrash(at: targetURL)
            }
            let change = publishChange(removed: [targetURL])
            if persistRememberChoice {
                updateSettings(
                    maxPixelMegapixels: settings.maxPixelMegapixels,
                    slideshowIntervalSeconds: settings.slideshowIntervalSeconds,
                    locale: settings.locale,
                    confirmBeforeTrash: false
                )
            }
            if let removed = session.removeEntry(id: target.entryID) {
                setUndoableAction(.trash(entry: removed.entry, originalIndex: removed.index, originalURL: targetURL,
                                         trashedURL: trashedURL, isSingleFileMode: isSingleFile), operation: change.operation)
            }
            diagnostic = nil
            if let next = session.currentEntry {
                scheduleDecode(url: next.url, isSlideshowAdvance: false)
            } else {
                showNoPicture()
            }
        } catch FileCommandError.timedOutUnverified {
            setUndoableAction(nil)
            diagnostic = .key("fileCommand.timedOutUnverified")
            resumePicture()
        } catch FileCommandError.tooManyWaiting {
            setUndoableAction(nil)
            diagnostic = .key("fileCommand.tooManyWaiting")
            resumePicture()
        } catch let err as TrashDeletionError {
            diagnostic = .trash(err)
            if let entry = session.entries.first(where: { $0.id == target.entryID }) {
                thumbnailCoordinator.requestThumbnail(for: entry)
            }
            resumePicture()
        } catch {
            diagnostic = .key("error.trashFailed")
            if let entry = session.entries.first(where: { $0.id == target.entryID }) {
                thumbnailCoordinator.requestThumbnail(for: entry)
            }
            resumePicture()
        }
    }

    public func toggleFullscreen() {
        window?.toggleFullScreen(nil)
    }

    public func toggleSlideshow() {
        guard !hasOpenPrompt else { return }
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
        let old = settings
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
        updated.browserLayoutStyle = browserLayoutStyle ?? settings.browserLayoutStyle
        updated.recursiveSubfoldersEnabled = recursiveSubfoldersEnabled ?? settings.recursiveSubfoldersEnabled
        updated.hdrDisplayEnabled = hdrDisplayEnabled ?? settings.hdrDisplayEnabled
        updated.videoAutoplayEnabled = videoAutoplayEnabled ?? settings.videoAutoplayEnabled
        updated.videoMutedByDefault = videoMutedByDefault ?? settings.videoMutedByDefault
        updated.videoLoopEnabled = videoLoopEnabled ?? settings.videoLoopEnabled
        settings = updated.normalized()
        settingsDidChange(from: old)
        saveSettings()
    }

    /// Writes the settings file, or shows why it could not be written.
    func saveSettings() {
        do {
            try context.settings.save()
        } catch {
            diagnostic = .settingsError(error)
        }
    }

    /// Applies changed settings to this window, whoever changed them (`019` R3).
    func settingsDidChange(from old: AppSettings, clearsSelection: Bool = true) {
        let new = settings
        session.setSlideshowInterval(new.slideshowIntervalSeconds)
        session.localePreference = new.locale
        if new.naturalSortMode != old.naturalSortMode {
            if clearsSelection { browserSelection.clear() }
            relistCurrentFolder()
        } else if new.folderPreviewStyle != old.folderPreviewStyle {
            relistCurrentFolder()
        }
        guard new.recursiveSubfoldersEnabled != old.recursiveSubfoldersEnabled else { return }
        if batchRunner.isRunning {
            // The list keeps its old mode until the operation ends (`018` T105).
            deferredRecursiveListing = deferredRecursiveListing ?? old.recursiveSubfoldersEnabled
        }
        if deferredRecursiveListing == nil { relistCurrentFolder() }
    }

    /// Reloads the list for a recursive-subfolders change made while a file operation ran (`018` T105).
    func applyDeferredRecursiveListing() {
        guard let listed = deferredRecursiveListing, !batchRunner.isRunning else { return }
        deferredRecursiveListing = nil
        if listed != settings.recursiveSubfoldersEnabled { relistCurrentFolder() }
    }

    /// Ends a running file operation safely before quitting (`018` T099): a batch is cancelled and
    /// rolled back, Undo and tagging finish. Returns `false` when a rollback failed, so the app stays
    /// open with the message.
    func endFileOperationsForQuit() async -> Bool {
        batchRunner.cancel()
        await waitForActiveFileCommand()
        switch batchRunner.state {
        case .rollbackFailed, .timedOutUnverified, .rollbackUnverified:
            return false
        default:
            return true
        }
    }

    /// Nothing is shown and nothing is waited for: the canvas says how to open something.
    var showsEmptyPrompt: Bool {
        missingLocation == nil && madeFor == nil && viewMode == .singleImage && session.currentEntry?.mediaKind != .video
            && currentImage == nil && currentSurface == nil
    }

    public func localized(_ key: String) -> String { AppLanguage.text(key, in: settings.locale) }

    /// Texts already on screen follow a change of the language setting too.
    func languageDidChange() {
        gallery.locale = settings.locale
        newFolderPrompt?.translate(to: settings.locale)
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
            zoomScale: session.zoomScale,
            colorProfile: info.colorProfile
        )
    }

    /// `keepsMessage`: the user has not opened this picture. It comes after a change of the list or when the tab is shown again,
    /// so it neither clears nor replaces the message of a file action (`018` T097, `019` T169).
    func scheduleDecode(url: URL, isSlideshowAdvance: Bool, keepsMessage: Bool = false, isNewImage: Bool = true) {
        let opensByUser = !keepsMessage && !isSlideshowAdvance
        pictureWillLoad(session.currentEntry, opensByUser: opensByUser)
        isPictureOfCurrentItem = false
        endRecognition()
        decodeTask?.cancel()
        endDecodeWaitingNotice(isPartner: false)
        clearSpreadPartner()
        waitingPasswordURL = nil
        if isNewImage { applyViewLocksForNewImage() }
        guard !isTabHidden else { return whileHidden.forgetItem() }  // decoded when the tab is shown
        let decodeNoticeName = session.currentEntry?.id ?? url.lastPathComponent
        let decodeNoticeID = beginDecodeWaitingNotice(
            name: decodeNoticeName,
            isSlideshowAdvance: isSlideshowAdvance,
            isPartner: false
        )
        if session.currentEntry?.mediaKind == .video {
            currentImage = nil
            currentSurface = nil
            currentInfo = nil
            if url.pathExtension.lowercased() == "webm" {
                teardownVideoControllers()
                webMController.onFailureAnnouncement = { [weak self] msg in
                    self?.gallery.announce(msg, .high)
                }
                webMController.load(
                    url: url,
                    autoplay: settings.videoAutoplayEnabled && !hasOpenPrompt,
                    loop: settings.videoLoopEnabled,
                    isHidden: isTabHidden,
                    locale: settings.locale
                ) { [weak self] result in
                    guard let self else { return }
                    self.endDecodeWaitingNotice(id: decodeNoticeID, isPartner: false)
                    switch result {
                    case .success:
                        self.pictureDidLoad(error: nil, opensByUser: opensByUser, isSlideshowAdvance: isSlideshowAdvance)
                    case .failure(let failure):
                        self.pictureDidLoad(
                            error: WebMPlayerController.localizedErrorMessage(for: failure),
                            opensByUser: opensByUser,
                            isSlideshowAdvance: isSlideshowAdvance
                        )
                    }
                }
                return
            }
            webMController.teardown()
            videoController.setHDRDisplayAllowed(shouldDecodeToHDR)
        videoController.load(
                url: url,
                autoplay: settings.videoAutoplayEnabled && !hasOpenPrompt,
                muted: settings.videoMutedByDefault,
                loop: settings.videoLoopEnabled,
                placeReader: context.placeReader,
                bookmark: (activePlaceAccess ?? activeAccess?.placeAccess)?.forReader,
                isHidden: isTabHidden
            ) { [weak self] result in
                guard let self else { return }
                self.endDecodeWaitingNotice(id: decodeNoticeID, isPartner: false)
                switch result {
                case .success:
                    self.pictureDidLoad(error: nil, opensByUser: opensByUser, isSlideshowAdvance: isSlideshowAdvance)
                case .failure(let error):
                    self.pictureDidLoad(error: VideoPlayerController.errorMessage(for: error), opensByUser: opensByUser, isSlideshowAdvance: isSlideshowAdvance)
                }
            }
            return
        }
        teardownVideoControllers()
        let limits = ResourceLimits(maxPixelCount: Int64(settings.maxPixelMegapixels) * 1_000_000)
        let coordinator = self.generationCoordinator
        let decoderClient = self.isolatedDecoderClient
        let configuredEffect = settings.slideshowTransitionEffect
        let activeEntryDescriptor = session.currentEntry?.archiveDescriptor
        let archivePassword = activeArchivePassword

        let decodeToHDR = shouldDecodeToHDR
        lastDecodedToHDR = decodeToHDR
        decodeTask = Task { [weak self] in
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
                        limits: limits,
                        decodeToHDR: decodeToHDR
                    )
                } else {
                    frame = try await decoderClient.decodeFrame(
                        url: url,
                        generationID: token,
                        frameIndex: 0,
                        limits: limits,
                        opensByUser: opensByUser,
                        decodeToHDR: decodeToHDR
                    )
                }

                guard await coordinator.isCurrent(token), !Task.isCancelled else {
                    self?.endDecodeWaitingNotice(id: decodeNoticeID, isPartner: false)
                    return
                }
                self?.endDecodeWaitingNotice(id: decodeNoticeID, isPartner: false)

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

                self?.pictureDidLoad()
                self?.currentImage = nil
                self?.isPictureOfCurrentItem = true
                self?.currentSurface = frame
                if let entryID = self?.session.currentEntry?.id {
                    self?.knownSpreadMetadata[entryID] = meta
                }
                self?.currentInfo = ImageInfoSnapshot(
                    url: url,
                    metadata: meta,
                    zoomScale: self?.session.zoomScale ?? 1.0,
                    colorProfile: frame.metadata.colorProfile
                )
                self?.lastSpreadDecodeToken = token
                self?.syncSpreadPartnerDecode(generationToken: token)
                if self?.activeSpread?.isPaired == true {
                    self?.announceActiveSpread()
                }

                // Restore multi-frame animated playback strictly over the isolated XPC boundary (`FR-006`, `T023`).
                if meta.frameCount > 1 {
                    var nextIndex = 1 % meta.frameCount
                    var delaySeconds = AnimationTiming.normalizedDuration(frame.metadata.frameDurationSeconds, fallback: 0.1)
                    while !Task.isCancelled {
                        try await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
                        // The frame stays while its text is read and shown.
                        await self?.waitForRecognitionToEnd()
                        guard await coordinator.isCurrent(token), !Task.isCancelled else { return }
                        let nextFrame: IsolatedDecodedFrame
                        do {
                            if let activeEntryDescriptor {
                                nextFrame = try await decoderClient.decodeArchiveEntry(
                                    url: url,
                                    generationID: token,
                                    descriptor: activeEntryDescriptor,
                                    passwordData: archivePassword,
                                    frameIndex: nextIndex,
                                    limits: limits,
                                    decodeToHDR: decodeToHDR
                                )
                            } else {
                                nextFrame = try await decoderClient.decodeFrame(
                                    url: url,
                                    generationID: token,
                                    frameIndex: nextIndex,
                                    limits: limits,
                                    decodeToHDR: decodeToHDR
                                )
                            }
                        } catch is CancellationError {
                            return
                        } catch let err as ViewerError {
                            guard await coordinator.isCurrent(token), !Task.isCancelled else { return }
                            // Retain the last valid displayed frame on mid-animation failure (`021`, FR-003).
                            // Frame 0 already decrypted with the captured password, so a k > 0 error is reported honestly
                            // as a decode error rather than misreporting `error.archiveWrongPassword` or bypassing
                            // `askForWaitingPassword()`. The message of a file action stays, and the error waits behind it.
                            self?.pictureDidLoad(error: .error(err), opensByUser: opensByUser, isSlideshowAdvance: isSlideshowAdvance)
                            return
                        } catch {
                            guard await coordinator.isCurrent(token), !Task.isCancelled else { return }
                            self?.pictureDidLoad(error: .error(.helperCrashed), opensByUser: opensByUser, isSlideshowAdvance: isSlideshowAdvance)
                            return
                        }
                        // Asking the coordinator takes a moment, in which a recognition of the old frame can start.
                        // Nothing may wait between the last look at it and the change of the frame.
                        repeat {
                            await self?.waitForRecognitionToEnd()
                            guard await coordinator.isCurrent(token), !Task.isCancelled else { return }
                        } while self.map { $0.recognition != .idle } == true
                        self?.currentSurface = nextFrame
                        delaySeconds = AnimationTiming.normalizedDuration(nextFrame.metadata.frameDurationSeconds, fallback: 0.1)
                        nextIndex = (nextIndex + 1) % meta.frameCount
                    }
                }
            } catch is CancellationError {
                self?.endDecodeWaitingNotice(id: decodeNoticeID, isPartner: false)
                return
            } catch let err as ViewerError {
                self?.endDecodeWaitingNotice(id: decodeNoticeID, isPartner: false)
                guard await coordinator.isCurrent(token), !Task.isCancelled else { return }
                self?.currentImage = nil
                self?.currentSurface = nil
                self?.currentInfo = nil
                if let desc = activeEntryDescriptor, desc.isEncrypted, err == .decodeFailed {
                    self?.waitingPasswordURL = url
                    self?.askForWaitingPassword()
                } else {
                    self?.pictureDidLoad(error: .error(err), opensByUser: opensByUser, isSlideshowAdvance: isSlideshowAdvance)
                }
            } catch {
                self?.endDecodeWaitingNotice(id: decodeNoticeID, isPartner: false)
                guard await coordinator.isCurrent(token), !Task.isCancelled else { return }
                self?.currentImage = nil
                self?.currentSurface = nil
                self?.currentInfo = nil
                self?.pictureDidLoad(error: .error(.helperCrashed), opensByUser: opensByUser, isSlideshowAdvance: isSlideshowAdvance)
            }
        }
    }

    /// Ends everything this window runs or holds when it closes, and when the app quits (`019`, `027` T025).
    func endSession() {
        endRecognition()
        cancelActiveOpening()
        endDecodeWaitingNotice(isPartner: false)
        endDecodeWaitingNotice(isPartner: true)
        stopSlideshow()
        teardownVideoControllers()
        decodeTask?.cancel()
        clearSpreadPartner()
        relistTask?.cancel()
        thumbnailCoordinator.resetForNewSession()
        scanCoordinator.reset()
        clearActiveArchivePassword()
        if let pending = lockPersistTask {
            pending.cancel()
            lockPersistTask = nil
            try? context.settings.save()
        }
        context.settings.unregister(self)
        releaseActiveSecurityScope()
        var seen = Set<ObjectIdentifier>()
        let uniqueClients = [isolatedDecoderClient, backgroundDecoderClient, archiveDecoderClient].filter {
            seen.insert(ObjectIdentifier($0)).inserted
        }
        let thumbnails = thumbnailCoordinator
        Task {
            for client in uniqueClients {
                await client.endSession()
            }
            await thumbnails.endSession()
        }
    }

    public func releaseActiveSecurityScope() {
        activeAccess = nil
        undoDestinationAccess = nil
    }

    /// Replaces this window's folder access off the main actor. The new one starts first, so opening
    /// the same folder again never loses access in between, and starts/stops stay balanced (`027` T017).
    private func takeAccess(to url: URL?) {
        let requestID = UUID()
        accessRequestID = requestID
        guard let url else {
            releaseActiveSecurityScope()
            return
        }
        context.locations.forgetBookmark(
            of: url,
            canonicalPath: shownPlace?.path ?? ContainerLocation.normalizeCanonicalPath(url.path)
        )
        let registry = context.access
        Task { @MainActor [weak self] in
            let grant = await registry.grantAsync(for: url)
            guard let self, self.accessRequestID == requestID else { return }
            self.replaceAccess(with: grant)
        }
    }

    func replaceAccess(with access: FolderAccessGrant?) {
        releaseActiveSecurityScope()
        activeAccess = access
    }
}

/// Native macOS SwiftUI application entry point. The app opens its viewer windows itself, see
/// `WindowCoordinator`; Settings is the only SwiftUI scene and carries the menu bar (`019` R2).
@main
public struct ImageViewerApp: App {
    @NSApplicationDelegateAdaptor(ImageViewerAppDelegate.self) private var appDelegate

    public init() {
        _ = MacStartupAllowlist.enforce()
        _ = MacViewerModel.filterLaunchArguments(CommandLine.arguments)
    }

    public var body: some Scene {
        Settings {
            SettingsView(hub: appDelegate.coordinator.context.settings)
        }
        .commands { ViewerCommands(coordinator: appDelegate.coordinator) }
    }
}

/// Main viewer shell with drag-and-drop, Info HUD (`⌘I`), lazy sidebar (`⌘L`),
/// and IINA-style auto-hiding top chrome during fullscreen.
public struct MainViewerView: View {
    @ObservedObject var model: MacViewerModel
    @State private var topChromeHeight: CGFloat = 0
    /// In fullscreen the bars lie over the picture, which must not show through their text.
    private var barBackground: Color { model.isFullscreen ? Color(nsColor: .windowBackgroundColor) : .clear }

    public var body: some View {
        HStack(spacing: 0) {
            if model.session.isSidebarVisible {
                GallerySidebarView(model: model)
                    .frame(width: 240)
                Divider()
            }

            VStack(spacing: 0) {
                let showTopChrome = model.shouldShowTopChrome
                if showTopChrome {
                    // In fullscreen it comes and goes, so it lies over the picture, which keeps its place and size (`019` T197).
                    TopChromeLayout(room: !model.isFullscreen ? .all : model.viewMode == .singleImage ? .none : .without(model.topChrome.covered)) {
                        VStack(spacing: 0) {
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
                                .background(barBackground)
                            }
                            if let diagnostic = model.diagnosticMessage {
                                MessageBarView(model: model, text: diagnostic, floats: false)
                                    .background(barBackground)
                            }
                        }
                        // Down by what the title bar covers.
                        .padding(.top, model.topChrome.covered)
                        .background(alignment: .top) {
                            Rectangle().fill(.bar).frame(height: model.topChrome.covered)
                        }
                        .onHover { hovering in
                            if model.isFullscreen {
                                model.isTopToolbarHovering = hovering
                            }
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topChromeHeight = $0 }
                    }
                    .zIndex(1)
                }

                ZStack(alignment: .topTrailing) {
                    if let missing = model.missingLocation {
                        MissingLocationView(model: model, location: missing)
                    } else if let waiting = model.waitingText {
                        WaitingPlaceView(
                            text: waiting,
                            cancelTitle: model.localized("batch.cancel"),
                            onCancel: { model.cancelWaitingForPlace() }
                        )
                    } else if model.viewMode == .browser {
                        ThumbnailBrowserView(model: model, coordinator: model.thumbnailCoordinator)
                    } else if model.isTabHidden {
                        Color.clear  // the canvas would keep its screen buffers (`019` SC-003)
                    } else if model.isCurrentEntryWebM {
                        WebMViewerContainer(
                            model: model,
                            controller: model.webMController
                        )
                    } else if model.session.currentEntry?.mediaKind == .video {
                        VideoCanvasView(
                            player: model.videoController.player,
                            hdrDisplayEnabled: model.settings.hdrDisplayEnabled,
                            displaySupportsHDR: model.displayCapability.supportsHDR,
                            mouseOptions: CanvasMouseOptions(settings: model.settings),
                            isPointerInputSuppressed: model.shortcutContext.hasBlockingFocus,
                            onGestureCommand: { command in Task { await model.runInputCommand(command) } },
                            onGestureHint: { model.gestureHint = $0 }
                        )
                    } else if let spread = model.activeSpread,
                              case .pair(let leftIndex, let rightIndex, let anchorIndex) = spread {
                        let leftIsAnchor = (leftIndex == anchorIndex)
                        SpreadCanvasView(
                            leftImage: leftIsAnchor ? model.currentImage : model.secondaryImage,
                            leftSurface: leftIsAnchor ? model.currentSurface : model.secondarySurface,
                            leftAspectRatio: model.spreadAspectRatio(for: leftIndex),
                            rightImage: leftIsAnchor ? model.secondaryImage : model.currentImage,
                            rightSurface: leftIsAnchor ? model.secondarySurface : model.currentSurface,
                            rightAspectRatio: model.spreadAspectRatio(for: rightIndex),
                            transform: model.session.transform,
                            hdrDisplayEnabled: model.shouldDecodeToHDR,
                            mouseOptions: CanvasMouseOptions(settings: model.settings),
                            readingDirection: model.viewOptions.readingDirection,
                            isPointerInputSuppressed: model.shortcutContext.hasBlockingFocus,
                            accessibilityLabelText: model.spreadVoiceOverLabel,
                            onMagnify: { model.zoomBy(factor: $0) },
                            onPanDelta: { model.panBy(delta: $0) },
                            onWheelNavigate: { action in
                                Task { await model.navigateSpreadStep(action == .next ? .next : .previous) }
                            },
                            onWheelZoom: { scale, pan in model.zoomAnchored(scale: scale, pan: pan) },
                            onDoubleClick: { model.toggleFullscreen() },
                            onEdgeClick: { edge in Task { await model.runEdgeClick(edge) } }
                        )
                    } else {
                        ImageCanvasView(
                        image: model.currentImage,
                        surfaceFrame: model.currentSurface,
                        transform: model.session.transform,
                        transitionTrigger: model.transitionTrigger,
                        activeTransitionEffect: model.activeTransitionEffect,
                        transitionDuration: model.settings.slideshowTransitionDurationSeconds,
                        hdrDisplayEnabled: model.shouldDecodeToHDR,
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

                    RecognitionLayer(model: model)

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

                    if model.showsEmptyPrompt {
                        EmptyCanvasMessage(text: model.localized("empty.prompt"))
                    }

                    CanvasOverlayColumn(model: model, showsMessage: !showTopChrome)
                        // Not under the toolbar, which lies over the picture here.
                        .padding(.top, showTopChrome && model.isFullscreen && model.viewMode == .singleImage ? topChromeHeight : 0)

                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { model.updateSpreadViewportSize(proxy.size) }
                            .onChange(of: proxy.size) { _, newSize in
                                model.updateSpreadViewportSize(newSize)
                            }
                    }
                    .allowsHitTesting(false)

                    if model.viewMode == .singleImage,
                       model.isSpreadLayoutActive,
                       let spreadLabel = model.spreadDisplayLabel {
                        Text(spreadLabel)
                            .font(.caption.monospacedDigit().weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.bottom, 12)
                            .padding(.trailing, 14)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .allowsHitTesting(false)
                            .accessibilityLabel(Text(model.spreadVoiceOverLabel))
                    }

                    GalleryNoticeOverlay(gallery: model.gallery)

                    if let notice = model.archiveOpeningNotice ?? model.folderRefreshNotice {
                        ArchiveOpeningNotice(text: notice, cancelTitle: model.localized("batch.cancel")) {
                            if model.archiveOpeningNotice != nil {
                                model.cancelActiveWaitingNotice()
                            } else {
                                model.cancelFolderRefresh()
                            }
                        }
                            .padding(.bottom, 72)  // above the brief notices
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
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
            .overlay(alignment: .top) {
                // 12 pt top-edge hover zone anchored at y = 0 in fullscreen (`FR-002`, `T036`, `O4`).
                if model.isFullscreen {
                    Color.clear
                        .frame(height: FullscreenTopChrome.hoverHeight)
                        .contentShape(Rectangle())
                        .onHover { hovering in
                            model.isTopHovering = hovering
                        }
                }
            }
        }
        // A prompt covers the window only for the pointer. VoiceOver could press what is behind it (`019` T137, R15).
        .disabled(model.hasOpenPrompt)
        .overlay {
            Group {
                if let trashState = model.trashConfirmation {
                    TrashConfirmationOverlay(model: model, state: trashState)
                } else if let batchState = model.batchTrashConfirmation {
                    BatchTrashConfirmationOverlay(model: model, state: batchState)
                } else if let question = model.addressConfirmation {
                    QRConfirmationOverlay(model: model, question: question)
                } else if model.newFolderPrompt != nil {
                    NewFolderPromptOverlay(model: model)
                } else if model.isRenamePresented, let entry = model.renameTarget {
                    RenameOverlay(model: model, originalExtension: entry.url.pathExtension)
                } else if let archiveURL = model.pendingEncryptedArchiveURL {
                    ArchivePasswordOverlay(
                        model: model,
                        archiveDisplayName: archiveURL.lastPathComponent,
                        errorMessage: model.archivePasswordError
                    )
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(model.hasOpenPrompt ? .isModal : [])
            BatchProgressOverlay(runner: model.batchRunner, localize: model.localized)
            if model.isSingleCommandWaitingNoticeVisible {
                Text(model.localized("fileCommand.waiting"))
                    .padding(14)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .shadow(radius: 8)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $model.isDropTargeted) { providers in
            // Cap inspected providers to prevent DoS on massive drops (`FR-003`, `T037`).
            let capped = Array(providers.prefix(64))
            guard !capped.isEmpty else { return false }
            Task { @MainActor in
                var urls: [URL] = []
                for provider in capped {
                    let url: URL? = await withCheckedContinuation { continuation in
                        _ = provider.loadObject(ofClass: URL.self) { loadedURL, _ in
                            continuation.resume(returning: loadedURL)
                        }
                    }
                    if let url {
                        urls.append(url)
                    }
                }
                _ = model.handleDroppedURLs(urls)
            }
            return true
        }
    }
}

/// Shared viewer canvas background color so images, spreads, and transparent/letterboxed WebM
/// follow a single source of truth when the app background color changes (`022` PR 3, `Spec 2`).
public enum ViewerCanvasBackdrop {
    public static let color: Color = .black
    public static let nsColor: NSColor = .black
}

@MainActor
private struct WebMViewerContainer: View {
    @ObservedObject var model: MacViewerModel
    @ObservedObject var controller: WebMPlayerController

    var body: some View {
        ZStack(alignment: .bottom) {
            ViewerCanvasBackdrop.color
                .ignoresSafeArea()
            WebMCanvasView(
                colorBuffer: controller.currentColorBuffer,
                alphaBuffer: controller.currentAlphaBuffer,
                frameSequence: controller.frameSequence,
                isHDR: controller.metadata?.colorInfo.isHDR ?? false,
                presentationAspectSize: controller.metadata?.presentationAspectSize ?? .zero,
                hdrDisplayEnabled: model.settings.hdrDisplayEnabled,
                displaySupportsHDR: model.displayCapability.supportsHDR,
                mouseOptions: CanvasMouseOptions(settings: model.settings),
                isPointerInputSuppressed: model.shortcutContext.hasBlockingFocus,
                onHoverChanged: { controller.setOverlayVisible($0) },
                onGestureCommand: { command in Task { await model.runInputCommand(command) } },
                onGestureHint: { model.gestureHint = $0 }
            )
            if case .failed(let failure) = controller.state.phase {
                WebMErrorNoticeView(failure: failure, locale: model.settings.locale)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            WebMOverlayTransportBar(
                state: controller.state,
                locale: model.settings.locale,
                onTogglePlayPause: { controller.togglePlayPause(locale: model.settings.locale) },
                onSeek: { controller.seek(toSeconds: $0, locale: model.settings.locale) },
                onScrubberFocusChanged: { model.isWebMScrubberFocused = $0 }
            )
            .padding(.bottom, 20)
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
            Text("\(model.localized("info.size")): \(AppLanguage.byteCount(info.fileSizeBytes, in: model.settings.locale))")
            Text("\(model.localized("info.frames")): \(info.frameCount)")
            Text("\(model.localized("info.orientation")): \(info.exifOrientation.rawValue)")
            Text("\(model.localized("info.zoom")): \(info.zoomPercent)%")
            if let cp = info.colorProfile {
                let summary = Self.compactColorSummary(for: cp, localize: model.localized)
                Text(summary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityLabel(String(format: model.localized("info.hud.colorSummary.accessibility"), summary))
            }
            let tags = model.session.currentEntry.map { model.fileTags($0.id) } ?? []
            if !tags.isEmpty {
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
        .frame(maxWidth: 380, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
    }

    static func compactColorSummary(for cp: ColorProfileMetadata, localize: (String) -> String) -> String {
        let profile = (cp.origin == .untaggedFallbackSRGB || cp.origin == .invalidFallbackSRGB) ? "sRGB" : cp.displayName
        let depth = String(format: localize("info.bitDepth.value"), cp.bitsPerComponent)
        let range = cp.dynamicRange.isHDR ? localize("info.dynamicRange.hdr") : localize("info.dynamicRange.sdr")
        return "\(profile) · \(depth) · \(range)"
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
                                if !model.fileTags(entry.id).isEmpty {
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
    @ObservedObject var hub: AppSettingsHub
    var maxHeight: CGFloat?

    private func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(get: { hub.settings[keyPath: keyPath] }, set: { value in hub.update { $0[keyPath: keyPath] = value } })
    }

    public var body: some View {
        ScreenFittedScroll(maxHeight: maxHeight) { form }
            .frame(width: 480)
            .navigationTitle(hub.text("settings.window.title"))
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("\(hub.text("settings.maxPixels")): \(hub.settings.maxPixelMegapixels)")
                    Spacer()
                    Stepper(
                        "",
                        value: binding(\.maxPixelMegapixels),
                        in: AppSettings.minMegapixels...AppSettings.maxMegapixels,
                        step: 10
                    )
                    .labelsHidden()
                }

                HStack {
                    Text("\(hub.text("settings.slideshowInterval")): \(String(format: "%.1f", hub.settings.slideshowIntervalSeconds))")
                    Spacer()
                    Stepper(
                        "",
                        value: binding(\.slideshowIntervalSeconds),
                        in: AppSettings.minSlideshowInterval...AppSettings.maxSlideshowInterval,
                        step: 0.5
                    )
                    .labelsHidden()
                }

                HStack {
                    Text(hub.text("settings.transitionEffect"))
                    Spacer()
                    Picker(
                        "",
                        selection: binding(\.slideshowTransitionEffect)
                    ) {
                        ForEach(SlideshowTransitionEffect.allCases, id: \.self) { effect in
                            Text(hub.text("transition.\(effect.rawValue)")).tag(effect)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                HStack {
                    Text("\(hub.text("settings.transitionDuration")): \(String(format: "%.1f", hub.settings.slideshowTransitionDurationSeconds))")
                    Spacer()
                    Stepper(
                        "",
                        value: binding(\.slideshowTransitionDurationSeconds),
                        in: SlideshowTransitionSettings.minDuration...SlideshowTransitionSettings.maxDuration,
                        step: 0.2
                    )
                    .labelsHidden()
                }

                HStack {
                    Text(hub.text("settings.thumbnailStripMode"))
                    Spacer()
                    Picker(
                        "",
                        selection: binding(\.thumbnailStripMode)
                    ) {
                        ForEach(ThumbnailStripMode.allCases, id: \.self) { mode in
                            Text(hub.text("thumbnail.\(mode.rawValue)")).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                HStack {
                    Toggle(
                        hub.text("settings.confirmBeforeTrash"),
                        isOn: binding(\.confirmBeforeTrash)
                    )
                    .toggleStyle(.checkbox)
                    Spacer()
                }

                HStack {
                    Text(hub.text("settings.browserLayoutStyle"))
                    Spacer()
                    Picker(
                        "",
                        selection: binding(\.browserLayoutStyle)
                    ) {
                        ForEach(BrowserLayoutStyle.allCases, id: \.self) { style in
                            Text(hub.text("browser.\(style.rawValue)")).tag(style)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }

                HStack {
                    Toggle(
                        hub.text("settings.recursiveSubfolders"),
                        isOn: binding(\.recursiveSubfoldersEnabled)
                    )
                    .toggleStyle(.checkbox)
                    Spacer()
                }

                HStack {
                    Toggle(
                        hub.text("settings.hdrDisplay"),
                        isOn: binding(\.hdrDisplayEnabled)
                    )
                    .toggleStyle(.checkbox)
                    Spacer()
                }

                HStack {
                    Toggle(
                        hub.text("settings.videoAutoplay"),
                        isOn: binding(\.videoAutoplayEnabled)
                    )
                    .toggleStyle(.checkbox)
                    Spacer()
                }

                HStack {
                    Toggle(
                        hub.text("settings.videoMuted"),
                        isOn: binding(\.videoMutedByDefault)
                    )
                    .toggleStyle(.checkbox)
                    Spacer()
                }

                HStack {
                    Toggle(
                        hub.text("settings.videoLoop"),
                        isOn: binding(\.videoLoopEnabled)
                    )
                    .toggleStyle(.checkbox)
                    Spacer()
                }

                HStack {
                    Text(hub.text("settings.naturalSortMode"))
                    Spacer()
                    Picker(
                        "",
                        selection: binding(\.naturalSortMode)
                    ) {
                        ForEach(NaturalSortMode.allCases, id: \.self) { mode in
                            Text(hub.text("sort.\(mode.rawValue)")).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                }

                Divider()
                SpreadSettingsSection(hub: hub)
                Divider()
                GallerySettingsSection(hub: hub)
                Divider()
                TabSettingsSection(hub: hub)
                Divider()
                MouseSettingsSection(hub: hub)
                Divider()

                HStack {
                    Text(hub.text("settings.language"))
                    Spacer()
                    Picker(
                        "",
                        selection: binding(\.locale)
                    ) {
                        Text(hub.text("settings.localeSystem")).tag(AppLocale.system)
                        Text("한국어").tag(AppLocale.ko)
                        Text("English").tag(AppLocale.en)
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text(hub.text("about.license"))
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(hub.text("about.adHocBookmark"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Link(
                    hub.text("about.sourceLink"),
                    destination: URL(string: "https://github.com/Ezenitac-AiService/ImageViewer")!
                )
                .padding(.top, 2)
            }
        }
        .padding(20)
        .frame(width: 480, alignment: .leading)
    }
}
