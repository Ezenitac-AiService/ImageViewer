import AppKit
import ImageViewerCore
import SwiftUI

/// The menu bar of the viewer. It acts on the front window and describes it (`019` FR-002); without
/// a window only "Open…" and the system's own items work.
struct ViewerCommands: Commands {
    private let coordinator: WindowCoordinator
    @ObservedObject private var front: FrontSession
    private var model: MacViewerModel { front.model ?? front.placeholder }

    init(coordinator: WindowCoordinator) {
        self.coordinator = coordinator
        front = coordinator.front
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(model.localized("menu.open")) {
                if let url = MacFilePanel().chooseImageOrFolder() {
                    coordinator.openInFrontWindow(url)
                }
            }
            .keyboardShortcut("o", modifiers: .command)
            // Without a window they open one (C2).
            Button(model.localized("menu.newTab")) { coordinator.newTab() }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(!front.allowsTabCommands)
            Button(model.localized("menu.reopenTab")) { coordinator.reopenClosedTab() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(!front.allowsTabCommands || !front.hasClosedTabs)
            Group {
                Divider()
                if let reason = model.fileCommandBlockedReason { Text(reason) }
                Button(model.localized("menu.moveToTrash")) { Task { await model.perform(.trash) } }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(!model.canPerform(.trash))
                Button(model.localized("menu.undoTrash")) { Task { await model.perform(.undo) } }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!model.canPerform(.undo))
                Divider()
                Button(model.localized("menu.revealInFinder")) { Task { await model.perform(.reveal) } }
                    .disabled(!model.canPerform(.reveal))
                Button(model.localized("menu.copyFile")) { Task { await model.perform(.copyFile) } }
                    .disabled(!model.canPerform(.copyFile))
                Button(model.localized("menu.copyImage")) { Task { await model.perform(.copyImage) } }
                    .disabled(!model.canPerform(.copyImage))
                Divider()
                Button(model.localized("menu.rename")) { Task { await model.perform(.rename) } }
                    .disabled(!model.canPerform(.rename))
                if let reason = model.renameDisabledReason { Text(reason) }
                Button(model.localized("menu.moveToFolder")) { Task { await model.perform(.move) } }
                    .disabled(!model.canPerform(.move))
                Button(model.localized("menu.copyToFolder")) { Task { await model.perform(.copy) } }
                    .disabled(!model.canPerform(.copy))
            }
            .disabled(!front.hasWindow)
        }
        CommandMenu("Tags") {
            Group {
                ForEach(FinderColorTag.allCases, id: \.self) { color in
                    Button(model.localized("tag.\(color.rawValue)")) {
                        model.performTag(color)
                    }
                    .disabled(!model.canPerform(.tags))
                }
                Divider()
                Button(model.localized("menu.filterUntagged")) { model.toggleUntaggedFilter() }
                Button(model.localized("menu.clearTagFilter")) { model.clearTagFilter() }
                    .disabled(!model.tagFilter.isActive)
            }
            .disabled(!front.hasWindow)
        }
        CommandMenu("Navigation") {
            Group {
                Button(model.localized("menu.previous")) { Task { await model.navigateItem(.previous) } }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .disabled(!model.session.canNavigateSiblings || !ShortcutGate.allows(.previousItem, context: model.shortcutContext))
                Button(model.localized("menu.next")) { Task { await model.navigateItem(.next) } }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .disabled(!model.session.canNavigateSiblings || !ShortcutGate.allows(.nextItem, context: model.shortcutContext))
                Divider()
                Button(model.localized("menu.filter")) { model.toggleFilterBar() }
                    .keyboardShortcut("f", modifiers: .command)
                    .disabled(!model.isFilterBarVisible && !ShortcutGate.allows(.openFilter, context: model.shortcutContext))
                Button(model.localized("menu.back")) { Task { await model.navigateBack() } }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(!model.gallery.history.canGoBack || !ShortcutGate.allows(.historyBack, context: model.shortcutContext))
                Button(model.localized("menu.forward")) { Task { await model.navigateForward() } }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(!model.gallery.history.canGoForward || !ShortcutGate.allows(.historyForward, context: model.shortcutContext))
                Button(model.localized("menu.goUp")) { Task { await model.goUp() } }
                    .keyboardShortcut(.upArrow, modifiers: .command)
                    .disabled(ShortcutGate.decide(.goUp, context: model.shortcutContext) == .deny)
                Divider()
                Button(model.localized("menu.slideshow")) { model.toggleSpaceAction() }
                    .keyboardShortcut(" ", modifiers: [])
                    .disabled((!model.session.canNavigateSiblings && model.session.currentEntry?.mediaKind != .video) || model.isTrashConfirmationPresented)
                Divider()
                Button(model.localized("menu.sidebar")) { model.toggleSidebar() }
                    .keyboardShortcut("l", modifiers: .command)
                    .disabled(model.isTrashConfirmationPresented)
                Button(model.localized("menu.infoHUD")) { model.toggleInfoHUD() }
                    .keyboardShortcut("i", modifiers: .command)
                    .disabled(model.isTrashConfirmationPresented)
            }
            .disabled(!front.hasWindow)
        }
        CommandMenu("View") {
            Group {
                Button(model.localized("menu.zoomIn")) { model.zoomBy(factor: 1.25) }
                    .keyboardShortcut("+", modifiers: .command)
                Button(model.localized("menu.zoomOut")) { model.zoomBy(factor: 0.8) }
                    .keyboardShortcut("-", modifiers: .command)
                Button(model.localized("menu.fitToWindow")) { model.fitToWindow() }
                    .keyboardShortcut("0", modifiers: .command)
                Button(model.localized("menu.actualSize")) { model.actualSize() }
                    .keyboardShortcut("1", modifiers: .command)
                Divider()
                Button(model.localized("menu.rotateCW")) { model.rotateClockwise() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(model.isTrashConfirmationPresented)
                Button(model.localized("menu.rotateCCW")) { model.rotateCounterClockwise() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(model.isTrashConfirmationPresented)
                Divider()
                Toggle(model.localized("menu.rotationLock"), isOn: Binding(
                    get: { model.settings.rotationLockEnabled },
                    set: { _ in model.toggleRotationLock() }
                ))
                .keyboardShortcut("r", modifiers: [.option, .command])
                .disabled(model.shortcutContext.hasBlockingFocus)
                Toggle(model.localized("menu.zoomLock"), isOn: Binding(
                    get: { model.settings.zoomLockEnabled },
                    set: { _ in model.toggleZoomLock() }
                ))
                .keyboardShortcut("z", modifiers: [.option, .command])
                .disabled(model.shortcutContext.hasBlockingFocus)
                Divider()
                Button(model.localized("menu.fullscreen")) { model.toggleFullscreen() }
                    .keyboardShortcut("f", modifiers: [.control, .command])
                Toggle(model.localized("menu.alwaysOnTop"), isOn: Binding(get: { front.isAlwaysOnTop }, set: { _ in coordinator.toggleAlwaysOnTop() }))
                Button(model.localized("menu.thumbnailStrip")) { model.cycleThumbnailStripMode() }
                    .keyboardShortcut("t", modifiers: [.option, .command])
                    .disabled(model.isTrashConfirmationPresented || model.isArchivePasswordPresented)
                Button(model.localized("menu.hdrDisplay")) { model.toggleHDRDisplay() }
                    .disabled(model.isTrashConfirmationPresented || model.isArchivePasswordPresented)
                Divider()
                Button(model.localized("menu.browserMode")) { model.toggleBrowserMode() }
                    .keyboardShortcut("g", modifiers: .command)
                    .disabled(model.isTrashConfirmationPresented || model.isArchivePasswordPresented)
                Button(model.localized("menu.prevFolder")) { Task { await model.jumpContainer(.previous) } }
                    .keyboardShortcut(.leftArrow, modifiers: .option)
                    .disabled(ShortcutGate.decide(.containerJumpPrevious, context: model.shortcutContext) == .deny)
                Button(model.localized("menu.nextFolder")) { Task { await model.jumpContainer(.next) } }
                    .keyboardShortcut(.rightArrow, modifiers: .option)
                    .disabled(ShortcutGate.decide(.containerJumpNext, context: model.shortcutContext) == .deny)
            }
            .disabled(!front.hasWindow)
        }
    }
}
