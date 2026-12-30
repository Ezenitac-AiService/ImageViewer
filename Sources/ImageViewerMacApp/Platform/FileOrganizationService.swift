import AppKit
import CoreGraphics
import Foundation
import ImageIO
import ImageViewerCore
import UniformTypeIdentifiers
import os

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
    /// Selects every URL with one Finder call (`018` T075).
    func revealInFinder(urls: [URL])
    /// Puts every file on the clipboard with one write (`018` T082).
    func copyFileReferences(urls: [URL]) async -> Bool
    func copyImage(_ image: CGImage) async -> Bool
    /// Plain text, only when the user asks for it (`019` FR-018).
    func copyText(_ text: String) async -> Bool
    func chooseDestinationFolder(suggestedURL: URL?) -> URL?
}

extension ClipboardAndFinderPresenting {
    public func revealInFinder(urls: [URL]) {
        for url in urls { revealInFinder(url: url) }
    }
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
        try Self.rejectDestinationInsideSource(sourceURL, destinationURL)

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
        try Self.rejectDestinationInsideSource(sourceURL, destinationURL)
        do {
            try fm.copyItem(at: sourceURL, to: destinationURL)
        } catch let err as NSError {
            throw Self.mapError(err)
        }
    }

    /// A folder can never be moved or copied into itself (`018` T069).
    private static func rejectDestinationInsideSource(_ sourceURL: URL, _ destinationURL: URL) throws {
        let source = sourceURL.resolvingSymlinksInPath().standardizedFileURL.path
        let parent = destinationURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        if parent == source || parent.hasPrefix(source + "/") {
            throw FileOrganizationError.destinationInsideSource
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
        // Tags cached by the folder listing may be stale; writing them back would drop newer tags (T097).
        var current = url
        current.removeAllCachedResourceValues()
        let values = try current.resourceValues(forKeys: [.tagNamesKey])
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
    private let pasteboardName: NSPasteboard.Name
    /// Every write runs here, one after another, so two copies never mix (`018` T111).
    private let writeQueue = DispatchQueue(label: "com.ezenitac.imageviewer.clipboard", qos: .userInitiated)
    /// The number of the newest copy; a waiting write that a newer copy has replaced is skipped.
    private let newestCopy = OSAllocatedUnfairLock(initialState: 0)

    /// Tests pass a private pasteboard name, so they never touch the user's clipboard.
    public init(pasteboardName: NSPasteboard.Name = .general) {
        self.pasteboardName = pasteboardName
    }

    public func revealInFinder(url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func revealInFinder(urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    /// Off the main actor: 10,000 files take more than half a second (`018` T100).
    public func copyFileReferences(urls: [URL]) async -> Bool {
        await write { pasteboard in
            pasteboard.clearContents()
            return pasteboard.writeObjects(urls.map { $0 as NSURL })
        }
    }

    public func copyImage(_ image: CGImage) async -> Bool {
        await write { pasteboard in
            let prepared = Self.prepareSDRDisplayP3CGImage(from: image) ?? image
            let mutable = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(mutable, UTType.png.identifier as CFString, 1, nil) else {
                return false
            }
            CGImageDestinationAddImage(dest, prepared, nil)
            guard CGImageDestinationFinalize(dest) else {
                return false
            }
            pasteboard.clearContents()
            let item = NSPasteboardItem()
            item.setData(mutable as Data, forType: .png)
            return pasteboard.writeObjects([item])
        }
    }

    /// Converts extended-range linear / PQ / HLG HDR images into SDR `Display P3` 8-bit using
    /// luminance-preserving shoulder tone-mapping (Display P3 primaries), while preserving SDR
    /// images' wide-gamut `Display P3` or `sRGB` color profile (`029` `FR-007`, `C4`).
    nonisolated static func prepareSDRDisplayP3CGImage(from image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        let cs = image.colorSpace
        let isHDR = cs.map { CGColorSpaceUsesExtendedRange($0) || CGColorSpaceUsesITUR_2100TF($0) } ?? false
        let isWide = cs?.isWideGamutRGB ?? false
        guard isHDR else {
            // For SDR wide-gamut images, preserve Display P3; for sRGB/untagged keep sRGB.
            if isWide, let p3 = CGColorSpace(name: CGColorSpace.displayP3) {
                guard let ctx = CGContext(
                    data: nil, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: 0, space: p3,
                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
                ) else { return nil }
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return ctx.makeImage()
            }
            return image
        }

        // HDR -> linear float32 Display P3 -> CPU shoulder tone-map -> SDR Display P3 8-bit.
        // Overflow-safe pre-allocation check honoring `<= 512 MB` ceiling (CWE-190 / CWE-400).
        guard let extLinP3 = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3),
              let p3 = CGColorSpace(name: CGColorSpace.displayP3),
              let pixelCount = try? OverflowMath.pixelCount(width: width, height: height) else {
            return nil
        }
        let (floatBytes, bytesOverflow) = pixelCount.multipliedReportingOverflow(by: 16)
        let (floatCount64, countOverflow) = pixelCount.multipliedReportingOverflow(by: 4)
        let (rowBytes64, rowOverflow) = Int64(width).multipliedReportingOverflow(by: 16)
        guard !bytesOverflow, !countOverflow, !rowOverflow,
              floatBytes > 0, floatBytes <= ResourceLimits.defaultMaxAnimationStreamBytes,
              let floatCount = Int(exactly: floatCount64),
              let rowBytes = Int(exactly: rowBytes64) else {
            return nil
        }
        var floats = [Float](repeating: 0, count: floatCount)
        let floatInfo = CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.floatComponents.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue
        let drewFloat = floats.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base, width: width, height: height,
                      bitsPerComponent: 32, bytesPerRow: rowBytes,
                      space: extLinP3, bitmapInfo: floatInfo
                  ) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drewFloat else { return nil }

        // Apply Display P3 luminance-preserving shoulder tone-map identical to `sdrToneMapFragment`.
        for i in stride(from: 0, to: floatCount, by: 4) {
            let r = floats[i].isFinite ? max(0, min(floats[i], 65_504)) : 0
            let g = floats[i + 1].isFinite ? max(0, min(floats[i + 1], 65_504)) : 0
            let b = floats[i + 2].isFinite ? max(0, min(floats[i + 2], 65_504)) : 0
            let a = floats[i + 3].isFinite ? max(0, min(floats[i + 3], 1)) : 1
            let luma = 0.2289746 * r + 0.6917385 * g + 0.0792869 * b
            if luma > 0.8 {
                let excess = luma - 0.8
                let mappedLuma = 0.8 + (0.2 * excess) / (excess + 0.2)
                let scale = mappedLuma / max(luma, 1e-5)
                floats[i] = max(0, min(r * scale, 1))
                floats[i + 1] = max(0, min(g * scale, 1))
                floats[i + 2] = max(0, min(b * scale, 1))
            } else {
                floats[i] = max(0, min(r, 1))
                floats[i + 1] = max(0, min(g, 1))
                floats[i + 2] = max(0, min(b, 1))
            }
            floats[i + 3] = a
        }

        guard let toneMapped = floats.withUnsafeMutableBytes({ ptr -> CGImage? in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base, width: width, height: height,
                      bitsPerComponent: 32, bytesPerRow: rowBytes,
                      space: extLinP3, bitmapInfo: floatInfo
                  ) else { return nil }
            return ctx.makeImage()
        }),
        let outCtx = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0, space: p3,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            return nil
        }
        outCtx.draw(toneMapped, in: CGRect(x: 0, y: 0, width: width, height: height))
        return outCtx.makeImage()
    }

    public func copyText(_ text: String) async -> Bool {
        await write { pasteboard in
            pasteboard.clearContents()
            return pasteboard.setString(text, forType: .string)
        }
    }

    /// A skipped write reports success: the newer copy is what the user asked for last.
    private func write(_ body: @escaping @Sendable (NSPasteboard) -> Bool) async -> Bool {
        let name = pasteboardName
        let newest = newestCopy
        let copy = newest.withLock { $0 += 1; return $0 }
        return await withCheckedContinuation { continuation in
            writeQueue.async {
                guard newest.withLock({ $0 }) == copy else { return continuation.resume(returning: true) }
                continuation.resume(returning: autoreleasepool { body(NSPasteboard(name: name)) })
            }
        }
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

/// A copy failed, and the partial copy it left could not be moved to the Trash (`018` T084).
struct PartialCopyError: Error {
    let copy: Error
    let cleanup: Error

    func failures(itemName: String) -> [BatchFailure] {
        [copy, cleanup].map { BatchFailure(itemName: itemName, error: $0) }
    }
}

extension FileOrganizing {
    /// Copies one item; a failed copy leaves nothing behind. Only an item this copy created goes to
    /// the Trash: a destination that already existed is never touched (Constitution VII).
    func copyItem(at sourceURL: URL, to destinationURL: URL, cleaningUpWith trash: TrashFileOperator) throws {
        guard !FileManager.default.fileExists(atPath: destinationURL.path) else { throw FileOrganizationError.nameCollision }
        do {
            try copyItem(at: sourceURL, to: destinationURL)
        } catch let error {
            // `.nameCollision` means another program created the destination first.
            if (error as? FileOrganizationError) == .nameCollision { throw error }
            guard FileManager.default.fileExists(atPath: destinationURL.path) else { throw error }
            do {
                _ = try trash.moveToTrash(at: destinationURL)
            } catch let cleanup {
                throw PartialCopyError(copy: error, cleanup: cleanup)
            }
            throw error
        }
    }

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
    case rollbackFailed(errors: [BatchFailure])
    /// Waiting ended at the timeout deadline before completion could be verified (`028` FR-007, FR-008).
    case timedOutUnverified
    /// Rollback could not confirm completion on a silent volume (`028` FR-008).
    case rollbackUnverified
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
        volumeKey: VolumeLockKey = .unknownFallback,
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
            volumeKey: volumeKey,
            name: { $0.entry.url.lastPathComponent },
            perform: { item -> GroupedMove in
                let destination = folderURL.appendingPathComponent(item.entry.url.lastPathComponent, isDirectory: false)
                try organizer.moveItem(at: item.entry.url, to: destination)
                return GroupedMove(entry: item.entry, originalIndex: item.index, originalURL: item.entry.url, movedURL: destination)
            },
            rollback: { move in try organizer.moveItem(at: move.movedURL, to: move.originalURL) },
            finalRollback: { _ = try organizer.trashFolderIfEmpty(folderURL, trash: trash) },
            finalRollbackName: folderURL.lastPathComponent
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
        case .timedOutUnverified:
            return .timedOutUnverified
        case .rollbackUnverified:
            return .rollbackUnverified
        }
    }
}
