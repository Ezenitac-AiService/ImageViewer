import AppKit
import ImageViewerCore
import SwiftUI

/// "Open in New Tab" for cards, sidebar folders, and favorites (`019` FR-006, contract C5). The tabs open
/// behind this one and share its folder access. None of it changes the selection.
extension MacViewerModel {
    static let maxNewTabs = 10

    /// A prompt covers this tab, so tab commands wait. The progress of a file operation is none.
    var hasOpenPrompt: Bool {
        var context = shortcutContext
        context.isTextInputFocused = false
        context.isBatchProgressOverlay = false
        return context.hasBlockingFocus
    }

    func canOpenInNewTab(_ items: [BrowserItem]) -> Bool {
        (1...Self.maxNewTabs).contains(items.count) && !isBrowserInputBlocked && missingLocation == nil
    }

    func openInNewTab(_ items: [BrowserItem]) {
        guard canOpenInNewTab(items) else { return }
        if shownPlace != nil || items.allSatisfy({ !$0.kind.isContainer }) {
            openTabs(items.compactMap(tabPlace))
            return
        }
        guard let root = authorizedParentRootURL else { return }
        let mode = viewMode
        let access = ownAccess
        let reader = context.placeReader
        let bookmark = (activePlaceAccess ?? activeAccess?.placeAccess)?.forReader
        Task { @MainActor [weak self] in
            var records: [ClosedTabRecord] = []
            for item in items {
                guard let self else { return }
                if !item.kind.isContainer {
                    if let record = self.tabPlace(item) { records.append(record) }
                    continue
                }
                if let location = await Self.resolveContainerViaReader(
                    url: item.url,
                    isArchive: item.kind != .folder,
                    authorizedRoot: root,
                    bookmark: bookmark,
                    using: reader
                ) {
                    records.append(ClosedTabRecord(location: location, currentItemID: nil, viewMode: mode, grant: access))
                }
            }
            guard let self, !records.isEmpty else { return }
            self.openTabs(records)
        }
    }

    /// A folder of the sidebar tree, which lies in the allowed folder.
    func openTreeNodeInNewTab(_ url: URL, isArchive: Bool) {
        guard !isBrowserInputBlocked, let root = authorizedParentRootURL else { return }
        if let shown = shownPlace {
            let canonicalURL = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(url.path), isDirectory: false)
            let location = isArchive
                ? ContainerLocation.canonicalArchive(canonicalURL, canonicalRoot: shown.root)
                : ContainerLocation.canonicalFolder(canonicalURL, canonicalRoot: shown.root)
            guard let location else { return }
            openTabs([ClosedTabRecord(location: location, currentItemID: nil, viewMode: viewMode, grant: ownAccess)])
            return
        }
        let mode = viewMode
        let access = ownAccess
        let reader = context.placeReader
        let bookmark = (activePlaceAccess ?? activeAccess?.placeAccess)?.forReader
        Task { @MainActor [weak self] in
            guard let location = await Self.resolveContainerViaReader(
                url: url,
                isArchive: isArchive,
                authorizedRoot: root,
                bookmark: bookmark,
                using: reader
            ), let self else { return }
            self.openTabs([ClosedTabRecord(location: location, currentItemID: nil, viewMode: mode, grant: access)])
        }
    }

    func openFavoriteInNewTab(id: UUID) {
        guard !isBrowserInputBlocked else { return }
        let mode = viewMode
        Task { @MainActor [weak self] in
            guard let self, let url = await self.resolvedFavoriteAsync(id: id) else { return }
            guard !self.isBrowserInputBlocked else { return }
            let readerAccess = self.context.placeReader.access
            let (canonicalURL, placeAccess) = await Self.canonicalFavoriteViaReader(url: url, using: readerAccess)
            self.context.locations.forgetBookmark(of: url, canonicalPath: canonicalURL.path)
            let grant = await self.context.access.grantAsync(for: url)
            let access = TabAccess(grant: grant, root: canonicalURL, placeAccess: placeAccess)
            self.openTabs([ClosedTabRecord(location: .folder(canonicalURL), currentItemID: nil, viewMode: mode, grant: access)])
        }
    }

    private nonisolated static func resolveContainerViaReader(
        url: URL,
        isArchive: Bool,
        authorizedRoot: URL,
        bookmark: Data?,
        using reader: PlaceReader
    ) async -> ContainerLocation? {
        let readerBookmark: Data?
        if let bookmark, !bookmark.isEmpty {
            readerBookmark = bookmark
        } else {
            readerBookmark = try? reader.access.plainBookmark(authorizedRoot)
        }
        let fallbackURL = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(url.path), isDirectory: !isArchive)
        let fallbackRoot = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(authorizedRoot.path), isDirectory: true)
        guard let readerBookmark, !readerBookmark.isEmpty else {
            return isArchive
                ? ContainerLocation.canonicalArchive(fallbackURL, canonicalRoot: fallbackRoot)
                : ContainerLocation.canonicalFolder(fallbackURL, canonicalRoot: fallbackRoot)
        }
        let result: Result<(kind: DiskItemKind, canonicalPath: String, canonicalRoot: String), DiskReadingError> =
            await withCheckedContinuation { continuation in
                reader.access.itemKind(readerBookmark, url.path) { continuation.resume(returning: $0) }
            }
        switch result {
        case .success(let info):
            let canonicalURL = URL(fileURLWithPath: info.canonicalPath, isDirectory: !isArchive)
            let canonicalRoot = URL(fileURLWithPath: info.canonicalRoot, isDirectory: true)
            return isArchive
                ? ContainerLocation.canonicalArchive(canonicalURL, canonicalRoot: canonicalRoot)
                : ContainerLocation.canonicalFolder(canonicalURL, canonicalRoot: canonicalRoot)
        case .failure:
            return isArchive
                ? ContainerLocation.canonicalArchive(fallbackURL, canonicalRoot: fallbackRoot)
                : ContainerLocation.canonicalFolder(fallbackURL, canonicalRoot: fallbackRoot)
        }
    }

    private nonisolated static func canonicalFavoriteViaReader(
        url: URL,
        using readerAccess: LocationAccess
    ) async -> (URL, PlaceAccess?) {
        let placeAccess = try? await PlaceAccess.make(
            for: url,
            createPlain: readerAccess.plainBookmark,
            createSaved: readerAccess.bookmark
        )
        guard let bookmark = placeAccess?.forReader, !bookmark.isEmpty else {
            return (URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(url.path), isDirectory: true), placeAccess)
        }
        let result: Result<(kind: DiskItemKind, canonicalPath: String, canonicalRoot: String), DiskReadingError> =
            await withCheckedContinuation { continuation in
                readerAccess.itemKind(bookmark, url.path) { continuation.resume(returning: $0) }
            }
        switch result {
        case .success(let info):
            return (URL(fileURLWithPath: info.canonicalPath, isDirectory: true), placeAccess)
        case .failure:
            return (URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(url.path), isDirectory: true), placeAccess)
        }
    }

    private var ownAccess: TabAccess { TabAccess(grant: activeAccess, root: authorizedParentRootURL) }

    /// What a new tab shows for a card. An image opens in single view in its own folder or archive.
    private func tabPlace(_ item: BrowserItem) -> ClosedTabRecord? {
        guard item.kind.isContainer else {
            guard let here = place else { return nil }
            return ClosedTabRecord(location: here.location, currentItemID: here.openedAsSingleFile ? here.currentItemID : item.id,
                                   viewMode: .singleImage, grant: here.grant, openedAsSingleFile: here.openedAsSingleFile)
        }
        guard let root = authorizedParentRootURL else { return nil }
        let location: ContainerLocation?
        if let shown = shownPlace {
            let canonicalURL = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(item.url.path), isDirectory: false)
            location = item.kind == .folder
                ? ContainerLocation.canonicalFolder(canonicalURL, canonicalRoot: shown.root)
                : ContainerLocation.canonicalArchive(canonicalURL, canonicalRoot: shown.root)
        } else {
            location = item.kind == .folder ? .folder(item.url, authorizedRoot: root) : .archive(item.url, authorizedRoot: root)
        }
        return location.map { ClosedTabRecord(location: $0, currentItemID: nil, viewMode: viewMode, grant: ownAccess) }
    }
}

/// Marks the area of a card for the mouse wheel click, which SwiftUI does not report. It takes no event
/// itself, so every other click goes to the card as before.
struct WheelClickArea: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> AreaView { AreaView() }
    func updateNSView(_ view: AreaView, context: Context) { view.action = action }

    final class AreaView: NSView {
        var action: () -> Void = {}
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// The card under `point` in window coordinates, as far as it is scrolled into view.
    static func area(at point: NSPoint, in view: NSView?) -> AreaView? {
        guard let view, !view.isHiddenOrHasHiddenAncestor else { return nil }
        // `visibleRect` alone can be larger than the card.
        if let area = view as? AreaView, area.bounds.intersection(area.visibleRect).contains(area.convert(point, from: nil)) { return area }
        for child in view.subviews.reversed() { if let found = area(at: point, in: child) { return found } }
        return nil
    }
}
