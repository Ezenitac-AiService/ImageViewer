import AppKit
import Foundation
import ImageViewerCore

/// Browser card list, layout frames, `↑`/`↓` selection and single-view keyboard pan (`017`, US2).
extension MacViewerModel {
    public static let browserSpacing: CGFloat = 10

    /// Containers first (folder sessions only), then the active media navigation set (FR-011, Q7).
    public var browserItems: [BrowserItem] {
        var items: [BrowserItem] = []
        // Recursive mode shows the flattened images/videos only: no folder or archive cards (Q21).
        if case .folder = session.accessMode, !isRecursiveEffective {
            let filter = browserFilter
            items = scanCoordinator.containers.filter { filter.matches($0) }.map { container in
                var item = container
                if scanCoordinator.archiveStates[container.id] == .encrypted { item.isEncryptedArchive = true }
                return item
            }
        }
        for (_, entry) in filteredEntries {
            let info = scanCoordinator.info(for: entry.id)
            let name = entry.archiveDescriptor != nil ? (entry.id as NSString).lastPathComponent : (info?.name ?? entry.id)
            items.append(BrowserItem(
                id: entry.id,
                kind: entry.mediaKind == .video ? .video : .image,
                name: name,
                url: entry.url,
                fileSize: info?.fileSize ?? (entry.fileSizeBytes > 0 ? entry.fileSizeBytes : nil),
                modifiedAt: info?.modifiedAt,
                tags: entryTags[entry.id] ?? info?.tags ?? [],  // `fileTags`, without looking the file up twice
                aspectRatio: thumbnailAspectRatio(for: entry.id),
                entry: entry
            ))
        }
        return items
    }

    /// The color tags of a listed file: those given here or in another window, else those read with the
    /// folder. Cards, sort order, filter, sidebar, and Info HUD all use them (`019` T109).
    func fileTags(_ id: String) -> Set<FinderColorTag> {
        entryTags[id] ?? scanCoordinator.info(for: id)?.tags ?? []
    }

    func thumbnailAspectRatio(for id: String) -> Double? {
        guard let image = thumbnailCoordinator.images[id], image.size.height > 0 else { return nil }
        return Double(image.size.width / image.size.height)
    }

    /// Image-area height added below each card for the caption (and the optional metadata line).
    public var browserCardTextHeight: CGFloat {
        BrowserCardView.textHeight(showMetadataLine: settings.showCardMetadataLine)
    }

    public func browserFrames(for items: [BrowserItem], width: CGFloat) -> [CGRect] {
        BrowserLayoutFrames.frames(
            style: settings.browserLayoutStyle,
            aspectRatios: items.map { $0.kind.isContainer ? 1.0 : ($0.aspectRatio ?? 1.0) },
            containerWidth: width,
            cardSize: CGFloat(settings.thumbnailCardSize),
            spacing: Self.browserSpacing
        )
    }

    /// The highlighted card: keyboard selection, else the current entry.
    public var browserHighlightedID: String? {
        browserSelectedID ?? session.currentEntry?.id
    }

    /// `↑`/`↓` in the browser: nearest center in the adjacent row; clamps at the edges (FR-012, Q19).
    public func moveBrowserSelection(_ direction: BrowserVerticalDirection) {
        noteNonBoundaryInput()
        guard viewMode == .browser, !shortcutContext.hasBlockingFocus else { return }
        let items = browserItems
        guard !items.isEmpty else { return }
        let width = browserContentWidth > 0 ? browserContentWidth : 800
        let frames = browserFrames(for: items, width: width)
        let current = browserHighlightedID.flatMap { id in items.firstIndex { $0.id == id } }
        guard let current else {
            browserSelectedID = items[direction == .down ? 0 : items.count - 1].id
            return
        }
        let target = BrowserRowNavigator.target(from: current, frames: frames, direction: direction, layout: settings.browserLayoutStyle)
        browserSelectedID = items[target].id
    }

    /// Opens a card: containers through `openContainer`, media in the single view.
    public func openBrowserItem(_ item: BrowserItem) async {
        browserSelectedID = nil
        switch item.kind {
        case .folder:
            if let root = authorizedParentRootURL {
                let location: ContainerLocation?
                if let shown = shownPlace {
                    let canonicalURL = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(item.url.path), isDirectory: false)
                    location = ContainerLocation.canonicalFolder(canonicalURL, canonicalRoot: shown.root)
                        ?? ContainerLocation.folder(item.url, authorizedRoot: root)
                } else {
                    location = ContainerLocation.folder(item.url, authorizedRoot: root)
                }
                if let location {
                    await openContainer(location, origin: .user)
                    return
                }
            }
            openFolder(url: item.url, persistBookmark: false, acquireSecurityScope: false)
        case .archive:
            if let root = authorizedParentRootURL {
                let location: ContainerLocation?
                if let shown = shownPlace {
                    let canonicalURL = URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath(item.url.path), isDirectory: false)
                    location = ContainerLocation.canonicalArchive(canonicalURL, canonicalRoot: shown.root)
                        ?? ContainerLocation.archive(item.url, authorizedRoot: root)
                } else {
                    location = ContainerLocation.archive(item.url, authorizedRoot: root)
                }
                if let location {
                    await openContainer(location, origin: .user)
                    return
                }
            }
            await loadArchive(url: item.url, acquireSecurityScope: false, authorizedRoot: nil)
        case .image, .video:
            if let index = session.entries.firstIndex(where: { $0.id == item.id }) {
                openEntryFromBrowser(at: index)
            }
        }
    }

    /// Single-view `↑`/`↓`: a vertical pan step when zoomed beyond fit, clamped at the image edges;
    /// a no-op at fit; never changes the image or container (FR-012, contract C1).
    public func panVertically(_ direction: BrowserVerticalDirection) {
        let command: GalleryCommand = direction == .up ? .panUp : .panDown
        guard ShortcutGate.allows(command, context: shortcutContext) else { return }
        let viewport = canvasViewportSize
        let step = max(40, viewport.height * 0.1)
        // `↑` reveals the upper part of the image, so the image moves down (AppKit y is up).
        let dy: CGFloat = direction == .up ? -step : step
        var requested = session.panOffset
        requested.y += dy
        if let info = currentInfo, viewport.width > 0, viewport.height > 0 {
            let content = ViewportGeometry.fittedSize(
                imageSize: CGSize(width: info.pixelWidth, height: info.pixelHeight),
                viewportSize: viewport,
                quarterTurns: session.transform.quarterTurns,
                fitMode: session.transform.fitMode,
                zoomScale: session.zoomScale
            )
            requested = ViewportGeometry.clampedPanOffset(requested, contentSize: content, viewportSize: viewport)
        }
        session.setPan(requested)
    }
}

/// Arrow-key routing for the gallery key monitor.
public enum GalleryArrowKey {
    public static let upArrow: UInt16 = 126
    public static let downArrow: UInt16 = 125

    public static func direction(forKeyCode keyCode: UInt16) -> BrowserVerticalDirection? {
        switch keyCode {
        case upArrow: return .up
        case downArrow: return .down
        default: return nil
        }
    }
}

extension MacViewerModel {
    /// Persists a change to the `017` gallery settings (card size, metadata line, previews, …).
    public func updateGallerySettings(_ change: (inout AppSettings) -> Void) {
        var updated = settings
        change(&updated)
        updated = updated.normalized()
        let previewChanged = updated.folderPreviewStyle != settings.folderPreviewStyle
        settings = updated
        saveSettings()
        if previewChanged, case .folder(let url, _) = session.accessMode {
            scanCoordinator.scan(folder: url, sortMode: updated.naturalSortMode, previewStyle: updated.folderPreviewStyle)
        }
    }
}

// MARK: - Sort (FR-002, Q11, Q22, Q27, SC-007)

extension MacViewerModel {
    /// Media entries ordered by the persisted sort key; archives keep natural name order (Q11).
    func sortedForBrowser(_ entries: [ImageEntry]) -> [ImageEntry] {
        guard !(settings.browserSortKey == .name && settings.browserSortAscending) else { return entries }
        let items = entries.map { entry -> BrowserItem in
            let info = scanCoordinator.info(for: entry.id)
            return BrowserItem(
                id: entry.id,
                kind: entry.mediaKind == .video ? .video : .image,
                name: info?.name ?? (entry.id as NSString).lastPathComponent,
                url: entry.url,
                fileSize: info?.fileSize ?? entry.fileSizeBytes,
                modifiedAt: info?.modifiedAt,
                tags: fileTags(entry.id),
                captureDate: scanCoordinator.captureDate(for: entry.url),
                entry: entry
            )
        }
        let sorted = BrowserSorter.sort(
            items,
            key: settings.browserSortKey,
            ascending: settings.browserSortAscending,
            naturalSortMode: settings.naturalSortMode
        )
        return sorted.compactMap(\.entry)
    }

    /// Re-orders the current folder session in place, keeping the current entry selected.
    public func applyBrowserSort() {
        guard case .folder = session.accessMode, !session.entries.isEmpty else { return }
        let currentID = session.currentEntry?.id
        let sorted = sortedForBrowser(naturalOrder(session.entries))
        guard sorted.map(\.id) != session.entries.map(\.id) else { return }
        session.entries = sorted
        if let currentID, let index = sorted.firstIndex(where: { $0.id == currentID }) {
            session.currentIndex = index
        }
    }

    private func naturalOrder(_ entries: [ImageEntry]) -> [ImageEntry] {
        NaturalFilenameComparator.sorted(entries, mode: settings.naturalSortMode) { $0.id }
    }

    /// Q22: show Date Modified order first (the sorter's fallback), re-sort once when dates arrive.
    func startCaptureDateLoadingIfNeeded() {
        guard settings.browserSortKey == .exifDate, case .folder = session.accessMode else { return }
        scanCoordinator.loadCaptureDates(for: session.entries) { [weak self] in
            self?.captureDateResortCount += 1
            self?.applyBrowserSort()
        }
    }

    /// Toolbar Sort menu: key and direction, persisted (`AppSettings.browserSortKey/Ascending`).
    public func setBrowserSort(key: BrowserSortKey, ascending: Bool) {
        browserSelection.clear()  // `018` C6: a sort change clears the selection.
        updateGallerySettings {
            $0.browserSortKey = key
            $0.browserSortAscending = ascending
        }
        applyBrowserSort()
        startCaptureDateLoadingIfNeeded()
    }

    /// Toolbar Name sub-choice: shares `naturalSortMode` with Settings (SC-007).
    public func setNameSortMode(_ mode: NaturalSortMode) {
        browserSelection.clear()  // `018` C6: a sort change clears the selection.
        updateGallerySettings { $0.naturalSortMode = mode }
        if case .folder(let url, _) = session.accessMode {
            scanCoordinator.scan(folder: url, sortMode: mode, previewStyle: settings.folderPreviewStyle)
        }
        applyBrowserSort()
        startCaptureDateLoadingIfNeeded()
    }
}

// MARK: - Media summary (FR-002)

extension MacViewerModel {
    /// Counts for the toolbar summary; `filtered` is set while a filter narrows the media set.
    public var mediaSummary: MediaSummary {
        let recursive = isRecursiveEffective
        let isFolder: Bool
        if case .folder = session.accessMode { isFolder = true } else { isFolder = false }
        let containers = isFolder ? scanCoordinator.containers : []
        let images = session.entries.filter { $0.mediaKind == .image }.count
        let videos = session.entries.count - images
        var summary = MediaSummary(
            folders: recursive ? 0 : containers.filter { $0.kind == .folder }.count,
            archives: recursive ? nil : containers.filter { $0.kind != .folder }.count,
            images: images,
            videos: videos
        )
        let filtered = filteredEntries.map(\.entry)
        if filtered.count != session.entries.count {
            let fImages = filtered.filter { $0.mediaKind == .image }.count
            summary.filtered = MediaCounts(folders: 0, archives: 0, images: fImages, videos: filtered.count - fImages)
        }
        return summary
    }

    /// Localized, plural-aware summary text: full ("3 folders · 2 archives · 120 images · 4 videos")
    /// or short ("124 items"). `nil` counts read "Counting…".
    public func summaryText(_ summary: MediaSummary, short: Bool) -> String {
        guard !summary.isCounting else { return localized("summary.counting") }
        func part(_ key: String, _ n: Int?) -> String? {
            guard let n, n > 0 else { return nil }
            return String(format: localized("summary.\(key).\(n == 1 ? "one" : "other")"), n)
        }
        let media = (summary.images ?? 0) + (summary.videos ?? 0)
        if short {
            if let filtered = summary.filtered {
                return String(format: localized("summary.filteredShort"), filtered.images + filtered.videos, media)
            }
            return part("item", media) ?? localized("summary.empty")
        }
        if let filtered = summary.filtered {
            return String(format: localized("summary.filtered"), filtered.images + filtered.videos, media)
        }
        let parts = [part("folder", summary.folders), part("archive", summary.archives), part("image", summary.images), part("video", summary.videos)].compactMap { $0 }
        return parts.isEmpty ? localized("summary.empty") : parts.joined(separator: " · ")
    }
}
