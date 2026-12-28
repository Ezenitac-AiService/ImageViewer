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
        openTabs(items.compactMap(tabPlace))
    }

    /// A folder of the sidebar tree, which lies in the allowed folder.
    func openTreeNodeInNewTab(_ url: URL, isArchive: Bool) {
        guard !isBrowserInputBlocked, let root = authorizedParentRootURL else { return }
        let location: ContainerLocation?
        if let shown = shownPlace {
            let canonicalURL = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(url.path), isDirectory: false)
            location = isArchive
                ? ContainerLocation.canonicalArchive(canonicalURL, canonicalRoot: shown.root)
                : ContainerLocation.canonicalFolder(canonicalURL, canonicalRoot: shown.root)
        } else {
            location = isArchive
                ? ContainerLocation.archive(url, authorizedRoot: root)
                : ContainerLocation.folder(url, authorizedRoot: root)
        }
        guard let location else { return }
        openTabs([ClosedTabRecord(location: location, currentItemID: nil, viewMode: viewMode, grant: ownAccess)])
    }

    func openFavoriteInNewTab(id: UUID) {
        guard !isBrowserInputBlocked, let url = resolvedFavorite(id: id) else { return }
        context.locations.forgetBookmark(of: url)
        let access = TabAccess(grant: context.access.grant(for: url), root: url)
        openTabs([ClosedTabRecord(location: .folder(ContainerLocation.canonicalize(url)), currentItemID: nil, viewMode: viewMode, grant: access)])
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
