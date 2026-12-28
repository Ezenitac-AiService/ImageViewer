import AppKit
import ImageViewerCore
import SwiftUI
import Synchronization

/// Tracks an in-flight reading of a single sidebar tree row (`027` `data-model.md` `SidebarRowReading`).
public struct SidebarRowReading: Equatable, Sendable {
    public let startedAt: ContinuousClock.Instant
    public var isSignVisible: Bool

    public init(startedAt: ContinuousClock.Instant = .now, isSignVisible: Bool = false) {
        self.startedAt = startedAt
        self.isSignVisible = isSignVisible
    }
}

/// Lazy, symlink-free folder tree rooted at the authorized root (`017`, research R13, CWE-22, `027` T020).
/// Rows load asynchronously through `PlaceReader`. A waiting row stays closed, displays its progress sign
/// after `1 s`, times out after `30 s` with `missing.noAnswer`, and closes with `error.placeUnread` on
/// read failure without caching the row as empty. Expansion state is in memory only.
@MainActor
public final class FolderTreeModel: ObservableObject {
    public static let signDelay: Duration = .seconds(1)
    public static let timeoutDelay: Duration = .seconds(30)

    @Published public private(set) var root: URL?
    @Published public private(set) var children: [String: [BrowserItem]] = [:]
    @Published public var expanded: Set<String> = []
    @Published public private(set) var rowReadings: [String: SidebarRowReading] = [:]

    private struct RowRequest {
        let token: UUID
        var waiterID: UInt64?
        var cancelWait: (@Sendable () -> Void)?
        let noticeTask: Task<Void, Never>
        let timeoutTask: Task<Void, Never>
        let loadTask: Task<Void, Never>
    }

    private let placeReader: PlaceReader
    private let clock: PlaceOpeningClock
    private let onMessage: ((LocalizedMessage) -> Void)?
    private let onAnnounce: ((String) -> Void)?
    private var rootBookmark: Data?
    private var rootBookmarkTask: Task<Data?, Never>?
    private var activeRequests: [String: RowRequest] = [:]
    private var refreshCount = 0

    init(
        placeReader: PlaceReader = PlaceReader(),
        clock: PlaceOpeningClock = .live,
        onMessage: ((LocalizedMessage) -> Void)? = nil,
        onAnnounce: ((String) -> Void)? = nil
    ) {
        self.placeReader = placeReader
        self.clock = clock
        self.onMessage = onMessage
        self.onAnnounce = onAnnounce
    }

    public func setRoot(_ url: URL?, sortMode: NaturalSortMode) {
        let normalized = url.map {
            URL(fileURLWithPath: ContainerLocation.normalizeCanonicalPath($0.path), isDirectory: true)
        }
        guard normalized?.path != root?.path else { return }
        cancelAllRowReadings()
        rootBookmarkTask?.cancel()
        rootBookmarkTask = nil
        rootBookmark = nil
        root = normalized
        children = [:]
        expanded = []
        if let normalized { expand(normalized, sortMode: sortMode) }
    }

    /// Direct container children of `folder` when already cached; never anything outside the root.
    @discardableResult
    public func load(_ folder: URL, sortMode: NaturalSortMode) -> [BrowserItem] {
        let key = ContainerLocation.normalizeCanonicalPath(folder.path)
        if let cached = children[key] { return cached }
        guard let root, Self.isLexicallyInside(key, rootPath: root.path) else { return [] }
        expand(folder, sortMode: sortMode)
        return []
    }

    /// Lists every loaded folder again through `PlaceReader` (background class) after a file action (`018` T113).
    /// Open folders stay open; a folder that cannot be read is forgotten. A newer refresh or root wins.
    func refresh(sortMode: NaturalSortMode) async {
        refreshCount += 1
        let (count, startedFor) = (refreshCount, root)
        guard let startedFor else { return }
        let paths = Array(children.keys)
        guard !paths.isEmpty else { return }
        guard let bookmark = await ensureRootBookmark(for: startedFor) else { return }
        guard count == refreshCount, startedFor == root else { return }

        let reader = placeReader
        let listings = await withTaskGroup(of: (String, [BrowserItem]?).self) { group in
            for path in paths {
                let url = URL(fileURLWithPath: path, isDirectory: true)
                group.addTask {
                    let result = await Self.listFolder(
                        reader: reader,
                        bookmark: bookmark,
                        url: url,
                        sortMode: sortMode,
                        readingClass: .background
                    )
                    switch result {
                    case .success(let reading):
                        return (path, Self.browserItems(from: reading))
                    case .failure:
                        return (path, nil)
                    }
                }
            }
            var collected: [(String, [BrowserItem]?)] = []
            for await entry in group {
                collected.append(entry)
            }
            return collected
        }
        guard count == refreshCount, startedFor == root else { return }
        var updated = children
        for (path, items) in listings {
            updated[path] = items
        }
        expanded.subtract(listings.filter { $0.1 == nil }.map(\.0))
        children = updated
    }

    public func isExpanded(_ folder: URL) -> Bool {
        expanded.contains(ContainerLocation.normalizeCanonicalPath(folder.path))
    }

    /// Loads and expands `folder` asynchronously through `PlaceReader`.
    /// While waiting, the row stays closed and exposes `rowReadings[key]` (`SidebarRowReading`).
    public func expand(_ folder: URL, sortMode: NaturalSortMode) {
        let key = ContainerLocation.normalizeCanonicalPath(folder.path)
        if children[key] != nil {
            expanded.insert(key)
            return
        }
        if rowReadings[key] != nil { return }
        guard let root, Self.isLexicallyInside(key, rootPath: root.path) else { return }

        let token = UUID()
        let startedRoot = root
        let displayName = LogRedactor.sanitize(folder.lastPathComponent)
        rowReadings[key] = SidebarRowReading(startedAt: clock.now(), isSignVisible: false)

        let clock = self.clock
        let noticeTask = Task { @MainActor [weak self] in
            try? await clock.sleep(Self.signDelay)
            guard !Task.isCancelled, let self, self.activeRequests[key]?.token == token else { return }
            self.rowReadings[key]?.isSignVisible = true
            self.onAnnounce?(displayName)
        }
        let timeoutTask = Task { @MainActor [weak self] in
            try? await clock.sleep(Self.timeoutDelay)
            guard !Task.isCancelled, let self, self.activeRequests[key]?.token == token else { return }
            self.cancelRowReading(forKey: key)
            self.onMessage?(.key("missing.noAnswer", name: displayName))
        }
        let targetURL = URL(fileURLWithPath: key, isDirectory: true)
        let loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            guard let bookmark = await self.ensureRootBookmark(for: startedRoot) else {
                guard self.activeRequests[key]?.token == token, self.root == startedRoot else { return }
                self.finishRowReading(forKey: key, token: token)
                self.onMessage?(.key("error.placeUnread", name: displayName))
                return
            }
            guard self.activeRequests[key]?.token == token, self.root == startedRoot else { return }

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
                let waiterID = self.placeReader.listFolder(
                    bookmark: bookmark,
                    url: targetURL,
                    recursive: false,
                    sortMode: sortMode,
                    readingClass: .chosen,
                    accessID: nil
                ) { outcome in
                    finish(outcome)
                }
                if self.activeRequests[key]?.token == token {
                    self.activeRequests[key]?.waiterID = waiterID
                    self.activeRequests[key]?.cancelWait = { finish(.failure(.cancelled)) }
                } else {
                    self.placeReader.cancel(waiterID: waiterID)
                    finish(.failure(.cancelled))
                }
            }

            guard self.activeRequests[key]?.token == token, self.root == startedRoot else { return }
            self.finishRowReading(forKey: key, token: token)
            switch result {
            case .success(let reading):
                self.children[key] = Self.browserItems(from: reading)
                self.expanded.insert(key)
            case .failure(.cancelled):
                break
            case .failure(.notReachable):
                self.onMessage?(.key("missing.noAnswer", name: displayName))
            case .failure:
                self.onMessage?(.key("error.placeUnread", name: displayName))
            }
        }

        activeRequests[key] = RowRequest(
            token: token,
            waiterID: nil,
            cancelWait: nil,
            noticeTask: noticeTask,
            timeoutTask: timeoutTask,
            loadTask: loadTask
        )
    }

    public func toggle(_ folder: URL, sortMode: NaturalSortMode) {
        let key = ContainerLocation.normalizeCanonicalPath(folder.path)
        if expanded.contains(key) {
            expanded.remove(key)
        } else if rowReadings[key] != nil {
            cancelRowReading(forKey: key)
        } else {
            expand(folder, sortMode: sortMode)
        }
    }

    /// Accessibility label for a sidebar tree row's expand/collapse/waiting control (both ko and en).
    public static func arrowAccessibilityLabel(
        name: String,
        isExpanded: Bool,
        isSignVisible: Bool,
        localized: (String) -> String
    ) -> String {
        if isSignVisible {
            return String(format: localized("tab.waiting"), LogRedactor.sanitize(name))
        }
        return localized(isExpanded ? "sidebar.collapse" : "sidebar.expand")
    }

    // MARK: - Helpers

    private func cancelRowReading(forKey key: String) {
        guard let request = activeRequests.removeValue(forKey: key) else { return }
        request.noticeTask.cancel()
        request.timeoutTask.cancel()
        request.loadTask.cancel()
        if let waiterID = request.waiterID {
            placeReader.cancel(waiterID: waiterID)
        }
        request.cancelWait?()
        rowReadings.removeValue(forKey: key)
    }

    private func finishRowReading(forKey key: String, token: UUID) {
        guard activeRequests[key]?.token == token else { return }
        let request = activeRequests.removeValue(forKey: key)
        request?.noticeTask.cancel()
        request?.timeoutTask.cancel()
        rowReadings.removeValue(forKey: key)
    }

    private func cancelAllRowReadings() {
        let keys = Array(activeRequests.keys)
        for key in keys {
            cancelRowReading(forKey: key)
        }
    }

    private func ensureRootBookmark(for rootURL: URL) async -> Data? {
        if root == rootURL, let cached = rootBookmark { return cached }
        if let existing = rootBookmarkTask { return await existing.value }
        let createPlain = placeReader.access.plainBookmark
        let task = Task<Data?, Never> {
            let access = try? await PlaceAccess.make(
                for: rootURL,
                savedBookmark: Data(),
                createPlain: createPlain,
                createSaved: { _ in Data() }
            )
            return access?.forReader
        }
        rootBookmarkTask = task
        let data = await task.value
        guard root == rootURL else { return nil }
        rootBookmarkTask = nil
        if let data { rootBookmark = data }
        return data
    }

    private nonisolated static func listFolder(
        reader: PlaceReader,
        bookmark: Data,
        url: URL,
        sortMode: NaturalSortMode,
        readingClass: PlaceReadingClass
    ) async -> Result<PlaceReading, PlaceReaderError> {
        await withCheckedContinuation { continuation in
            reader.listFolder(
                bookmark: bookmark,
                url: url,
                recursive: false,
                sortMode: sortMode,
                readingClass: readingClass,
                accessID: nil
            ) { outcome in
                continuation.resume(returning: outcome)
            }
        }
    }

    private nonisolated static func browserItems(from reading: PlaceReading) -> [BrowserItem] {
        reading.cards.compactMap { item in
            let isFolder = item.kind == .folder
            let url = reading.url.appendingPathComponent(item.id, isDirectory: isFolder)
            let tags = Set(item.tagRawValues.compactMap(FinderColorTag.init(rawValue:)))
            let kind: ItemKind
            switch item.kind {
            case .folder:
                kind = .folder
            case .archive:
                guard let raw = item.archiveFormatRaw, let format = ArchiveFormat(rawValue: raw) else { return nil }
                kind = .archive(format)
            case .image, .video, .unsupported:
                return nil
            }
            return BrowserItem(
                id: item.id,
                kind: kind,
                name: item.name,
                url: url,
                fileSize: item.fileSize,
                modifiedAt: item.modifiedAt,
                tags: tags,
                entry: nil
            )
        }
    }

    private static func isLexicallyInside(_ path: String, rootPath: String) -> Bool {
        if path == rootPath { return true }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return path.hasPrefix(prefix)
    }
}

/// `[Folders | Files]` sidebar (`017`, FR-007, T058). Files keeps the existing flat list.
public struct GallerySidebarView: View {
    @ObservedObject var model: MacViewerModel
    @StateObject private var tree: FolderTreeModel

    public init(model: MacViewerModel) {
        self.model = model
        _tree = StateObject(wrappedValue: FolderTreeModel(
            placeReader: model.context.placeReader,
            onMessage: { [weak model] message in
                model?.diagnostic = message
            },
            onAnnounce: { [weak model] name in
                guard let model, !model.isTabHidden else { return }
                let text = String(format: model.localized("tab.waiting"), name)
                model.gallery.announce(text, .low)
            }
        ))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("", selection: $model.sidebarMode) {
                Text(model.localized("sidebar.folders")).tag(SidebarMode.folders)
                Text(model.localized("sidebar.files")).tag(SidebarMode.files)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)
            Divider()
            if model.sidebarMode == .files {
                SidebarView(model: model)
            } else {
                foldersPane
            }
        }
        .onAppear {
            tree.setRoot(model.shownPlace?.root ?? model.authorizedParentRootURL, sortMode: model.settings.naturalSortMode)
            model.refreshFavoriteStates()
        }
        .onChange(of: model.shownPlace?.root ?? model.authorizedParentRootURL) { _, root in
            tree.setRoot(root, sortMode: model.settings.naturalSortMode)
        }
        .onChange(of: model.folderTreeRevision) {
            Task { await tree.refresh(sortMode: model.settings.naturalSortMode) }
        }
    }

    private var foldersPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                favoritesSection
                Divider()
                treeSection
                Divider()
                tagSection
            }
            .padding(8)
        }
    }

    // MARK: Favorites

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(model.localized("favorites.title")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    model.addCurrentFolderToFavorites()
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .disabled(model.currentFolderURL == nil || model.isFavoritesLimitReached)
                .tooltip(model.localized("favorites.addCurrent"))
                .accessibilityLabel(model.localized("favorites.addCurrent"))
            }
            if let notice = model.favoritesLimitNotice {
                Text(notice).font(.caption).foregroundStyle(.secondary)
            }
            if model.settings.favoriteFolders.isEmpty {
                Text(model.localized("favorites.empty")).font(.caption).foregroundStyle(.tertiary)
            }
            ForEach(Array(model.settings.favoriteFolders.enumerated()), id: \.element.id) { index, favorite in
                favoriteRow(favorite)
                    .onDrag { NSItemProvider(object: favorite.id.uuidString as NSString) }
                    .onDrop(of: [.text], isTargeted: nil) { providers in
                        guard let provider = providers.first else { return false }
                        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                            guard let text = object as? String, let id = UUID(uuidString: text) else { return }
                            Task { @MainActor in
                                guard let from = model.settings.favoriteFolders.firstIndex(where: { $0.id == id }) else { return }
                                model.moveFavorites(fromOffsets: IndexSet(integer: from), toOffset: index > from ? index + 1 : index)
                            }
                        }
                        return true
                    }
            }
        }
    }

    @ViewBuilder
    private func favoriteRow(_ favorite: FavoriteFolder) -> some View {
        let name = LogRedactor.sanitize(favorite.displayName)
        if favorite.state == .unresolvable {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.secondary)
                Text(name).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 2)
                Button(model.localized("favorites.reauthorize")) { model.reauthorizeFavorite(id: favorite.id) }
                    .buttonStyle(.borderless).font(.caption)
                Button(model.localized("favorites.remove")) { model.removeFavorite(id: favorite.id) }
                    .buttonStyle(.borderless).font(.caption)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(name), \(model.localized("favorites.unresolvable"))")
        } else {
            Button {
                model.openFavorite(id: favorite.id)
            } label: {
                Label(name, systemImage: "star.fill")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button(model.localized("tab.openInNewTab")) { model.openFavoriteInNewTab(id: favorite.id) }
                Button(model.localized("favorites.remove")) { model.removeFavorite(id: favorite.id) }
            }
        }
    }

    // MARK: Tree

    @ViewBuilder
    private var treeSection: some View {
        if let root = tree.root {
            VStack(alignment: .leading, spacing: 1) {
                treeRow(name: root.lastPathComponent, url: root, isArchive: false, depth: 0)
                if tree.isExpanded(root) {
                    AnyView(treeChildren(of: root, depth: 1))
                }
            }
        } else {
            Text(model.localized("sidebar.noTree")).font(.caption).foregroundStyle(.secondary)
            Button(model.localized("menu.grantFolder")) { model.grantParentFolderFromPanel() }
                .buttonStyle(.borderless)
        }
    }

    private func treeChildren(of folder: URL, depth: Int) -> some View {
        let items = tree.children[ContainerLocation.normalizeCanonicalPath(folder.path)] ?? []
        return ForEach(items) { item in
            VStack(alignment: .leading, spacing: 1) {
                treeRow(name: item.name, url: item.url, isArchive: item.kind != .folder, depth: depth)
                if item.kind == .folder, tree.isExpanded(item.url) {
                    AnyView(treeChildren(of: item.url, depth: depth + 1))
                }
            }
        }
    }

    private func treeRow(name: String, url: URL, isArchive: Bool, depth: Int) -> some View {
        let key = ContainerLocation.normalizeCanonicalPath(url.path)
        let isCurrent = model.currentContainer?.url.path == key
        let isExpanded = tree.expanded.contains(key)
        let isSignVisible = tree.rowReadings[key]?.isSignVisible == true
        return HStack(spacing: 2) {
            if isArchive {
                Color.clear.frame(width: 14)
            } else {
                Button {
                    tree.toggle(url, sortMode: model.settings.naturalSortMode)
                } label: {
                    if isSignVisible {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 14)
                    } else {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption2)
                            .frame(width: 14)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(FolderTreeModel.arrowAccessibilityLabel(
                    name: name,
                    isExpanded: isExpanded,
                    isSignVisible: isSignVisible,
                    localized: model.localized
                ))
            }
            Button {
                if !isArchive { tree.expand(url, sortMode: model.settings.naturalSortMode) }
                Task { await model.openTreeNode(url: url, isArchive: isArchive) }
            } label: {
                Label(LogRedactor.sanitize(name), systemImage: isArchive ? "doc.zipper" : "folder")
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())  // the whole row takes the click, not only the text
            }
            .buttonStyle(.plain)
        }
        .contextMenu {
            Button(model.localized("tab.openInNewTab")) { model.openTreeNodeInNewTab(url, isArchive: isArchive) }
            if !isArchive {
                Button(model.localized("favorites.addToFavorites")) {
                    Task { @MainActor in await model.addFolderToFavoritesAsync(url) }
                }
                    .disabled(model.isFavoritesLimitReached)
            }
        }
        .padding(.leading, CGFloat(depth) * 12)
        .padding(.vertical, 2)
        .background(isCurrent ? Color.accentColor.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
    }

    // MARK: Tags

    private var tagSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.localized("sidebar.tags")).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(FinderColorTag.allCases, id: \.self) { color in
                    Button {
                        model.toggleTagFilter(color)
                    } label: {
                        Circle()
                            .fill(color.swatch)
                            .frame(width: 14, height: 14)
                            .overlay(Circle().stroke(Color.primary, lineWidth: model.tagFilter.selectedColors.contains(color) ? 2 : 0))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(model.localized("tag.\(color.rawValue)"))
                    .accessibilityAddTraits(model.tagFilter.selectedColors.contains(color) ? .isSelected : [])
                }
            }
            Toggle(model.localized("filter.untagged"), isOn: Binding(
                get: { model.tagFilter.includeUntagged },
                set: { _ in model.toggleUntaggedFilter() }
            ))
            .toggleStyle(.checkbox)
            .font(.caption)
        }
    }
}

extension MacViewerModel {
    /// Tree click: folders and archive leaves open through `openContainer` (contract C2).
    public func openTreeNode(url: URL, isArchive: Bool) async {
        guard let root = authorizedParentRootURL else { return }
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
        await openContainer(location, origin: .user)
    }
}
