import AppKit
import Foundation
import ImageViewerCore

/// `018` New Folder from Selection prompt state (contract C8).
public struct NewFolderPromptState: Equatable, Sendable {
    public var name: String
    public var error: String?
    public let itemIDs: [String]
}

/// `018` batch Trash confirmation: the count and the first three names (contract C7).
public struct BatchTrashConfirmation: Equatable, Sendable {
    public let itemIDs: [String]
    public let sampleNames: [String]
    public var count: Int { itemIDs.count }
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

    /// Card click: `⌘` toggles, `Shift` extends, a plain click clears and opens (`017` Q4).
    public func browserClick(_ item: BrowserItem, command: Bool, shift: Bool) async {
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
        closeSelectionInfo()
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
        items.compactMap { item in
            guard let entry = item.entry, let index = session.entries.firstIndex(where: { $0.id == entry.id }) else { return nil }
            return (entry, index)
        }
    }

    // MARK: Batch Trash (C7, follow-up Q1: B)

    /// `n >= 2` always confirms; `n == 1` follows `confirmBeforeTrash`.
    public func requestBatchTrash(_ items: [BrowserItem]) async {
        guard isSelectionMutable else {
            diagnosticMessage = localized("error.archiveReadOnly")
            return
        }
        guard !batchRunner.isRunning, !isTrashConfirmationPresented else { return }
        let entries = mediaEntries(items)
        guard !entries.isEmpty else { return }
        stopSlideshow()
        videoController.teardown()
        if entries.count >= 2 || settings.confirmBeforeTrash {
            batchTrashConfirmation = BatchTrashConfirmation(
                itemIDs: entries.map(\.entry.id),
                sampleNames: entries.prefix(3).map { LogRedactor.sanitize($0.entry.url.lastPathComponent) }
            )
        } else {
            await runBatchTrash(entryIDs: entries.map(\.entry.id))
        }
    }

    public func confirmBatchTrash() async {
        guard let confirmation = batchTrashConfirmation else { return }
        batchTrashConfirmation = nil
        await runBatchTrash(entryIDs: confirmation.itemIDs)
    }

    public func cancelBatchTrash() {
        batchTrashConfirmation = nil
    }

    func runBatchTrash(entryIDs: [String]) async {
        guard case .folder(let rootURL, _) = session.accessMode else {
            diagnosticMessage = localized("error.archiveReadOnly")
            return
        }
        decodeTask?.cancel()
        let trash = trashOperator
        let outcome = await batchRunner.run(
            kind: .trash,
            items: entryIDs,
            name: { URL(fileURLWithPath: $0).lastPathComponent },
            perform: { [self] id -> UndoableActionRecord in
                guard let index = session.entries.firstIndex(where: { $0.id == id }) else { throw TrashDeletionError.fileMissing }
                let entry = session.entries[index]
                guard (try? PathGuard.validateContainedRegularFile(entry.url, inside: rootURL)) != nil else {
                    throw TrashDeletionError.outsideAuthorizedRoot
                }
                thumbnailCoordinator.purgeThumbnail(for: entry.id)
                let trashedURL = try trash.moveToTrash(at: entry.url)
                let removed = session.removeEntry(id: entry.id)
                return .trash(entry: removed?.entry ?? entry, originalIndex: removed?.index ?? index,
                              originalURL: entry.url, trashedURL: trashedURL, isSingleFileMode: false)
            },
            rollback: { [self] record in try restoreUndoRecord(record, decode: false) }
        )
        finishBatch(outcome, undoable: true)
    }

    // MARK: Batch Move / Copy (C7)

    public func moveItems(_ items: [BrowserItem], to destinationFolderURL: URL? = nil) async {
        guard isSelectionMutable else {
            diagnosticMessage = localized("error.archiveReadOnly")
            return
        }
        let entries = mediaEntries(items)
        guard !entries.isEmpty, !batchRunner.isRunning else { return }
        stopSlideshow()
        guard let folderURL = destinationFolderURL
            ?? clipboardPresenter.chooseDestinationFolder(suggestedURL: entries[0].entry.url.deletingLastPathComponent())
        else { return }
        let scoped = folderURL.startAccessingSecurityScopedResource()
        decodeTask?.cancel()
        let organizer = fileOrganizer
        let outcome = await batchRunner.run(
            kind: .move,
            items: entries.map(\.entry.id),
            name: { URL(fileURLWithPath: $0).lastPathComponent },
            perform: { [self] id -> UndoableActionRecord in
                guard let index = session.entries.firstIndex(where: { $0.id == id }) else { throw FileOrganizationError.fileMissing }
                let entry = session.entries[index]
                let destination = folderURL.appendingPathComponent(entry.url.lastPathComponent, isDirectory: false)
                thumbnailCoordinator.purgeThumbnail(for: entry.id)
                try organizer.moveItem(at: entry.url, to: destination)
                let removed = session.removeEntry(id: entry.id)
                return .move(entry: removed?.entry ?? entry, originalIndex: removed?.index ?? index,
                             originalURL: entry.url, movedURL: destination)
            },
            rollback: { [self] record in try restoreUndoRecord(record, decode: false) }
        )
        let stored = finishBatch(outcome, undoable: true, retainedScopeURL: scoped ? folderURL : nil)
        if scoped, !stored { folderURL.stopAccessingSecurityScopedResource() }
    }

    /// Batch Copy is not undoable (`015`); a cancelled copy moves its created copies to the Trash.
    public func copyItems(_ items: [BrowserItem], to destinationFolderURL: URL? = nil) async {
        guard isSelectionMutable else {
            diagnosticMessage = localized("error.archiveReadOnly")
            return
        }
        let entries = mediaEntries(items)
        guard !entries.isEmpty, !batchRunner.isRunning else { return }
        guard let folderURL = destinationFolderURL
            ?? clipboardPresenter.chooseDestinationFolder(suggestedURL: entries[0].entry.url.deletingLastPathComponent())
        else { return }
        let scoped = folderURL.startAccessingSecurityScopedResource()
        defer { if scoped { folderURL.stopAccessingSecurityScopedResource() } }
        let organizer = fileOrganizer
        let trash = trashOperator
        let outcome = await batchRunner.run(
            kind: .copy,
            items: entries.map(\.entry),
            name: { $0.url.lastPathComponent },
            perform: { entry -> URL in
                let destination = folderURL.appendingPathComponent(entry.url.lastPathComponent, isDirectory: false)
                try organizer.copyItem(at: entry.url, to: destination)
                return destination
            },
            rollback: { created in _ = try trash.moveToTrash(at: created) }
        )
        finishBatch(outcome, undoable: false)
    }

    // MARK: Tags and Reveal (outside Undo, as in `015`)

    public func toggleColorTag(_ color: FinderColorTag, forItems items: [BrowserItem]) {
        guard isSelectionMutable else {
            diagnosticMessage = localized("error.archiveReadOnly")
            return
        }
        for (entry, _) in mediaEntries(items) {
            toggleColorTag(color, for: entry)
        }
    }

    public func revealItems(_ items: [BrowserItem]) {
        switch session.accessMode {
        case .archive(let archiveURL, _):
            clipboardPresenter.revealInFinder(url: archiveURL)
        default:
            for item in items.prefix(20) { clipboardPresenter.revealInFinder(url: item.url) }
        }
    }

    // MARK: New Folder from Selection (C8)

    public func groupValidation(for items: [BrowserItem]) -> GroupIntoFolderPlan.Validation {
        let parent = currentFolderURL
        let folderVolume = parent.flatMap(Self.volumeID(of:))
        let planItems = items.map { item in
            GroupIntoFolderPlan.Item(
                url: item.url,
                kind: item.kind,
                isSymlink: (try? item.url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false,
                volumeID: Self.volumeID(of: item.url.deletingLastPathComponent())
            )
        }
        return GroupIntoFolderPlan.validate(
            items: planItems,
            isInsideArchive: isArchiveSession,
            isFolderWritable: parent.map { FileManager.default.isWritableFile(atPath: $0.path) } ?? false,
            folderVolumeID: folderVolume
        )
    }

    public func groupDisabledReasonText(_ reason: GroupIntoFolderPlan.DisabledReason) -> String {
        localized("group.disabled.\(reason.rawValue)")
    }

    public func requestNewFolderFromSelection(_ items: [BrowserItem]) {
        guard groupValidation(for: items) == .ok, let parent = currentFolderURL else { return }
        let existing = Set((try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? [])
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
        guard var prompt = newFolderPrompt, let parent = currentFolderURL else { return nil }
        guard GroupIntoFolderPlan.isValidFolderName(prompt.name) else {
            prompt.error = localized("error.organizeInvalidName")
            newFolderPrompt = prompt
            return nil
        }
        let trimmed = prompt.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if FileManager.default.fileExists(atPath: parent.appendingPathComponent(trimmed).path) {
            prompt.error = localized("error.organizeCollision")
            newFolderPrompt = prompt
            return nil
        }
        let ids = Set(prompt.itemIDs)
        let entries = session.entries.enumerated()
            .filter { ids.contains($0.element.id) }
            .map { (entry: $0.element, index: $0.offset) }
        newFolderPrompt = nil
        stopSlideshow()
        decodeTask?.cancel()
        let executor = GroupIntoFolderExecutor(organizer: fileOrganizer, trash: trashOperator)
        let outcome = await executor.execute(entries: entries, folderName: trimmed, in: parent, runner: batchRunner)
        switch outcome {
        case .completed(let folderURL, let moves):
            // Remove from the highest index down so the recorded indexes stay valid for Undo.
            for move in moves.sorted(by: { $0.originalIndex > $1.originalIndex }) {
                thumbnailCoordinator.purgeThumbnail(for: move.entry.id)
                _ = session.removeEntry(id: move.entry.id)
            }
            setUndoableAction(.groupIntoFolder(folderURL: folderURL, moves: moves.sorted { $0.originalIndex < $1.originalIndex }))
            browserSelection.clear()
            refreshBrowserAfterFileChange()
            browserSelectedID = folderURL.path
            diagnosticMessage = nil
            if let next = session.currentEntry { scheduleDecode(url: next.url, isSlideshowAdvance: false) }
            return folderURL
        case .rolledBack(let name, let error):
            if let name {
                let reason = error.map { localizedOrganizeError($0) } ?? localized("error.organizeFailed")
                diagnosticMessage = String(format: localized("group.failedAt"), name, reason)
            } else {
                diagnosticMessage = localized("batch.rolledBack")
            }
            return nil
        case .rollbackFailed(let errors):
            diagnosticMessage = String(format: localized("batch.rollbackFailed"), errors.joined(separator: "; "))
            return nil
        }
    }

    // MARK: Shared batch completion

    /// Stores the Undo record (one slot) or reports a rollback. Returns whether a record was stored.
    @discardableResult
    func finishBatch<Done>(
        _ outcome: BatchOperationRunner.Outcome<Done>,
        undoable: Bool,
        retainedScopeURL: URL? = nil
    ) -> Bool {
        var stored = false
        switch outcome {
        case .completed(let done):
            if undoable, let records = done as? [UndoableActionRecord], !records.isEmpty {
                setUndoableAction(records.count == 1 ? records[0] : .batch(records), retainedScopeURL: retainedScopeURL)
                stored = true
            }
            diagnosticMessage = nil
        case .rolledBack(let name, let error):
            if let name {
                let reason: String
                if let err = error as? FileOrganizationError { reason = localizedOrganizeError(err) }
                else if let err = error as? TrashDeletionError { reason = localizedTrashError(err) }
                else { reason = localized("error.organizeFailed") }
                diagnosticMessage = String(format: localized("group.failedAt"), name, reason)
            } else {
                diagnosticMessage = localized("batch.rolledBack")
            }
        case .rollbackFailed(let errors):
            diagnosticMessage = String(format: localized("batch.rollbackFailed"), errors.joined(separator: "; "))
        }
        browserSelection.retain(only: browserVisibleOrder)
        if let next = session.currentEntry {
            scheduleDecode(url: next.url, isSlideshowAdvance: false)
        } else {
            currentImage = nil
            currentSurface = nil
            currentInfo = nil
        }
        return stored
    }

    /// Rescans the containers of the current folder after a folder was created or trashed.
    func refreshBrowserAfterFileChange() {
        guard case .folder(let rootURL, _) = session.accessMode else { return }
        let folder = currentFolderURL ?? rootURL
        scanCoordinator.scan(folder: folder, sortMode: settings.naturalSortMode, previewStyle: settings.folderPreviewStyle)
    }

    static func volumeID(of url: URL) -> String? {
        guard let value = try? url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier else { return nil }
        return String(describing: value)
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
        let root = authorizedParentRootURL ?? currentFolderURL
        let single = items.count == 1 && items[0].kind == .image ? items[0] : nil
        guard !folders.isEmpty || single != nil else { return }
        selectionInfoTask = Task { @MainActor [weak self] in
            if let single, let entry = single.entry, !archive,
               let client = self?.isolatedDecoderClient,
               let meta = try? await client.inspectMetadata(url: entry.url, generationID: 0) {
                guard !Task.isCancelled else { return }
                let metadata = ImageMetadata(
                    format: meta.format, pixelWidth: meta.pixelWidth, pixelHeight: meta.pixelHeight,
                    frameCount: meta.frameCount, fileSizeBytes: meta.fileSizeBytes, exifOrientation: meta.exifOrientation
                )
                summary.attachSingle(ImageInfoSnapshot(url: entry.url, metadata: metadata, zoomScale: 1), captureDate: meta.captureDate)
                self?.selectionInfo = summary
            }
            guard !folders.isEmpty, let root else { return }
            do {
                let result = try await FolderSizeCalculator.sum(folders, root: root)
                guard !Task.isCancelled else { return }
                summary.updateFolderBytes(.complete(result.bytes))
            } catch is CancellationError {
                return
            } catch {
                summary.updateFolderBytes(.failed)
            }
            self?.selectionInfo = summary
        }
    }

    public func closeSelectionInfo() {
        selectionInfoTask?.cancel()
        selectionInfoTask = nil
        selectionInfo = nil
        selectionInfoAnchorID = nil
    }
}
