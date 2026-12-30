import AppKit
import Foundation
import ImageViewerCore

/// `018` New Folder from Selection prompt state (contract C8).
public struct NewFolderPromptState: Equatable, Sendable {
    public var name: String
    public var error: String?
    public let itemIDs: [String]
    /// What `error` says, so it can follow a change of the language setting.
    var failure: LocalizedMessage?

    mutating func fail(_ failure: LocalizedMessage, locale: AppLocale) {
        self.failure = failure
        error = failure.text(in: locale)
    }

    mutating func translate(to locale: AppLocale) {
        if error != nil, let failure { error = failure.text(in: locale) }
    }
}

/// `018` batch Trash confirmation: the count and the first three names (contract C7).
public struct BatchTrashConfirmation: Equatable, Sendable {
    public let itemIDs: [String]
    public let sampleNames: [String]
    public var count: Int { itemIDs.count }
}

/// One item a batch Trash or Move relocated, and where it is now.
struct BatchRelocation: Sendable {
    let item: BrowserItem
    let newURL: URL
}

/// Browser multi-selection and batch actions (`018` US4, FR-014–FR-017, contracts C6–C9).
extension MacViewerModel {
    // MARK: Selection (C6)

    public var browserVisibleOrder: [String] { browserItems.map(\.id) }

    /// The selected items in visible order.
    public var selectedBrowserItems: [BrowserItem] {
        let selected = Set(browserSelection.ids)
        return browserItems.filter { selected.contains($0.id) }
    }

    /// The "N selected" label, or nil while nothing is selected.
    public var browserSelectionLabel: String? {
        browserSelection.isEmpty ? nil : String(format: localized("selection.count"), browserSelection.count)
    }

    /// A modal overlay or a running batch blocks card clicks (FR-019, T071). Focus in the `⌘F`
    /// field does not: a click there still opens the card (`017`).
    var isBrowserInputBlocked: Bool {
        var context = shortcutContext
        context.isTextInputFocused = false
        return context.hasBlockingFocus
    }

    /// Card click: `⌘` toggles, `Shift` extends, a plain click clears and opens (`017` Q4).
    public func browserClick(_ item: BrowserItem, command: Bool, shift: Bool) async {
        guard !isBrowserInputBlocked else { return }
        noteNonBoundaryInput()
        if command {
            browserSelection.toggle(item.id)
        } else if shift {
            browserSelection.extend(to: item.id, in: browserVisibleOrder)
        } else {
            browserSelection.clear()
            await openBrowserItem(item)
        }
    }

    /// `⌘A` in the browser: every visible (filter-respecting) item, through the gate.
    @discardableResult
    public func selectAllBrowserItems() -> Bool {
        guard viewMode == .browser, !shortcutContext.hasBlockingFocus else { return false }
        browserSelection.selectAll(browserVisibleOrder)
        return true
    }

    /// `Esc` or a click on empty space.
    @discardableResult
    public func clearBrowserSelection() -> Bool {
        guard !browserSelection.isEmpty else { return false }
        browserSelection.clear()
        return true
    }

    /// The items an action from `item`'s context menu applies to: the selection when `item`
    /// belongs to it, else `item` alone (which becomes the selection, as in Finder).
    public func actionTargets(for item: BrowserItem) -> [BrowserItem] {
        if browserSelection.contains(item.id) { return selectedBrowserItems }
        browserSelection.clear()
        browserSelection.toggle(item.id)
        return [item]
    }

    /// Mutating actions are disabled inside a `.zip`/`.cbz` (C7).
    public var isSelectionMutable: Bool { !isArchiveSession }

    /// Media entries among `items`, with their current session index.
    func mediaEntries(_ items: [BrowserItem]) -> [(entry: ImageEntry, index: Int)] {
        let indexes = Dictionary(session.entries.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        return items.compactMap { item in
            guard let entry = item.entry, let index = indexes[entry.id] else { return nil }
            return (entry, index)
        }
    }

    // MARK: Batch Trash (C7, follow-up Q1: B)

    /// `n >= 2` always confirms; `n == 1` follows `confirmBeforeTrash`.
    public func requestBatchTrash(_ items: [BrowserItem]) async {
        guard isSelectionMutable else {
            diagnostic = .key("error.archiveReadOnly")
            return
        }
        guard !isBrowserInputBlocked, !items.isEmpty, !refuseWhileOthersWork() else { return }
        if case .singleFile = session.accessMode {
            // The only card is the opened file: the `015` single-file rules apply (T087).
            requestMoveToTrash()
            return
        }
        stopSlideshow()
        videoController.teardown()
        if items.count >= 2 || settings.confirmBeforeTrash {
            askBeforeTrashing(items)
        } else {
            await runBatchTrash(items)
        }
    }

    private func askBeforeTrashing(_ items: [BrowserItem]) {
        makeWayForPrompt()
        promptFiles = WatchedFiles(items.map(\.url), knownFolders: knownCanonicalFolders)
        batchTrashConfirmation = BatchTrashConfirmation(
            itemIDs: items.map(\.id),
            sampleNames: items.prefix(3).map { LogRedactor.sanitize($0.name) }
        )
    }

    public func confirmBatchTrash() async {
        guard let confirmation = batchTrashConfirmation else { return }
        batchTrashConfirmation = nil
        guard !refuseWhileOthersWork() else { return }
        // The items may have changed while the question was open (`019`, Constitution VII). A file
        // counts only as the very file of the question, not as another one with its name.
        let asked = promptFiles
        promptFiles = WatchedFiles()
        let cards = browserItems
        var items = asked.presentItems(of: cards, ids: confirmation.itemIDs)
        if items.count != confirmation.count {
            // Not in the order of the question any more, or some are gone.
            let (ids, present) = (Set(confirmation.itemIDs), asked.present)
            items = cards.filter { ids.contains($0.id) && present.contains($0.url.path) }
        }
        guard items.count == confirmation.count else {
            if !items.isEmpty { askBeforeTrashing(items) }
            else { diagnostic = .key(asked.present.isEmpty ? "error.trashMissing" : "error.notListed") }
            return
        }
        await runBatchTrash(items)
    }

    public func cancelBatchTrash() {
        batchTrashConfirmation = nil
    }

    func runBatchTrash(_ items: [BrowserItem]) async {
        guard case .folder(let rootURL, _) = session.accessMode else {
            diagnostic = .key("error.archiveReadOnly")
            return
        }
        guard !items.isEmpty, !batchRunner.isRunning, beginFileOperation(on: [volumeLockKey(for: items[0].url)]) else { return }
        defer { endFileOperation() }
        decodeTask?.cancel()
        let trash = trashOperator
        let key = volumeLockKey(for: items[0].url)
        let outcome = await batchRunner.run(
            kind: .trash,
            items: items,
            volumeKey: key,
            name: { $0.name },
            perform: { item -> BatchRelocation in
                guard (try? PathGuard.validateContainedItem(item.url, inside: rootURL)) != nil else {
                    throw TrashDeletionError.outsideAuthorizedRoot
                }
                return BatchRelocation(item: item, newURL: try trash.moveToTrash(at: item.url))
            },
            rollback: { try trash.restoreFromTrash(at: $0.newURL, to: $0.item.url) }
        )
        await finishRelocation(outcome, items: items) { relocation, entry, index in
            guard let entry else { return .containerTrash(originalURL: relocation.item.url, trashedURL: relocation.newURL) }
            return .trash(entry: entry, originalIndex: index, originalURL: relocation.item.url,
                          trashedURL: relocation.newURL, isSingleFileMode: false)
        }
    }

    // MARK: Batch Move / Copy (C7)

    public func moveItems(_ items: [BrowserItem], to destinationFolderURL: URL? = nil) async {
        guard isSelectionMutable else {
            diagnostic = .key("error.archiveReadOnly")
            return
        }
        guard !items.isEmpty, !isBrowserInputBlocked, !refuseWhileOthersWork(), !refuseWhileOpeningArchive() else { return }
        stopSlideshow()
        guard let folderURL = destinationFolderURL
            ?? clipboardPresenter.chooseDestinationFolder(suggestedURL: items[0].url.deletingLastPathComponent()),
            !isBrowserInputBlocked,
            beginFileOperation(on: [volumeLockKey(for: items[0].url), volumeLockKey(for: folderURL)])
        else { return }
        defer { endFileOperation() }
        let access = context.access.grant(for: folderURL)
        decodeTask?.cancel()
        let organizer = fileOrganizer
        let key = volumeLockKey(for: items[0].url)
        let outcome = await batchRunner.run(
            kind: .move,
            items: items,
            volumeKey: key,
            name: { $0.name },
            perform: { item -> BatchRelocation in
                let destination = folderURL.appendingPathComponent(item.url.lastPathComponent, isDirectory: false)
                try organizer.moveItem(at: item.url, to: destination)
                return BatchRelocation(item: item, newURL: destination)
            },
            rollback: { try organizer.moveItem(at: $0.newURL, to: $0.item.url) }
        )
        await finishRelocation(outcome, items: items, movedTo: folderURL, retaining: access) { relocation, entry, index in
            guard let entry else { return .containerMove(originalURL: relocation.item.url, movedURL: relocation.newURL) }
            return .move(entry: entry, originalIndex: index, originalURL: relocation.item.url, movedURL: relocation.newURL)
        }
    }

    /// Batch Copy is not undoable (`015`); a cancelled copy moves its created copies to the Trash.
    public func copyItems(_ items: [BrowserItem], to destinationFolderURL: URL? = nil) async {
        guard isSelectionMutable else {
            diagnostic = .key("error.archiveReadOnly")
            return
        }
        guard !items.isEmpty, !isBrowserInputBlocked, !refuseWhileOthersWork(), !refuseWhileOpeningArchive() else { return }
        guard let folderURL = destinationFolderURL
            ?? clipboardPresenter.chooseDestinationFolder(suggestedURL: items[0].url.deletingLastPathComponent()),
            !isBrowserInputBlocked,
            beginFileOperation(on: [volumeLockKey(for: items[0].url), volumeLockKey(for: folderURL)])
        else { return }
        defer { endFileOperation() }
        let access = context.access.grant(for: folderURL)
        defer { withExtendedLifetime(access) {} }
        let organizer = fileOrganizer
        let trash = trashOperator
        let key = volumeLockKey(for: folderURL)
        let outcome = await batchRunner.run(
            kind: .copy,
            items: items,
            volumeKey: key,
            name: { $0.name },
            perform: { item -> URL in
                let destination = folderURL.appendingPathComponent(item.url.lastPathComponent, isDirectory: false)
                try organizer.copyItem(at: item.url, to: destination, cleaningUpWith: trash)
                return destination
            },
            rollback: { _ = try trash.moveToTrash(at: $0) }
        )
        // The destination may be a folder the sidebar tree shows (T113).
        if case .rolledBack = outcome {} else if items.contains(where: { $0.kind.isContainer }) { folderTreeRevision += 1 }
        let hasContainers = items.contains { $0.kind.isContainer }
        switch outcome {
        case .completed(let copies): publishChange(added: copies, changesContainers: hasContainers)
        case .rollbackFailed: publishChange(directories: [folderURL], changesContainers: hasContainers)
        case .rolledBack: break
        case .timedOutUnverified, .rollbackUnverified: setUndoableAction(nil)
        }
        reportBatch(outcome)
        applyDeferredRecursiveListing()
    }

    // MARK: Tags and Reveal (outside Undo, as in `015`)

    /// Applies `color` to every item; when all of them already have it, removes it from all.
    public func toggleColorTag(_ color: FinderColorTag, forItems items: [BrowserItem]) {
        guard isSelectionMutable else {
            diagnostic = .key("error.archiveReadOnly")
            return
        }
        guard !items.isEmpty, !isBrowserInputBlocked, !batchRunner.isRunning, beginFileOperation(on: [volumeLockKey(for: items[0].url)]) else { return }
        guard batchRunner.begin(.tag, total: items.count) else { return endFileOperation() }
        Task { await applyColorTag(color, to: items) }
    }

    /// Reads and writes every tag off the main actor, then updates the cards once (FR-015b).
    private func applyColorTag(_ color: FinderColorTag, to items: [BrowserItem]) async {
        let operatorCopy = finderTagOperator
        let preferredName = AppLanguage.text("tag.\(color.rawValue)", in: .system)  // file data, as Finder writes it
        let key = items.first.map { volumeLockKey(for: $0.url) } ?? .unknownFallback
        let results = await batchRunner.performAll(
            items,
            volumeKey: key,
            prepare: { items -> (names: [[String]?], shouldAdd: Bool) in
                let names = items.map { item in autoreleasepool { try? operatorCopy.readTagNames(at: item.url) } }
                let allHaveIt = names.allSatisfy { $0.map { FinderColorTag.canonicalSet(from: $0).contains(color) } ?? true }
                return (names, !allHaveIt)
            },
            perform: { index, item, context -> Set<FinderColorTag>? in
                guard let names = context.names[index] else { throw FileOrganizationError.failed }
                guard FinderColorTag.canonicalSet(from: names).contains(color) != context.shouldAdd else { return nil }
                let updated = FinderColorTag.toggleTag(color, in: names, preferredName: preferredName)
                try operatorCopy.writeTagNames(updated, at: item.url)
                return FinderColorTag.canonicalSet(from: updated)
            }
        )
        var failed = false
        var mediaTags = entryTags
        var containerTags: [String: Set<FinderColorTag>] = [:]
        var written: [URL: Set<FinderColorTag>] = [:]
        for (item, result) in zip(items, results) {
            switch result {
            case .success(let tags?):
                written[item.url] = tags
                if item.kind.isContainer { containerTags[item.id] = tags } else { mediaTags[item.id] = tags }
            case .success(nil): break
            case .failure: failed = true
            }
        }
        entryTags = mediaTags
        scanCoordinator.updateContainerTags(containerTags)
        let commandError = results.compactMap { result -> FileCommandError? in
            if case .failure(let err as FileCommandError) = result { return err }
            return nil
        }.first
        if let commandError {
            setUndoableAction(nil)
            diagnostic = .key(commandError == .tooManyWaiting ? "fileCommand.tooManyWaiting" : "fileCommand.timedOutUnverified")
        } else {
            diagnostic = failed ? .key("error.tagFailed") : nil
        }
        let change = Self.makeChange(directories: [], removed: [], added: [], tags: written, changesContainers: false, origin: id, undoes: nil,
                                     knownFolders: knownCanonicalFolders)
        applyOwnChange(change)
        await tellOthers(change)
        batchRunner.finish()
        endFileOperation()
        applyDeferredRecursiveListing()
    }

    public func revealItems(_ items: [BrowserItem]) {
        switch session.accessMode {
        case .archive(let archiveURL, _):
            clipboardPresenter.revealInFinder(url: archiveURL)
        default:
            clipboardPresenter.revealInFinder(urls: items.map(\.url))
        }
    }

    // MARK: New Folder from Selection (C8)

    /// Runs while a menu is built, so it never reads a file's metadata: it uses what the cards
    /// already know and asks for a volume once per distinct folder. Cards are never symlinks when
    /// they are listed; `confirmNewFolder` checks again off the main actor (T081).
    public func groupValidation(for items: [BrowserItem]) -> GroupIntoFolderPlan.Validation {
        let parent = shownPlace?.url ?? currentFolderURL
        let volumesTable = mountedVolumes
        let folderVolume = parent.flatMap { Self.volumeID(of: $0, using: volumesTable) }
        var volumes: [String: String?] = [:]
        if let parent { volumes[parent.path] = folderVolume }
        let planItems = items.map { item in
            let folder = item.url.deletingLastPathComponent()
            let volume: String?
            if let known = volumes[folder.path] {
                volume = known
            } else {
                volume = Self.volumeID(of: folder, using: volumesTable)
                volumes[folder.path] = volume
            }
            return GroupIntoFolderPlan.Item(url: item.url, kind: item.kind, isSymlink: false, volumeID: volume)
        }
        return GroupIntoFolderPlan.validate(
            items: planItems,
            isInsideArchive: isArchiveSession,
            isFolderWritable: shownPlace?.isWritable ?? false,
            folderVolumeID: folderVolume
        )
    }

    public func groupDisabledReasonText(_ reason: GroupIntoFolderPlan.DisabledReason) -> String {
        localized("group.disabled.\(reason.rawValue)")
    }

    public func requestNewFolderFromSelection(_ items: [BrowserItem]) {
        guard !isBrowserInputBlocked, !refuseWhileOthersWork(), groupValidation(for: items) == .ok, let parent = currentFolderURL else { return }
        let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? [])
        makeWayForPrompt()
        promptFiles = WatchedFiles(items.map(\.url), knownFolders: knownCanonicalFolders)
        newFolderPrompt = NewFolderPromptState(
            name: GroupIntoFolderPlan.uniqueFolderName(base: localized("group.defaultName"), existing: existing),
            error: nil,
            itemIDs: items.map(\.id)
        )
    }

    public func cancelNewFolderPrompt() {
        newFolderPrompt = nil
    }

    /// Runs the group executor for the prompt's items. Returns the new folder on success.
    @discardableResult
    public func confirmNewFolder() async -> URL? {
        guard !batchRunner.isRunning, var prompt = newFolderPrompt, let parent = currentFolderURL else { return nil }
        guard GroupIntoFolderPlan.isValidFolderName(prompt.name) else {
            prompt.fail(.key("error.organizeInvalidName"), locale: settings.locale)
            newFolderPrompt = prompt
            return nil
        }
        let trimmed = prompt.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if FileManager.default.fileExists(atPath: parent.appendingPathComponent(trimmed).path) {
            prompt.fail(.key("error.organizeCollision"), locale: settings.locale)
            newFolderPrompt = prompt
            return nil
        }
        let ids = Set(prompt.itemIDs)
        let paths = promptFiles.paths
        let entries = session.entries.enumerated()
            .filter { ids.contains($0.element.id) }
            .map { (entry: $0.element, index: $0.offset) }
        if await Self.containsSymlink(entries.map(\.entry.url)) {
            prompt.fail(.key("group.disabled.\(GroupIntoFolderPlan.DisabledReason.symlink.rawValue)"), locale: settings.locale)
            if newFolderPrompt != nil { newFolderPrompt = prompt }
            return nil
        }
        // Another prompt may be open by now.
        guard newFolderPrompt != nil, promptFiles.paths == paths, !batchRunner.isRunning else { return nil }
        newFolderPrompt = nil
        // Another window may have moved some of the files while the prompt was open (`019`).
        var canonical = CanonicalPaths(knownFolders: knownCanonicalFolders)
        let canonicalPromptPaths = Set(paths.map { canonical.path(ofPath: $0) })
        guard promptFiles.areAllPresent,
              Set(entries.map { canonical.path(of: $0.entry.url) }) == canonicalPromptPaths else {
            diagnostic = .key(promptFiles.areAllPresent ? "error.notListed" : "error.trashMissing")
            return nil
        }
        promptFiles = WatchedFiles()
        guard beginFileOperation() else { return nil }
        defer { endFileOperation() }
        stopSlideshow()
        decodeTask?.cancel()
        let executor = GroupIntoFolderExecutor(organizer: fileOrganizer, trash: trashOperator)
        defer { applyDeferredRecursiveListing() }
        let outcome = await executor.execute(entries: entries, folderName: trimmed, in: parent, volumeKey: volumeLockKey(for: parent), runner: batchRunner)
        switch outcome {
        case .completed(let folderURL, let moves):
            let (change, files) = await prepareChange(removed: moves.map(\.originalURL), added: [folderURL] + moves.map(\.movedURL),
                                                      changesContainers: true, following: moves.map(\.movedURL) + [folderURL])
            let movedIDs = Set(moves.map(\.entry.id))
            thumbnailCoordinator.purgeThumbnails(for: movedIDs)
            session.removeEntries(ids: movedIDs)
            browserSelection.clear()
            applyOwnChange(change)
            setUndoableAction(.groupIntoFolder(folderURL: folderURL, moves: moves.sorted { $0.originalIndex < $1.originalIndex }),
                              operation: change.operation, files: files)
            await tellOthers(change)
            await refreshBrowserAfterFileChange()
            // The ID of its card. With subfolders listed there are no folder cards (`018` C8, `019` T104).
            browserSelectedID = isRecursiveEffective ? nil : folderURL.lastPathComponent
            diagnostic = nil
            if let next = session.currentEntry { scheduleDecode(url: next.url, isSlideshowAdvance: false) } else { showNoPicture() }
            return folderURL
        case .rolledBack(let name, let error):
            if let name {
                diagnostic = .stopped(at: name, reason: .fileAction(error))
            } else {
                diagnostic = .key("batch.rolledBack")
            }
            showCurrentEntry()
            return nil
        case .rollbackFailed(let errors):
            let gone = await dropMissing(entries.map(\.entry.url))
            publishChange(directories: [parent], removed: gone, changesContainers: true)
            await refreshBrowserAfterFileChange()
            showCurrentEntry()
            diagnostic = .failures(errors)
            return nil
        case .timedOutUnverified:
            setUndoableAction(nil)
            diagnostic = .key("fileCommand.timedOutUnverified")
            return nil
        case .rollbackUnverified:
            setUndoableAction(nil)
            diagnostic = .key("fileCommand.rollbackUnverified")
            return nil
        }
    }

    /// Keeps a renamed card selected and highlighted under its new ID.
    func followRename(from oldID: String, to newID: String) {
        if browserSelection.contains(oldID) {
            browserSelection.toggle(oldID)
            browserSelection.toggle(newID)
        }
        if browserSelectedID == oldID { browserSelectedID = newID }
    }

    // MARK: Shared batch completion

    /// Applies a finished batch Trash or Move to the session and stores one Undo record. Files are
    /// already in place (or rolled back), so the session changes once, on the main actor.
    func finishRelocation(
        _ outcome: BatchOperationRunner.Outcome<BatchRelocation>,
        items: [BrowserItem],
        movedTo destination: URL? = nil,
        retaining access: FolderAccessGrant? = nil,
        record: @escaping @Sendable (BatchRelocation, ImageEntry?, Int) -> UndoableActionRecord
    ) async {
        switch outcome {
        case .completed(let relocations):
            let newURLs = destination == nil ? [] : relocations.map(\.newURL)  // none in the Trash
            let listed = session.entries
            var (removedIDs, records) = await prepareRecords(relocations, listed: listed, record: record)
            let (change, files) = await prepareChange(removed: relocations.map(\.item.url), added: newURLs,
                                                      changesContainers: items.contains { $0.kind.isContainer }, following: newURLs)
            if !Self.isSameList(listed, session.entries) {
                (removedIDs, records) = Self.makeRecords(relocations, listed: session.entries, record: record)
            }
            thumbnailCoordinator.purgeThumbnails(for: removedIDs)
            session.removeEntries(ids: removedIDs)
            applyOwnChange(change)
            if !records.isEmpty {
                setUndoableAction(records.count == 1 ? records[0] : .batch(records), operation: change.operation, files: files, retaining: access)
            }
            await tellOthers(change)
        case .rolledBack:
            break
        case .rollbackFailed:
            let gone = await dropMissing(items.map(\.url))
            publishChange(directories: Array(Set(items.map { $0.url.deletingLastPathComponent() })) + (destination.map { [$0] } ?? []),
                          removed: gone,
                          changesContainers: items.contains { $0.kind.isContainer })
        case .timedOutUnverified, .rollbackUnverified:
            setUndoableAction(nil)
        }
        if case .rolledBack = outcome {} else if items.contains(where: { $0.kind.isContainer }) {
            await refreshBrowserAfterFileChange()
        }
        reportBatch(outcome)
        browserSelection.retain(only: browserVisibleOrder)
        showCurrentEntry()
        applyDeferredRecursiveListing()
    }

    /// The Undo records of a batch, made off the main actor: looking 10,000 items up in the list takes
    /// too long there.
    private func prepareRecords(
        _ relocations: [BatchRelocation], listed: [ImageEntry],
        record: @escaping @Sendable (BatchRelocation, ImageEntry?, Int) -> UndoableActionRecord
    ) async -> (removedIDs: Set<String>, records: [UndoableActionRecord]) {
        isFinishingOperation = true
        defer { isFinishingOperation = false }
        return await Task.detached(priority: .userInitiated) { Self.makeRecords(relocations, listed: listed, record: record) }.value
    }

    private nonisolated static func makeRecords(
        _ relocations: [BatchRelocation], listed: [ImageEntry],
        record: (BatchRelocation, ImageEntry?, Int) -> UndoableActionRecord
    ) -> (removedIDs: Set<String>, records: [UndoableActionRecord]) {
        // Compare the URL too: a same-named entry of another container must stay.
        let shown = Dictionary(listed.enumerated().map { ($0.element.id, (url: $0.element.url, index: $0.offset)) },
                               uniquingKeysWith: { a, _ in a })
        var removedIDs: Set<String> = []
        var records: [UndoableActionRecord] = []
        for relocation in relocations {
            guard let entry = relocation.item.entry else {
                records.append(record(relocation, nil, 0))
                continue
            }
            let place = shown[entry.id].flatMap { $0.url == entry.url ? $0 : nil }
            if place != nil { removedIDs.insert(entry.id) }
            records.append(record(relocation, entry, place?.index ?? 0))
        }
        return (removedIDs, records)
    }

    /// Whether the list is still the very one that was read before: every change of it makes a new copy.
    private static func isSameList(_ earlier: [ImageEntry], _ now: [ImageEntry]) -> Bool {
        earlier.count == now.count && earlier.withUnsafeBufferPointer { first in
            now.withUnsafeBufferPointer { first.baseAddress == $0.baseAddress }
        }
    }

    /// Clears the message after a completed batch, or explains the rollback.
    func reportBatch<Done: Sendable>(_ outcome: BatchOperationRunner.Outcome<Done>) {
        switch outcome {
        case .completed:
            diagnostic = nil
        case .rolledBack(let name?, let error):
            diagnostic = .stopped(at: name, reason: .fileAction(error))
        case .rolledBack(nil, _):
            diagnostic = .key("batch.rolledBack")
        case .rollbackFailed(let errors):
            diagnostic = .failures(errors)
        case .timedOutUnverified:
            diagnostic = .key("fileCommand.timedOutUnverified")
        case .rollbackUnverified:
            diagnostic = .key("fileCommand.rollbackUnverified")
        }
    }

    /// After a failed rollback some files stay displaced; stops listing the ones that are gone and
    /// returns them.
    private func dropMissing(_ urls: [URL]) async -> [URL] {
        let gone = await Task.detached(priority: .userInitiated) {
            urls.filter { !FileManager.default.fileExists(atPath: $0.path) }
        }.value
        let goneURLs = Set(gone)
        session.removeEntries(ids: Set(session.entries.filter { goneURLs.contains($0.url) }.map(\.id)))
        return gone
    }

    private nonisolated static func containsSymlink(_ urls: [URL]) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            urls.contains { url in
                do { try PathGuard.rejectSymlink(at: url) } catch ViewerError.symlinkRejected { return true } catch { return false }
                return false
            }
        }.value
    }

    func showCurrentEntry() {
        if let entry = session.currentEntry {
            scheduleDecode(url: entry.url, isSlideshowAdvance: false, keepsMessage: true)
        } else {
            showNoPicture()
        }
    }

    /// The location has no item to show, or none yet. Nothing of the item before stays, also not one that is still
    /// being decoded (`019` FR-015, contract C8).
    func showNoPicture() {
        pictureWillLoad(nil, opensByUser: false)
        endRecognition()
        decodeTask?.cancel()
        clearSpreadPartner()
        whileHidden.forgetItem()
        videoController.teardown()
        currentImage = nil
        currentSurface = nil
        currentInfo = nil
    }

    /// Rescans the containers of the current folder after a folder was created or trashed.
    func refreshBrowserAfterFileChange() async {
        folderTreeRevision += 1
        guard case .folder(let rootURL, _) = session.accessMode else { return }
        let folder = currentFolderURL ?? rootURL
        await scanCoordinator.rescan(folder: folder, sortMode: settings.naturalSortMode, previewStyle: settings.folderPreviewStyle)
    }

    static func volumeID(of url: URL, using volumes: MountedVolumes) -> String? {
        guard let volume = volumes.volume(for: url) else { return nil }
        return "\(volume.fsID.val0):\(volume.fsID.val1)"
    }

    // MARK: Show Info (C9)

    public func showInfo(for items: [BrowserItem], anchorID: String? = nil) {
        selectionInfoTask?.cancel()
        selectionInfoAnchorID = anchorID ?? items.first?.id
        let archive = isArchiveSession
        var summary = SelectionInfoSummary(
            items: items.map {
                SelectionInfoSummary.Item(name: $0.name, kind: $0.kind, fileSize: $0.fileSize, archiveEntry: $0.entry?.archiveDescriptor)
            },
            isInsideArchive: archive
        )
        selectionInfo = summary
        let folders = items.filter { $0.kind == .folder }.map(\.url)
        let root = shownPlace?.root ?? authorizedParentRootURL ?? currentFolderURL
        let placeReader = context.placeReader
        let bookmark = (activePlaceAccess ?? activeAccess?.placeAccess)?.forReader
        let single = items.count == 1 && items[0].kind == .image ? items[0] : nil
        guard !folders.isEmpty || single != nil else { return }
        selectionInfoTask = Task { @MainActor [weak self] in
            if let single, let entry = single.entry, let self,
               let meta = await self.inspectForInfo(entry) {
                guard !Task.isCancelled else { return }
                let metadata = ImageMetadata(
                    format: meta.format, pixelWidth: meta.pixelWidth, pixelHeight: meta.pixelHeight,
                    frameCount: meta.frameCount, fileSizeBytes: meta.fileSizeBytes, exifOrientation: meta.exifOrientation
                )
                summary.attachSingle(
                    ImageInfoSnapshot(url: entry.url, metadata: metadata, zoomScale: 1, colorProfile: meta.colorProfile),
                    captureDate: meta.captureDate,
                    camera: meta.camera
                )
                self.selectionInfo = summary
            }
            guard !folders.isEmpty, let root else { return }
            do {
                let result = try await FolderSizeCalculator.sum(folders, root: root, using: placeReader, bookmark: bookmark)
                guard !Task.isCancelled else { return }
                summary.updateFolderBytes(.complete(result.bytes), isPartial: result.isPartial)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                summary.updateFolderBytes(.failed)
            }
            self?.selectionInfo = summary
        }
    }

    /// Metadata of one image, always parsed in `DecoderService.xpc` on the background client (`027` T025).
    /// An archive image goes through the existing archive-entry decode path (T088).
    private func inspectForInfo(_ entry: ImageEntry) async -> DecodedFrameMetadata? {
        guard let descriptor = entry.archiveDescriptor else {
            return try? await backgroundDecoderClient.inspectMetadata(url: entry.url, generationID: 0)
        }
        let limits = ResourceLimits(maxPixelCount: Int64(settings.maxPixelMegapixels) * 1_000_000)
        return try? await backgroundDecoderClient.decodeArchiveEntry(
            url: entry.url, generationID: 0, descriptor: descriptor, passwordData: activeArchivePassword, limits: limits
        ).metadata
    }

    public func closeSelectionInfo() {
        selectionInfoTask?.cancel()
        selectionInfoTask = nil
        selectionInfo = nil
        selectionInfoAnchorID = nil
    }
}
