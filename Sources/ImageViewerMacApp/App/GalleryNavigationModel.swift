import AppKit
import Foundation
import ImageViewerCore
import Synchronization

/// Why a container was opened; every origin except `.history` and `.restore` records history (contract C2).
public enum NavigationOrigin: Equatable, Sendable {
    case user
    case history
    case jump
    case goUp
    case boundary
    case restore

    var recordsHistory: Bool { self != .history && self != .restore }
}

/// Transient, localized, VoiceOver-announced notice shown over the canvas/browser.
public struct GalleryNotice: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case boundaryHint
        case noMoreItems
        case jumped
        case needsFolderAccess
        /// The saved locked zoom was out of range (`018` contract C4).
        case zoomClamped
        /// More items were opened at once than the limit (`019` FR-003).
        case openLimit
        /// The location of a closed tab is gone (`019` FR-008).
        case closedTabUnavailable
        /// Tabs of the last run that were not saved or not found (`019` FR-008a).
        case tabsNotRestored
        /// How a recognition ended without a result (`019` FR-012).
        case recognition
        /// Which pages now stand side by side (`020`).
        case pagePairing
    }

    public let kind: Kind
    public private(set) var text: String
    private let message: LocalizedMessage

    init(kind: Kind, message: LocalizedMessage, locale: AppLocale) {
        self.kind = kind
        self.message = message
        text = message.text(in: locale)
    }

    /// The same notice, in whatever language it is shown.
    func isSame(as other: GalleryNotice) -> Bool { kind == other.kind && message == other.message }

    mutating func translate(to locale: AppLocale) { text = message.text(in: locale) }
}

/// Container / history / boundary state for one window (`017`, `T026`).
/// Pure decisions live in Core (`SiblingContainerNavigator`, `NavigationHistory`,
/// `BoundaryAdvanceArbiter`, `ShortcutGate`); this class only holds their state.
@MainActor
public final class GalleryNavigationModel: ObservableObject {
    @Published public internal(set) var history = NavigationHistory()
    @Published public internal(set) var notice: GalleryNotice?
    /// The language setting; a shown notice follows it.
    var locale: AppLocale = .system {
        didSet { notice?.translate(to: locale) }
    }
    public internal(set) var arbiter: BoundaryAdvanceArbiter
    public let navigator: SiblingContainerNavigator

    /// Where to return when the password prompt of an entered archive is cancelled.
    var pendingRestore: HistoryEntry?
    /// History entry recorded only once an encrypted archive is unlocked.
    var pendingPush: HistoryEntry?
    private struct Look {
        let direction: FolderNavigationDirection
        /// Not for the first press at the last picture, which only shows the hint.
        let leadsThere: Bool
    }
    /// Commands that still look for the next folder or archive, which reads archives and can take long. Whatever the user
    /// does later gives them up (`019` T170).
    private var looks: [UUID: Look] = [:]
    var isLooking: Bool { !looks.isEmpty }
    /// Ends an active `.search` `PlaceOpening` when a file command calls `giveUpLooks()` (`027` T018).
    var onGiveUpSearch: (@MainActor () -> Void)?
    private var noticeClearTask: Task<Void, Never>?
    /// Speaks with VoiceOver. Every announcement of the window goes through this, so that tests hear it.
    var announce: @MainActor (String, AccessibilityAnnouncer.Priority) -> Void = { AccessibilityAnnouncer.announce($0, priority: $1) }

    public init(qualifier: ArchiveQualifying, clock: MonotonicClock = SystemMonotonicClock()) {
        self.navigator = SiblingContainerNavigator(qualifier: qualifier)
        self.arbiter = BoundaryAdvanceArbiter(clock: clock)
    }

    /// `spoken` is announced together with the notice, because a second announcement cuts the first one off.
    func post(_ kind: GalleryNotice.Kind, _ message: LocalizedMessage, after spoken: String? = nil) {
        let posted = GalleryNotice(kind: kind, message: message, locale: locale)
        notice = posted
        announce([spoken, posted.text].compactMap(\.self).joined(separator: " "), .high)
        noticeClearTask?.cancel()
        noticeClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, let self, self.notice?.isSame(as: posted) == true else { return }
            self.notice = nil
        }
    }

    /// With `confirmsHint`, a second look in the same direction leads there too: it confirms the hint that the first one is
    /// about to show.
    func beginLook(_ direction: FolderNavigationDirection, leadsThere: Bool, confirmsHint: Bool) -> UUID {
        let id = UUID()
        looks[id] = Look(direction: direction, leadsThere: leadsThere || (confirmsHint && looks.values.contains { $0.direction == direction }))
        return id
    }

    /// `false` when the look was given up meanwhile.
    func endLook(_ id: UUID) -> Bool { looks.removeValue(forKey: id) != nil }

    /// Returns whether one of them would have led to another location.
    @discardableResult
    func giveUpLooks() -> Bool {
        let hadLeading = looks.values.contains(where: \.leadsThere)
        looks = [:]
        onGiveUpSearch?()
        return hadLeading
    }

    func clearNotice() {
        noticeClearTask?.cancel()
        notice = nil
    }
}

/// Unmodified letter keys of the gallery (Q18): `A` previous container, `D` next container.
public enum GalleryKeyMap {
    /// Only an unmodified `←`/`→` (key codes 123/124) is the confirming second press (FR-005).
    public static func keepsBoundaryArmed(keyCode: UInt16, hasModifiers: Bool) -> Bool {
        !hasModifiers && (keyCode == 123 || keyCode == 124)
    }

    /// The Latin letter of a key press whatever the input source: a Korean layout reports `ㅈ` for
    /// the `W` key, so its `⌘` layer (`w`) is used instead, then the ANSI key position.
    public static func shortcutLetter(for event: NSEvent) -> String? {
        shortcutLetter(
            characters: event.charactersIgnoringModifiers,
            commandCharacters: event.characters(byApplyingModifiers: .command),
            keyCode: event.keyCode
        )
    }

    static func shortcutLetter(characters: String?, commandCharacters: String?, keyCode: UInt16) -> String? {
        if let characters, !characters.isEmpty, characters.allSatisfy(\.isASCII) { return characters.lowercased() }
        if let commandCharacters, !commandCharacters.isEmpty, commandCharacters.allSatisfy(\.isASCII) {
            return commandCharacters.lowercased()
        }
        switch keyCode {
        case 0: return "a"
        case 1: return "s"
        case 2: return "d"
        case 3: return "f"
        case 13: return "w"
        default: return nil
        }
    }

    public static func containerJumpDirection(for characters: String?) -> FolderNavigationDirection? {
        switch characters?.lowercased() {
        case "a": return .previous
        case "d": return .next
        default: return nil
        }
    }

    /// `W` / `S` (`018`, FR-010, contract C3): unmodified keys only (the caller checks modifiers).
    public static func keyCommand(for characters: String?) -> GalleryCommand? {
        switch characters?.lowercased() {
        case "w": return .goUpKey
        case "s": return .historyBackKey
        default: return nil
        }
    }
}

// MARK: - MacViewerModel orchestration (FR-005, FR-006, Q10, Q13, Q17, Q18, Q25)

extension MacViewerModel {
    /// The container the session currently shows, or `nil` without folder consent.
    public var currentContainer: ContainerLocation? {
        guard let root = authorizedParentRootURL else { return nil }
        if let shown = shownPlace {
            switch session.accessMode {
            case .folder:
                return ContainerLocation.canonicalFolder(shown.url, canonicalRoot: shown.root)
            case .archive:
                return ContainerLocation.canonicalArchive(shown.url, canonicalRoot: shown.root)
            case .singleFile:
                return nil
            }
        }
        switch session.accessMode {
        case .folder(let url, _):
            return ContainerLocation.canonicalFolder(url, canonicalRoot: root)
        case .archive(let url, _):
            return ContainerLocation.canonicalArchive(url, canonicalRoot: root)
        case .singleFile:
            return nil
        }
    }

    public var shortcutContext: ShortcutContext {
        let access: GateAccessMode
        switch session.accessMode {
        case .singleFile: access = .singleFile
        case .folder: access = authorizedParentRootURL == nil ? .singleFile : .folder
        case .archive: access = currentContainer == nil ? .singleFile : .archive
        }
        var atRoot = false
        if case .folder(let url)? = currentContainer {
            if let shown = shownPlace {
                atRoot = ContainerLocation.normalizeCanonicalPath(url.path) == shown.rootPath
            } else if let root = authorizedParentRootURL {
                atRoot = ContainerLocation.normalizeCanonicalPath(url.path) == ContainerLocation.normalizeCanonicalPath(root.path)
            }
        }
        return ShortcutContext(
            isTrashOverlay: isTrashConfirmationPresented,
            isPasswordOverlay: isArchivePasswordPresented,
            isRenameOverlay: isRenamePresented,
            isTextInputFocused: isTextInputFocused,
            isNewFolderPromptOverlay: newFolderPrompt != nil,
            isBatchProgressOverlay: batchRunner.isRunning,
            isAddressOverlay: addressConfirmation != nil,
            isWebMScrubberFocused: isWebMScrubberFocused,
            accessMode: access,
            viewMode: viewMode == .browser ? .browser : .single,
            isAtAuthorizedRoot: atRoot,
            isZoomedBeyondFit: session.zoomScale > 1.0001
        )
    }

    /// IDs of the active navigation set (the filtered set while a filter is active, Q7).
    public var navigationEntryIDs: [String] {
        filteredEntries.map(\.entry.id)
    }

    // MARK: Opening containers

    public func openContainer(
        _ location: ContainerLocation,
        origin: NavigationOrigin,
        landing: BoundaryLandingPosition = .first,
        selectedItemID: String? = nil,
        restoreTo explicitRestore: HistoryEntry? = nil,
        history moved: NavigationHistory? = nil
    ) async {
        guard let root = authorizedParentRootURL, location.isInside(root: root),
              !refuseWhileBatchRuns() else { return }
        gallery.arbiter.disarm()
        let previous = currentContainer
        let carriesOver = origin != .restore && location != previous
        // Filters and history change only when the location is really opened (`019` T105).
        var history = gallery.history
        var leaving: HistoryEntry?
        func anchor() {
            history = moved ?? gallery.history
            // Anchor the location we are leaving in history before moving on.
            if origin.recordsHistory, let previous {
                if history.current?.location != previous { history.push(HistoryEntry(location: previous)) }
                history.updateCurrent(scrollAnchorID: session.currentEntry?.id, selectedItemID: session.currentEntry?.id)
            }
            leaving = explicitRestore ?? previous.map {
                HistoryEntry(location: $0, scrollAnchorID: session.currentEntry?.id, selectedItemID: session.currentEntry?.id)
            }
        }
        let newEntry = HistoryEntry(location: location)

        switch location {
        case .folder(let url):
            let kept = carryOver
            guard await loadFolder(
                url: url,
                persistBookmark: false,
                acquireSecurityScope: false,
                authorizedParentRoot: root,
                landing: landing,
                selectedItemID: selectedItemID,
                willLeave: {
                    anchor()
                    if carriesOver { applyCarryOverPolicy() }
                }
            ) == .opened else {
                carryOver = kept
                return
            }
            if origin.recordsHistory { history.push(newEntry) }
            gallery.history = history
        case .archive(let url, _):
            guard await loadArchive(
                url: url,
                acquireSecurityScope: false,
                authorizedRoot: root,
                landing: landing,
                selectedItemID: selectedItemID,
                willLeave: anchor
            ) == .opened else { return }
            if carriesOver { applyCarryOverPolicy() }
            if isArchivePasswordPresented {
                gallery.pendingRestore = leaving
                gallery.pendingPush = origin.recordsHistory ? newEntry : nil
            } else if origin.recordsHistory {
                history.push(newEntry)
            }
            gallery.history = history
        }
    }

    /// Records the encrypted archive in history once it has been unlocked.
    func commitPendingArchiveHistory() {
        if let push = gallery.pendingPush { gallery.history.push(push) }
        gallery.pendingPush = nil
        gallery.pendingRestore = nil
    }

    /// Password Cancel: return to the previous container, scroll anchor and selection (contract C2).
    public func cancelArchivePasswordAndRestore() async {
        let restore = gallery.pendingRestore
        gallery.pendingRestore = nil
        gallery.pendingPush = nil
        clearActiveArchivePassword()
        guard let restore else { return }
        await openContainer(restore.location, origin: .restore, selectedItemID: restore.selectedItemID)
    }

    // MARK: Commands

    @discardableResult
    private func gate(_ command: GalleryCommand) -> Bool {
        switch ShortcutGate.decide(command, context: shortcutContext) {
        case .allow:
            return true
        case .deny:
            return false
        case .needsFolderAccess:
            gallery.post(.needsFolderAccess, .key("container.grantFolderAccess"))
            return false
        }
    }

    /// `⌘↑` Go Up (Q13): archive → its folder, folder → parent; disabled at the root.
    public func goUp() async {
        guard gate(.goUp), let root = authorizedParentRootURL else { return }
        let parent: ContainerLocation?
        if let shown = shownPlace {
            parent = currentContainer?.canonicalParent(canonicalRoot: shown.root)
        } else {
            parent = currentContainer?.parent(authorizedRoot: root)
        }
        guard let parent else { return }
        await openContainer(parent, origin: .goUp)
    }

    public func navigateBack() async {
        guard gate(.historyBack) else { return }
        await moveInHistory(forward: false)
    }

    public func navigateForward() async {
        guard gate(.historyForward) else { return }
        await moveInHistory(forward: true)
    }

    private func moveInHistory(forward: Bool) async {
        guard let root = authorizedParentRootURL else { return }
        let leaving = currentContainer.map {
            HistoryEntry(location: $0, scrollAnchorID: session.currentEntry?.id, selectedItemID: session.currentEntry?.id)
        }
        var history = gallery.history
        if let current = currentContainer, history.current?.location == current {
            history.updateCurrent(scrollAnchorID: session.currentEntry?.id, selectedItemID: session.currentEntry?.id)
        }
        let step = forward ? 1 : -1
        var indices: [Int] = []
        var idx = history.cursor + step
        while history.entries.indices.contains(idx) {
            if history.entries[idx].location.isInside(root: root) {
                indices.append(idx)
            }
            idx += step
        }
        guard !indices.isEmpty else { return }

        let firstCandidate = history.entries[indices[0]]
        guard let (openingID, cancellation) = beginSearchOpening(url: firstCandidate.location.url) else { return }
        let reader = context.placeReader
        let bookmark = await Self.makeSearchBookmark(for: root, reader: reader)
        guard !cancellation.isCancelled, archiveOpening?.id == openingID else { return }
        guard let bookmark else {
            endSearchOpening(id: openingID)
            diagnostic = .key("error.placeUnread", name: firstCandidate.location.displayName)
            return
        }

        var chosenIndex: Int?
        var unreadableName: String?
        for candidateIndex in indices {
            let entry = history.entries[candidateIndex]
            let checkResult = await Self.checkHistoryEntry(
                url: entry.location.url,
                bookmark: bookmark,
                reader: reader,
                cancellation: cancellation
            )
            guard !cancellation.isCancelled, archiveOpening?.id == openingID else { return }
            switch checkResult {
            case .exists:
                chosenIndex = candidateIndex
            case .missing:
                continue
            case .unreadable:
                unreadableName = entry.location.displayName
            }
            if chosenIndex != nil || unreadableName != nil { break }
        }

        guard archiveOpening?.id == openingID else { return }
        endSearchOpening(id: openingID)
        guard let chosenIndex else {
            if let unreadableName {
                diagnostic = .key("error.placeUnread", name: unreadableName)
            }
            return
        }
        let chosenEntry = history.entries[chosenIndex]
        let target = forward
            ? history.forward(isValid: { $0 == chosenEntry })
            : history.back(isValid: { $0 == chosenEntry })
        guard let target else { return }
        await openContainer(target.location, origin: .history, selectedItemID: target.selectedItemID, restoreTo: leaving, history: history)
    }

    /// `⌥←`/`⌥→`, `A`/`D`, side buttons: immediate jump to the first image (Q18).
    public func jumpContainer(_ direction: FolderNavigationDirection) async {
        let command: GalleryCommand = direction == .next ? .containerJumpNext : .containerJumpPrevious
        guard gate(command), let root = authorizedParentRootURL, let current = currentContainer else { return }
        gallery.arbiter.disarm()
        defer { askForWaitingPassword() }
        let found = await look(command, leadsThere: true, from: current, root: root, direction: direction)
        guard found.isWanted else { return }
        switch found.result {
        case .found(let target):
            await openContainer(target, origin: .jump, landing: .first)
            sayOpened(target)
        case .unreadable(let name):
            diagnostic = .key("error.placeUnread", name: name)
        case .none:
            break
        }
    }

    /// Finds the next folder or archive off the main actor and off Swift's cooperative pool (`027` T018).
    /// When `leadsThere` is `true`, runs as a `PlaceOpening` of kind `.search` with `1 s` notice and `30 s` timeout.
    /// Hint-only lookups (`leadsThere == false`) show no waiting text.
    private func look(
        _ command: GalleryCommand, leadsThere: Bool, from location: ContainerLocation, root: URL, direction: FolderNavigationDirection
    ) async -> (result: SiblingSearchResult, isWanted: Bool) {
        let searchSession: (openingID: UUID, cancellation: SearchCancellation)?
        if leadsThere {
            let savedArbiter = gallery.arbiter
            // Must run before `gallery.beginLook(...)` because `beginPlaceOpening` calls `closeFilePrompts()`
            // which calls `gallery.giveUpLooks()`.
            guard let started = beginSearchOpening(url: location.url) else {
                return (.none, false)
            }
            // Keep boundary-confirmation state intact when confirming a pending ←/→ hint.
            if command == .nextItem || command == .previousItem {
                gallery.arbiter = savedArbiter
            }
            searchSession = started
        } else {
            searchSession = nil
        }

        let id = gallery.beginLook(direction, leadsThere: leadsThere, confirmsHint: settings.containerBoundaryBehavior == .confirmThenAdvance)
        let cancellation = searchSession?.cancellation ?? SearchCancellation()
        let reader = context.placeReader
        let readingClass: PlaceReadingClass = leadsThere ? .chosen : .background
        let bookmark = await Self.makeSearchBookmark(for: root, reader: reader)
        if cancellation.isCancelled {
            _ = gallery.endLook(id)
            return (.none, false)
        }

        let result: SiblingSearchResult
        if let bookmark {
            let listing = PlaceReaderSiblingListing(
                reader: reader,
                bookmark: bookmark,
                readingClass: readingClass,
                cancellation: cancellation
            )
            result = await gallery.navigator.searchAdjacent(
                from: location,
                root: root,
                direction: direction,
                naturalSortMode: settings.naturalSortMode,
                listing: listing
            )
        } else {
            let parentName = location.parentFolderURL?.lastPathComponent ?? location.displayName
            result = .unreadable(name: parentName)
        }

        let openingStillActive: Bool
        if let searchSession {
            openingStillActive = !cancellation.isCancelled && archiveOpening?.id == searchSession.openingID
            if openingStillActive {
                endSearchOpening(id: searchSession.openingID)
            }
        } else {
            openingStillActive = true
        }
        let stillWanted = gallery.endLook(id) && openingStillActive && ShortcutGate.allows(command, context: shortcutContext)
        return (result, stillWanted)
    }

    private func beginSearchOpening(url: URL) -> (openingID: UUID, cancellation: SearchCancellation)? {
        let clock = MacViewerModel.openingNoticeClock
        let timeout = MacViewerModel.folderTimeoutDelay
        guard let openingID = beginPlaceOpening(url: url, kind: .search, clock: clock, delay: MacViewerModel.openingNoticeDelay, timeout: timeout) else {
            return nil
        }
        let cancellation = SearchCancellation()
        archiveOpening?.cancelWait = { cancellation.cancel() }
        gallery.onGiveUpSearch = { [weak self] in
            guard let self, self.archiveOpening?.id == openingID else { return }
            cancellation.cancel()
            self.cancelActiveOpening()
            self.askForWaitingPassword()
        }
        Task { @MainActor [weak self] in
            try? await clock.sleep(timeout)
            guard let self, let current = self.archiveOpening, current.id == openingID else { return }
            cancellation.cancel()
            self.cancelActiveOpening()
            self.diagnostic = .key("missing.noAnswer", name: current.name)
            if let tornDownVideoID = current.tornDownVideoID { self.restoreTornDownVideoIfCurrent(tornDownVideoID) }
            self.askForWaitingPassword()
        }
        return (openingID, cancellation)
    }

    private func endSearchOpening(id: UUID) {
        guard archiveOpening?.id == id else { return }
        archiveOpening = nil
        gallery.onGiveUpSearch = nil
    }

    /// Only when the window shows it: an opening can fail, be cancelled, refused, or overtaken (`019` T138).
    /// An archive that asks for its password is shown.
    private func sayOpened(_ target: ContainerLocation) {
        guard currentContainer == target, missingLocation == nil else { return }
        gallery.post(.jumped, .key("container.opened", name: target.displayName))
    }

    /// Mouse buttons 3/4 per `mouseSideButtonAction` (Q18).
    public func handleSideButton(_ direction: FolderNavigationDirection) async {
        switch settings.mouseSideButtonAction {
        case .containerJump:
            await jumpContainer(direction)
        case .history:
            if direction == .previous { await navigateBack() } else { await navigateForward() }
        }
    }

    /// Manual `←`/`→` with the Q17 boundary behavior. Slideshow advancement never comes here.
    public func navigateItem(_ direction: FolderNavigationDirection) async {
        let command: GalleryCommand = direction == .next ? .nextItem : .previousItem
        guard gate(command) else { return }
        var navigationSet = navigationEntryIDs

        guard let root = authorizedParentRootURL, let current = currentContainer else {
            // Single-file mode or a directly opened archive: pre-`017` behavior.
            if direction == .next { nextImage() } else { previousImage() }
            return
        }

        let atBoundary = BoundaryAdvanceArbiter.isAtBoundary(
            currentID: session.currentEntry?.id, navigationSet: navigationSet, direction: direction
        )
        guard atBoundary else {
            gallery.arbiter.disarm()
            stepWithin(navigationSet, direction: direction)
            return
        }

        defer { askForWaitingPassword() }
        let behavior = settings.containerBoundaryBehavior
        var target: ContainerLocation?
        if behavior != .wrapWithinContainer {
            let leadsThere = behavior == .autoAdvance || gallery.arbiter.isWaitingForConfirmation(direction)
            let found = await look(command, leadsThere: leadsThere, from: current, root: root, direction: direction)
            // Another picture may be shown by now, or another filter may hold.
            navigationSet = navigationEntryIDs
            guard found.isWanted, BoundaryAdvanceArbiter.isAtBoundary(
                currentID: session.currentEntry?.id, navigationSet: navigationSet, direction: direction
            ) else { return }
            switch found.result {
            case .found(let loc):
                target = loc
            case .unreadable(let name):
                if leadsThere {
                    diagnostic = .key("error.placeUnread", name: name)
                }
                return
            case .none:
                target = nil
            }
        }

        switch gallery.arbiter.handlePress(direction, isAtBoundary: true, target: target, behavior: behavior) {
        case .notAtBoundary:
            stepWithin(navigationSet, direction: direction)
        case .wrap:
            wrapWithin(navigationSet, direction: direction)
        case .armed(let t, let d):
            let key = d == .next ? "boundary.hintNext" : "boundary.hintPrevious"
            gallery.post(.boundaryHint, .key(key, name: t.displayName))
        case .advance(let t, let d):
            await openContainer(t, origin: .boundary, landing: BoundaryAdvanceArbiter.landingPosition(for: d))
            sayOpened(t)
        case .noMoreItems(let d):
            gallery.post(.noMoreItems, .key(d == .next ? "boundary.noMoreNext" : "boundary.noMorePrevious"))
        }
    }

    private func stepWithin(_ ids: [String], direction: FolderNavigationDirection) {
        guard !ids.isEmpty else { return }
        let targetID: String
        if let currentID = session.currentEntry?.id, let i = ids.firstIndex(of: currentID) {
            let next = direction == .next ? i + 1 : i - 1
            guard ids.indices.contains(next) else { return }
            targetID = ids[next]
        } else {
            targetID = direction == .next ? ids[0] : ids[ids.count - 1]
        }
        if let index = session.entries.firstIndex(where: { $0.id == targetID }) {
            selectEntry(at: index)
        }
    }

    private func wrapWithin(_ ids: [String], direction: FolderNavigationDirection) {
        guard let targetID = direction == .next ? ids.first : ids.last,
              let index = session.entries.firstIndex(where: { $0.id == targetID }) else { return }
        selectEntry(at: index)
    }

    /// Selects the landing entry after a container opens: an explicit ID wins, then first/last.
    func landingIndex(in entries: [ImageEntry], landing: BoundaryLandingPosition, selectedItemID: String?) -> Int? {
        guard !entries.isEmpty else { return nil }
        if let selectedItemID, let index = entries.firstIndex(where: { $0.id == selectedItemID }) {
            return index
        }
        return landing == .last ? entries.count - 1 : 0
    }
}

extension MacViewerModel {
    /// `018` US3: runs a gesture or `W`/`S` command through the same gate as its keyboard twin
    /// (`⌘←`/`⌘→`-free container jump, `⌘↑`, `⌘[`). These count as non-boundary input (contract C2/C3).
    public func runInputCommand(_ command: GalleryCommand) async {
        noteNonBoundaryInput()
        guard ShortcutGate.decide(command, context: shortcutContext) != .deny else { return }
        switch command {
        case .containerJumpPrevious: await jumpContainer(.previous)
        case .containerJumpNext: await jumpContainer(.next)
        case .goUp, .goUpKey: await goUp()
        case .historyBack, .historyBackKey: await navigateBack()
        default: break
        }
    }

    /// Edge click (FR-012): boundary input like `←`/`→`, so it keeps the `017` hint armed.
    public func runEdgeClick(_ action: EdgeClickAction) async {
        await navigateSpreadStep(action == .next ? .next : .previous)
    }

    /// FR-005 / Q17: any input other than the confirming `←`/`→` disarms a pending boundary hint.
    public func noteNonBoundaryInput() {
        guard gallery.arbiter.isArmed else { return }
        gallery.arbiter.disarm()
        if gallery.notice?.kind == .boundaryHint { gallery.notice = nil }
    }

    // MARK: - Search helpers (027 T018)

    private enum HistoryCheckOutcome: Sendable {
        case exists
        case missing
        case unreadable
    }

    private nonisolated static func makeSearchBookmark(for root: URL, reader: PlaceReader) async -> Data? {
        await withCheckedContinuation { continuation in
            let access = reader.access
            let thread = Thread {
                continuation.resume(returning: try? access.plainBookmark(root))
            }
            thread.name = "Search bookmark"
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    private nonisolated static func checkHistoryEntry(
        url: URL,
        bookmark: Data,
        reader: PlaceReader,
        cancellation: SearchCancellation
    ) async -> HistoryCheckOutcome {
        if cancellation.isCancelled { return .unreadable }
        return await withCheckedContinuation { continuation in
            let resolved = Mutex<Bool>(false)
            let finish: @Sendable (HistoryCheckOutcome) -> Void = { outcome in
                let shouldResume = resolved.withLock { done -> Bool in
                    guard !done else { return false }
                    done = true
                    return true
                }
                if shouldResume { continuation.resume(returning: outcome) }
            }
            cancellation.register { finish(.unreadable) }
            let access = reader.access
            let thread = Thread {
                if cancellation.isCancelled {
                    finish(.unreadable)
                    return
                }
                access.itemKind(bookmark, url.path) { result in
                    switch result {
                    case .success:
                        finish(.exists)
                    case .failure(.notFound), .failure(.unsupportedFormat):
                        finish(.missing)
                    case .failure:
                        finish(.unreadable)
                    }
                }
            }
            thread.name = "History target check"
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }
}

/// Thread-safe cancellation token shared by a `.search` `PlaceOpening` and its in-flight reader calls (`027` T018).
private final class SearchCancellation: Sendable {
    private struct State {
        var cancelled = false
        var handlers: [@Sendable () -> Void] = []
        var waiterIDs: [UInt64] = []
        var cancelWaiter: (@Sendable (UInt64) -> Void)?
    }

    private let state = Mutex<State>(State())

    var isCancelled: Bool {
        state.withLock { $0.cancelled }
    }

    func register(_ handler: @escaping @Sendable () -> Void) {
        let callNow = state.withLock { s -> Bool in
            if s.cancelled { return true }
            s.handlers.append(handler)
            return false
        }
        if callNow { handler() }
    }

    func registerWaiter(_ waiterID: UInt64, cancel: @escaping @Sendable (UInt64) -> Void) {
        let callNow = state.withLock { s -> Bool in
            if s.cancelled { return true }
            s.cancelWaiter = cancel
            s.waiterIDs.append(waiterID)
            return false
        }
        if callNow { cancel(waiterID) }
    }

    func cancel() {
        let (handlers, waiterIDs, cancelWaiter) = state.withLock { s -> ([@Sendable () -> Void], [UInt64], (@Sendable (UInt64) -> Void)?) in
            guard !s.cancelled else { return ([], [], nil) }
            s.cancelled = true
            let h = s.handlers
            let w = s.waiterIDs
            let c = s.cancelWaiter
            s.handlers.removeAll()
            s.waiterIDs.removeAll()
            s.cancelWaiter = nil
            return (h, w, c)
        }
        if let cancelWaiter {
            for id in waiterIDs { cancelWaiter(id) }
        }
        for handler in handlers { handler() }
    }
}

/// `SiblingDirectoryListing` backed by `PlaceReader` so sibling searches never read the disk
/// on the main actor or Swift's cooperative thread pool (`027` T018).
private struct PlaceReaderSiblingListing: SiblingDirectoryListing {
    let reader: PlaceReader
    let bookmark: Data
    let readingClass: PlaceReadingClass
    let cancellation: SearchCancellation

    func listDirectChildren(of folder: URL, sortMode: NaturalSortMode) async throws -> [SiblingChildEntry] {
        if cancellation.isCancelled { throw PlaceReaderError.cancelled }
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
            cancellation.register { finish(.failure(.cancelled)) }
            let waiterID = reader.listFolder(
                bookmark: bookmark,
                url: folder,
                recursive: false,
                sortMode: sortMode,
                readingClass: readingClass,
                accessID: nil
            ) { outcome in
                finish(outcome)
            }
            let r = reader
            cancellation.registerWaiter(waiterID) { id in
                r.cancel(waiterID: id)
            }
        }

        let reading = try result.get()
        var children: [SiblingChildEntry] = []
        children.reserveCapacity(reading.cards.count + reading.entries.count)
        for item in reading.cards {
            let kind: SiblingChildEntry.Kind
            switch item.kind {
            case .folder: kind = .folder
            case .archive: kind = .archive
            case .image, .video, .unsupported: continue
            }
            children.append(SiblingChildEntry(
                url: reading.url.appendingPathComponent(item.id, isDirectory: kind == .folder),
                name: item.name,
                kind: kind
            ))
        }
        for item in reading.entries where !item.id.contains("/") {
            let kind: SiblingChildEntry.Kind
            switch item.kind {
            case .image: kind = .image
            case .video: kind = .video
            case .folder, .archive, .unsupported: continue
            }
            children.append(SiblingChildEntry(
                url: reading.url.appendingPathComponent(item.id, isDirectory: false),
                name: item.name,
                kind: kind
            ))
        }
        return children
    }
}
