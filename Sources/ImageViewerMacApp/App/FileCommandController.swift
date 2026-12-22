import AppKit
import Foundation
import ImageViewerCore
import SwiftUI

/// File commands of the menu bar and the Delete key (`018` T082/T083, FR-015, FR-019, contract C7).
public enum FileCommand: CaseIterable, Sendable {
    case trash, undo, reveal, copyFile, copyImage, rename, move, copy, tags
}

/// What a file command acts on: only what the UI shows as selected (Constitution VII).
enum FileCommandTarget: Equatable {
    /// The image or video that is open, or highlighted in the browser with no selection.
    case current
    /// The browser selection, or the card highlighted with the arrow keys.
    case items([BrowserItem])
    case nothing
}

extension MacViewerModel {
    var fileCommandTarget: FileCommandTarget {
        guard viewMode == .browser else { return session.currentEntry == nil ? .nothing : .current }
        if !browserSelection.isEmpty {
            let items = selectedBrowserItems
            return items.isEmpty ? .nothing : .items(items)
        }
        guard let id = browserHighlightedID, let item = browserItems.first(where: { $0.id == id }) else { return .nothing }
        return item.entry != nil && item.id == session.currentEntry?.id ? .current : .items([item])
    }

    /// Whether the menu item is enabled. Menus ask on every change, so this only looks at IDs.
    public func canPerform(_ command: FileCommand) -> Bool {
        switch command {
        case .reveal:
            return isArchiveSession || hasFileCommandTarget
        case .copyFile:
            return !isArchiveSession && hasFileCommandTarget
        case .copyImage:
            return (viewMode != .browser || browserSelection.isEmpty) && (currentImage != nil || currentSurface != nil)
        case .undo:
            // While a text field has focus, `⌘Z` and `⌘⌫` belong to the field.
            return !isBrowserInputBlocked && !isTextInputFocused && lastUndoableAction != nil
        case .trash:
            return !isBrowserInputBlocked && !isTextInputFocused && !isArchiveSession && hasFileCommandTarget
        case .move, .copy, .tags:
            return !isBrowserInputBlocked && !isArchiveSession && hasFileCommandTarget
        case .rename:
            return !isBrowserInputBlocked && !isArchiveSession && hasFileCommandTarget && renameDisabledReason == nil
        }
    }

    private var hasFileCommandTarget: Bool {
        guard viewMode == .browser else { return session.currentEntry != nil }
        guard browserSelection.isEmpty else { return true }
        return browserHighlightedID.map { cardKind(of: $0) != nil } ?? false
    }

    /// The kind of a visible card, or `nil` when no card with this ID is shown.
    private func cardKind(of id: String) -> ItemKind? {
        if case .folder = session.accessMode, !isRecursiveEffective,
           let container = scanCoordinator.containers.first(where: { $0.id == id }) {
            return browserFilter.matches(container) ? container.kind : nil
        }
        return filteredEntries.first { $0.entry.id == id }.map { $0.entry.mediaKind == .video ? .video : .image }
    }

    /// Why Rename is disabled for this selection, or `nil` when the reason is not the selection.
    public var renameDisabledReason: String? {
        guard viewMode == .browser, !isArchiveSession else { return nil }
        if browserSelection.count >= 2 { return localized("menu.rename.disabled.multiple") }
        guard let id = browserSelection.ids.first ?? browserHighlightedID, let kind = cardKind(of: id) else { return nil }
        return kind.isContainer ? localized("menu.rename.disabled.container") : nil
    }

    public func perform(_ command: FileCommand) async {
        guard canPerform(command) else { return }
        if command == .undo { return undoLastAction() }
        if command == .copyImage { return await copyCurrentImage() }
        switch fileCommandTarget {
        case .nothing:
            if command == .reveal { revealCurrentInFinder() }
        case .current:
            switch command {
            case .trash: requestMoveToTrash()
            case .reveal: revealCurrentInFinder()
            case .copyFile: await copyCurrentFile()
            case .rename: requestRename()
            case .move: moveCurrentToFolder()
            case .copy: copyCurrentToFolder()
            case .undo, .copyImage, .tags: break
            }
        case .items(let items):
            switch command {
            case .trash: await requestBatchTrash(items)
            case .reveal: revealItems(items)
            case .copyFile: await copyFiles(items)
            case .rename: if items.count == 1, let entry = items[0].entry { requestRename(entry) }
            case .move: await moveItems(items)
            case .copy: await copyItems(items)
            case .undo, .copyImage, .tags: break
            }
        }
    }

    /// Tags menu: the same targets as `perform`.
    public func performTag(_ color: FinderColorTag) {
        guard canPerform(.tags) else { return }
        switch fileCommandTarget {
        case .nothing: break
        case .current: toggleColorTag(color)
        case .items(let items): toggleColorTag(color, forItems: items)
        }
    }

    private func copyFiles(_ items: [BrowserItem]) async {
        if await !clipboardPresenter.copyFileReferences(urls: items.map(\.url)) {
            diagnosticMessage = localized("error.organizeFailed")
        }
    }

    /// The plain Delete key in a viewer window. Returns whether the key was used.
    func handleDeleteKey() -> Bool {
        guard canPerform(.trash) else { return false }
        Task { await perform(.trash) }
        return true
    }
}

/// `⌘Z` in a text field (`018` T098, FR-019). The File menu owns the `⌘Z` shortcut, so the system's
/// "Undo Typing" item has none and the field would never see the key.
@MainActor
enum TextFieldUndo {
    static func handle(_ event: NSEvent, firstResponder: NSResponder?) -> Bool {
        guard let text = firstResponder as? NSText,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function]) == .command,
              GalleryKeyMap.shortcutLetter(for: event) == "z" else { return false }
        if let undo = text.undoManager, undo.canUndo { undo.undo() }
        return true
    }
}

/// Windows showing the viewer, so app-wide key handling skips Settings and system panels.
@MainActor
enum ViewerWindows {
    private static let windows = NSHashTable<NSWindow>.weakObjects()
    static func register(_ window: NSWindow) { windows.add(window) }
    static var all: [NSWindow] { windows.allObjects }
    static func contains(_ window: NSWindow?) -> Bool { window.map(windows.contains) ?? false }
}

/// Registers the window that hosts the viewer.
struct ViewerWindowMarker: NSViewRepresentable {
    final class MarkerView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { ViewerWindows.register(window) }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> MarkerView { MarkerView() }
    func updateNSView(_ nsView: MarkerView, context: Context) {}
}

/// Lock indicator and Info HUD in one trailing column, so neither covers the other (`018` T086).
struct CanvasStatusColumn: View {
    @ObservedObject var model: MacViewerModel
    /// Reports the two frames in the column's coordinate space (layout tests).
    var onFrame: (@MainActor (_ isIndicator: Bool, CGRect) -> Void)?

    nonisolated static let space = "canvasStatusColumn"

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if model.viewMode == .singleImage, let lockText = model.viewLockIndicatorText {
                ViewLockIndicator(
                    text: model.session.currentEntry?.mediaKind == .video
                        ? model.localized("lock.notAppliedToVideo") : lockText
                )
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { onFrame?(true, $0) }
            }
            if model.session.isInfoHUDVisible, let info = model.currentInfo {
                InfoHUDView(model: model, info: info)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { onFrame?(false, $0) }
            }
        }
        .padding(10)
        .coordinateSpace(.named(Self.space))
    }
}
