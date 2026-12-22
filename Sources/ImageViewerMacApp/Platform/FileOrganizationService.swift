import AppKit
import CoreGraphics
import Foundation
import ImageViewerCore

/// Narrow OS boundary for explicit user-initiated file organization (`Constitution IV`, `v4.4.0`).
public protocol FileOrganizing: Sendable {
    func renameItem(at sourceURL: URL, to destinationURL: URL) throws
    func moveItem(at sourceURL: URL, to destinationURL: URL) throws
    func copyItem(at sourceURL: URL, to destinationURL: URL) throws
}

/// Narrow OS boundary for reading/writing Finder color tags (`.tagNamesKey`).
public protocol FinderTagging: Sendable {
    func readTagNames(at url: URL) throws -> [String]
    func writeTagNames(_ tagNames: [String], at url: URL) throws
}

/// Narrow UI/OS boundary for Reveal in Finder, clipboard copy, and destination folder picker.
@MainActor
public protocol ClipboardAndFinderPresenting {
    func revealInFinder(url: URL)
    func copyFileReference(url: URL) -> Bool
    func copyImage(_ image: CGImage) -> Bool
    func chooseDestinationFolder(suggestedURL: URL?) -> URL?
}

/// Production file organizer enforcing symlink rejection, collision fail-closed,
/// same-volume atomic move check (`F2`), and two-step UUID case-only rename with rollback (`R2`, `A1`).
public struct SystemFileOrganizer: FileOrganizing {
    public init() {}

    public func renameItem(at sourceURL: URL, to destinationURL: URL) throws {
        let fm = FileManager.default
        guard (try? PathGuard.rejectSymlink(at: sourceURL)) != nil else {
            throw FileOrganizationError.symlinkRejected
        }
        guard fm.fileExists(atPath: sourceURL.path) else {
            throw FileOrganizationError.fileMissing
        }

        let origNorm = sourceURL.lastPathComponent.precomposedStringWithCanonicalMapping
        let destNorm = destinationURL.lastPathComponent.precomposedStringWithCanonicalMapping
        let isCaseOnly = (origNorm.caseInsensitiveCompare(destNorm) == .orderedSame)
            && (sourceURL.deletingLastPathComponent().standardizedFileURL == destinationURL.deletingLastPathComponent().standardizedFileURL)

        if !isCaseOnly && fm.fileExists(atPath: destinationURL.path) {
            throw FileOrganizationError.nameCollision
        }

        let isCaseSensitive = (try? sourceURL.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) ?? false

        do {
            if isCaseOnly && !isCaseSensitive {
                // Two-step intermediate UUID rename on case-insensitive APFS (`R2`) with rollback (`A1`).
                let parent = sourceURL.deletingLastPathComponent()
                let tempURL = parent.appendingPathComponent(".iv-rename-\(UUID().uuidString)", isDirectory: false)
                try fm.moveItem(at: sourceURL, to: tempURL)
                do {
                    try fm.moveItem(at: tempURL, to: destinationURL)
                } catch {
                    try? fm.moveItem(at: tempURL, to: sourceURL)
                    throw error
                }
            } else {
                try fm.moveItem(at: sourceURL, to: destinationURL)
            }
        } catch let err as FileOrganizationError {
            throw err
        } catch let err as NSError {
            throw Self.mapError(err)
        }
    }

    public func moveItem(at sourceURL: URL, to destinationURL: URL) throws {
        let fm = FileManager.default
        guard (try? PathGuard.rejectSymlink(at: sourceURL)) != nil else {
            throw FileOrganizationError.symlinkRejected
        }
        guard fm.fileExists(atPath: sourceURL.path) else {
            throw FileOrganizationError.fileMissing
        }
        guard !fm.fileExists(atPath: destinationURL.path) else {
            throw FileOrganizationError.nameCollision
        }

        // Reject cross-volume moves where `FileManager.moveItem` degrades to non-atomic copy+remove (`F2`).
        let srcVol = try? sourceURL.deletingLastPathComponent().resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let dstVol = try? destinationURL.deletingLastPathComponent().resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        if let srcVol, let dstVol, !srcVol.isEqual(dstVol) {
            throw FileOrganizationError.crossVolumeMoveUnsupported
        }

        do {
            try fm.moveItem(at: sourceURL, to: destinationURL)
        } catch let err as NSError {
            throw Self.mapError(err)
        }
    }

    public func copyItem(at sourceURL: URL, to destinationURL: URL) throws {
        let fm = FileManager.default
        guard (try? PathGuard.rejectSymlink(at: sourceURL)) != nil else {
            throw FileOrganizationError.symlinkRejected
        }
        guard fm.fileExists(atPath: sourceURL.path) else {
            throw FileOrganizationError.fileMissing
        }
        guard !fm.fileExists(atPath: destinationURL.path) else {
            throw FileOrganizationError.nameCollision
        }
        do {
            try fm.copyItem(at: sourceURL, to: destinationURL)
        } catch let err as NSError {
            throw Self.mapError(err)
        }
    }

    private static func mapError(_ error: NSError) -> FileOrganizationError {
        if error.domain == NSCocoaErrorDomain {
            switch error.code {
            case NSFileWriteFileExistsError: return .nameCollision
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return .fileMissing
            case NSFileWriteNoPermissionError, NSFileReadNoPermissionError, NSFileWriteVolumeReadOnlyError:
                return .permissionDenied
            default: break
            }
        }
        return .failed
    }
}

/// Production Finder tag operator backed by `.tagNamesKey` inside active security scope (`F3`),
/// passing an empty array `[]` (never `nil`) to remove the last tag (`R3`).
public struct SystemFinderTagOperator: FinderTagging {
    public init() {}

    public func readTagNames(at url: URL) throws -> [String] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.tagNamesKey])
        return values.tagNames ?? []
    }

    public func writeTagNames(_ tagNames: [String], at url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let nsURL = url as NSURL
        // Always pass `[String]()` rather than `nil` when clearing all tags (`R3`).
        try nsURL.setResourceValue(tagNames, forKey: .tagNamesKey)
    }
}

/// Production Reveal in Finder & NSPasteboard adapter (`R1`, `F3`).
@MainActor
public final class SystemClipboardAndFinderPresenter: ClipboardAndFinderPresenting {
    public init() {}

    public func revealInFinder(url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func copyFileReference(url: URL) -> Bool {
        let pb = NSPasteboard.general
        pb.clearContents()
        return pb.writeObjects([url as NSURL])
    }

    public func copyImage(_ image: CGImage) -> Bool {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            return false
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setData(pngData, forType: .png)
        return pb.writeObjects([item])
    }

    public func chooseDestinationFolder(suggestedURL: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = suggestedURL
        return panel.runModal() == .OK ? panel.url : nil
    }
}

// MARK: - 018 New Folder from Selection (FR-016, contract C8, research R11)

extension FileOrganizing {
    /// Creates `name` inside `parent`. Never overwrites: an existing item fails with `.nameCollision`.
    public func createFolder(named name: String, in parent: URL) throws -> URL {
        guard GroupIntoFolderPlan.isValidFolderName(name) else { throw FileOrganizationError.invalidFileName }
        let url = parent.appendingPathComponent(name.trimmingCharacters(in: .whitespacesAndNewlines), isDirectory: true)
        guard !FileManager.default.fileExists(atPath: url.path) else { throw FileOrganizationError.nameCollision }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        } catch let error as NSError {
            if error.domain == NSCocoaErrorDomain, error.code == NSFileWriteFileExistsError { throw FileOrganizationError.nameCollision }
            if error.domain == NSCocoaErrorDomain,
               [NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError].contains(error.code) {
                throw FileOrganizationError.permissionDenied
            }
            throw FileOrganizationError.failed
        }
        return url
    }

    /// Moves `folder` to the Trash only when it is empty; a non-empty folder stays in place.
    /// Uses `FileManager.trashItem` through `trash`, never `removeItem` (Constitution VII).
    @discardableResult
    public func trashFolderIfEmpty(_ folder: URL, trash: TrashFileOperator) throws -> Bool {
        guard (try? PathGuard.rejectSymlink(at: folder)) != nil else { throw FileOrganizationError.symlinkRejected }
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? ["?"]
        guard contents.isEmpty else { return false }
        do {
            _ = try trash.moveToTrash(at: folder)
        } catch {
            throw FileOrganizationError.failed
        }
        return true
    }
}

/// Group executor state (data-model.md §7).
public enum GroupExecutorState: Equatable, Sendable {
    case validating
    case creatingFolder
    case moving(done: Int, total: Int)
    case done
    case rollingBack
    case failed(itemName: String, error: FileOrganizationError)
}

/// Outcome of New Folder from Selection.
public enum GroupIntoFolderOutcome: Equatable, Sendable {
    case completed(folderURL: URL, moves: [GroupedMove])
    /// Failed or cancelled at `failedItemName` (nil when cancelled); every moved file went back.
    case rolledBack(failedItemName: String?, error: FileOrganizationError?)
    /// Rollback itself failed: nothing more was touched (no deletes, no overwrites).
    case rollbackFailed(errors: [String])
}

/// Creates the folder, moves each file into it, and rolls back on failure or cancel
/// (research R11, contract C8). Runs through `BatchOperationRunner` (FR-015a).
@MainActor
public struct GroupIntoFolderExecutor {
    public let organizer: FileOrganizing
    public let trash: TrashFileOperator

    public init(organizer: FileOrganizing, trash: TrashFileOperator) {
        self.organizer = organizer
        self.trash = trash
    }

    public func execute(
        entries: [(entry: ImageEntry, index: Int)],
        folderName: String,
        in parent: URL,
        runner: BatchOperationRunner,
        onState: (GroupExecutorState) -> Void = { _ in }
    ) async -> GroupIntoFolderOutcome {
        onState(.validating)
        guard !entries.isEmpty else { return .rolledBack(failedItemName: nil, error: .failed) }
        onState(.creatingFolder)
        let folderURL: URL
        do {
            folderURL = try organizer.createFolder(named: folderName, in: parent)
        } catch {
            let err = (error as? FileOrganizationError) ?? .failed
            onState(.failed(itemName: folderName, error: err))
            return .rolledBack(failedItemName: LogRedactor.sanitize(folderName), error: err)
        }
        let organizer = self.organizer
        let trash = self.trash
        let outcome = await runner.run(
            kind: .group,
            items: entries,
            name: { $0.entry.url.lastPathComponent },
            perform: { item -> GroupedMove in
                let destination = folderURL.appendingPathComponent(item.entry.url.lastPathComponent, isDirectory: false)
                try organizer.moveItem(at: item.entry.url, to: destination)
                return GroupedMove(entry: item.entry, originalIndex: item.index, originalURL: item.entry.url, movedURL: destination)
            },
            rollback: { move in try organizer.moveItem(at: move.movedURL, to: move.originalURL) },
            finalRollback: { try organizer.trashFolderIfEmpty(folderURL, trash: trash) }
        )
        switch outcome {
        case .completed(let moves):
            onState(.done)
            return .completed(folderURL: folderURL, moves: moves)
        case .rolledBack(let name, let error):
            onState(.rollingBack)
            let err = (error as? FileOrganizationError) ?? (error == nil ? nil : .failed)
            if let name, let err { onState(.failed(itemName: name, error: err)) }
            return .rolledBack(failedItemName: name, error: err)
        case .rollbackFailed(let errors):
            return .rollbackFailed(errors: errors)
        }
    }
}
