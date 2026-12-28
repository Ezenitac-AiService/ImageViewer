import AppKit
import ImageViewerCore
import SwiftUI

/// Lazy, symlink-free folder tree rooted at the authorized root (`017`, research R13, CWE-22).
/// Children load on first expansion from one `ContainerScanner` listing: folders plus
/// `.zip`/`.cbz` leaves, natural order. Expansion state is in memory only.
@MainActor
public final class FolderTreeModel: ObservableObject {
    @Published public private(set) var root: URL?
    @Published public private(set) var children: [String: [BrowserItem]] = [:]
    @Published public var expanded: Set<String> = []
    private let scanner = ContainerScanner()
    private var refreshCount = 0

    public init() {}

    public func setRoot(_ url: URL?, sortMode: NaturalSortMode) {
        let canonical = url.map(ContainerLocation.canonicalize)
        guard canonical?.path != root?.path else { return }
        root = canonical
        children = [:]
        expanded = []
        if let canonical { expand(canonical, sortMode: sortMode) }
    }

    /// Direct container children of `folder`; never anything outside the root.
    @discardableResult
    public func load(_ folder: URL, sortMode: NaturalSortMode) -> [BrowserItem] {
        let key = ContainerLocation.canonicalize(folder).path
        if let cached = children[key] { return cached }
        guard let root, ContainerLocation.isInside(folder, root: root) else { return [] }
        let items = ((try? scanner.scanFolder(folder, recursive: false, sortMode: sortMode)) ?? [])
            .filter { $0.kind.isContainer }
        children[key] = items
        return items
    }

    /// Lists every loaded folder again, off the main actor, after a file action (`018` T113). Open
    /// folders stay open; a folder that is gone is forgotten. A newer refresh or root wins.
    func refresh(sortMode: NaturalSortMode) async {
        refreshCount += 1
        let (count, startedFor, scanner) = (refreshCount, root, self.scanner)
        let paths = Array(children.keys)
        let listings = await Task.detached(priority: .userInitiated) {
            paths.map { path in
                let items = try? scanner.scanFolder(URL(fileURLWithPath: path, isDirectory: true), recursive: false, sortMode: sortMode)
                return (path: path, items: items?.filter { $0.kind.isContainer })
            }
        }.value
        guard count == refreshCount, startedFor == root else { return }
        var updated = children
        for listing in listings { updated[listing.path] = listing.items }
        expanded.subtract(listings.filter { $0.items == nil }.map(\.path))
        children = updated
    }

    public func isExpanded(_ folder: URL) -> Bool {
        expanded.contains(ContainerLocation.canonicalize(folder).path)
    }

    /// Shows the subfolders of `folder`; it stays open when it already is.
    public func expand(_ folder: URL, sortMode: NaturalSortMode) {
        load(folder, sortMode: sortMode)
        expanded.insert(ContainerLocation.canonicalize(folder).path)
    }

    public func toggle(_ folder: URL, sortMode: NaturalSortMode) {
        if isExpanded(folder) {
            expanded.remove(ContainerLocation.canonicalize(folder).path)
        } else {
            expand(folder, sortMode: sortMode)
        }
    }
}

/// `[Folders | Files]` sidebar (`017`, FR-007, T058). Files keeps the existing flat list.
public struct GallerySidebarView: View {
    @ObservedObject var model: MacViewerModel
    @StateObject private var tree = FolderTreeModel()

    public init(model: MacViewerModel) {
        self.model = model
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
        return HStack(spacing: 2) {
            if isArchive {
                Color.clear.frame(width: 14)
            } else {
                Button {
                    tree.toggle(url, sortMode: model.settings.naturalSortMode)
                } label: {
                    Image(systemName: tree.expanded.contains(key) ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                        .frame(width: 14)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.localized(tree.expanded.contains(key) ? "sidebar.collapse" : "sidebar.expand"))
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
                Button(model.localized("favorites.addToFavorites")) { model.addFolderToFavorites(url) }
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
