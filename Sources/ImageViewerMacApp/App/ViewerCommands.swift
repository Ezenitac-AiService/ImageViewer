import AppKit
import ImageViewerCore
import SwiftUI

/// The menu bar of the viewer. It acts on the front window and describes it (`019` FR-002); without
/// a window only "Open…" and the system's own items work.
struct ViewerCommands: Commands {
    private let coordinator: WindowCoordinator
    @ObservedObject private var front: FrontSession
    @ObservedObject private var hub: AppSettingsHub
    private var model: MacViewerModel { front.model ?? front.placeholder }

    init(coordinator: WindowCoordinator) {
        self.coordinator = coordinator
        front = coordinator.front
        hub = coordinator.context.settings
    }

    /// Not from `model`: without a window it is a placeholder with settings of its own.
    func text(_ key: String) -> String { hub.text(key) }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(text("menu.open")) {
                if let url = MacFilePanel().chooseImageOrFolder() {
                    coordinator.openInFrontWindow(url)
                }
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(front.hasWindow && model.hasOpenPrompt)
            // Without a window they open one (C2).
            Button(text("menu.newTab")) { coordinator.newTab() }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(!front.allowsTabCommands)
            Button(text("menu.reopenTab")) { coordinator.reopenClosedTab() }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(!front.allowsTabCommands || !front.hasClosedTabs)
            Group {
                Divider()
                if let reason = model.fileCommandBlockedReason { Text(reason) }
                Button(text("menu.moveToTrash")) { Task { await model.perform(.trash) } }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(!model.canPerform(.trash))
                Button(text("menu.undoTrash")) { Task { await model.perform(.undo) } }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!model.canPerform(.undo))
                Divider()
                Button(text("menu.revealInFinder")) { Task { await model.perform(.reveal) } }
                    .disabled(!model.canPerform(.reveal))
                Button(text("menu.copyFile")) { Task { await model.perform(.copyFile) } }
                    .disabled(!model.canPerform(.copyFile))
                Button(text("menu.copyImage")) { Task { await model.perform(.copyImage) } }
                    .disabled(!model.canPerform(.copyImage))
                Divider()
                Button(text("menu.rename")) { Task { await model.perform(.rename) } }
                    .disabled(!model.canPerform(.rename))
                if let reason = model.renameDisabledReason { Text(reason) }
                Button(text("menu.moveToFolder")) { Task { await model.perform(.move) } }
                    .disabled(!model.canPerform(.move))
                Button(text("menu.copyToFolder")) { Task { await model.perform(.copy) } }
                    .disabled(!model.canPerform(.copy))
            }
            .disabled(!front.hasWindow)
        }
        CommandMenu(text("selection.menu.tags")) {
            Group {
                ForEach(FinderColorTag.allCases, id: \.self) { color in
                    Button(text("tag.\(color.rawValue)")) {
                        model.performTag(color)
                    }
                    .disabled(!model.canPerform(.tags))
                }
                Divider()
                Button(text("menu.filterUntagged")) { model.toggleUntaggedFilter() }
                    .disabled(!model.allows(.filterUntagged))
                Button(text("menu.clearTagFilter")) { model.clearTagFilter() }
                    .disabled(!model.allows(.clearTagFilter))
            }
            .disabled(!front.hasWindow)
        }
        CommandMenu(text("menu.title.navigation")) {
            Group {
                Button(text("menu.previous")) { Task { await model.navigateHorizontal(.left) } }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .disabled(!model.session.canNavigateSiblings || !ShortcutGate.allows(.previousItem, context: model.shortcutContext))
                Button(text("menu.next")) { Task { await model.navigateHorizontal(.right) } }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .disabled(!model.session.canNavigateSiblings || !ShortcutGate.allows(.nextItem, context: model.shortcutContext))
                Button(text("menu.spread.shiftPairing")) { model.shiftPagePairing() }
                    .keyboardShortcut("p", modifiers: [.option, .command])
                    .disabled(!model.session.canNavigateSiblings || model.shortcutContext.hasBlockingFocus)
                Divider()
                Button(text("menu.filter")) { model.toggleFilterBar() }
                    .keyboardShortcut("f", modifiers: .command)
                    .disabled(!model.allows(.filter))
                Button(text("menu.back")) { Task { await model.navigateBack() } }
                    .keyboardShortcut("[", modifiers: .command)
                    .disabled(!model.gallery.history.canGoBack || !ShortcutGate.allows(.historyBack, context: model.shortcutContext))
                Button(text("menu.forward")) { Task { await model.navigateForward() } }
                    .keyboardShortcut("]", modifiers: .command)
                    .disabled(!model.gallery.history.canGoForward || !ShortcutGate.allows(.historyForward, context: model.shortcutContext))
                Button(text("menu.goUp")) { Task { await model.goUp() } }
                    .keyboardShortcut(.upArrow, modifiers: .command)
                    .disabled(ShortcutGate.decide(.goUp, context: model.shortcutContext) == .deny)
                Divider()
                Button(text("menu.slideshow")) { model.toggleSpaceAction() }
                    .keyboardShortcut(" ", modifiers: [])
                    .disabled(!model.allows(.slideshow))
                Button(text("menu.webm.seekBackward")) { model.seekActiveWebM(deltaSeconds: -5.0) }
                    .keyboardShortcut(.leftArrow, modifiers: .shift)
                    .disabled(!model.isCurrentEntryWebM || !ShortcutGate.allows(.webmSeekBackward, context: model.shortcutContext))
                Button(text("menu.webm.seekForward")) { model.seekActiveWebM(deltaSeconds: 5.0) }
                    .keyboardShortcut(.rightArrow, modifiers: .shift)
                    .disabled(!model.isCurrentEntryWebM || !ShortcutGate.allows(.webmSeekForward, context: model.shortcutContext))
                Divider()
                Button(text("menu.sidebar")) { model.toggleSidebar() }
                    .keyboardShortcut("l", modifiers: .command)
                    .disabled(!model.allows(.sidebar))
                Button(text("menu.infoHUD")) { model.toggleInfoHUD() }
                    .keyboardShortcut("i", modifiers: .command)
                    .disabled(!model.allows(.infoHUD))
            }
            .disabled(!front.hasWindow)
        }
        // In the View menu that macOS always adds.
        CommandGroup(before: .toolbar) {
            Group {
                Button(text("menu.zoomIn")) { model.zoomBy(factor: 1.25) }
                    .keyboardShortcut("+", modifiers: .command)
                    .disabled(!model.allows(.zoomIn))
                Button(text("menu.zoomOut")) { model.zoomBy(factor: 0.8) }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(!model.allows(.zoomOut))
                Button(text("menu.fitToWindow")) { model.fitToWindow() }
                    .keyboardShortcut("0", modifiers: .command)
                    .disabled(!model.allows(.fitToWindow))
                Button(text("menu.actualSize")) { model.actualSize() }
                    .keyboardShortcut("1", modifiers: .command)
                    .disabled(!model.allows(.actualSize))
                Divider()
                Button(text("menu.rotateCW")) { model.rotateClockwise() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!model.allows(.rotateClockwise))
                Button(text("menu.rotateCCW")) { model.rotateCounterClockwise() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(!model.allows(.rotateCounterClockwise))
                Divider()
                Toggle(text("menu.rotationLock"), isOn: Binding(
                    get: { model.settings.rotationLockEnabled },
                    set: { _ in model.toggleRotationLock() }
                ))
                .keyboardShortcut("r", modifiers: [.option, .command])
                .disabled(model.shortcutContext.hasBlockingFocus)
                Toggle(text("menu.zoomLock"), isOn: Binding(
                    get: { model.settings.zoomLockEnabled },
                    set: { _ in model.toggleZoomLock() }
                ))
                .keyboardShortcut("z", modifiers: [.option, .command])
                .disabled(model.shortcutContext.hasBlockingFocus)
                Divider()
                Button(text("menu.recognizeText")) { model.recognizeText() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(!model.canRecognize)
                Button(text("menu.readQRCode")) { model.readQRCodes() }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
                    .disabled(!model.canRecognize)
                Divider()
                Button(text("menu.fullscreen")) { model.toggleFullscreen() }
                    .keyboardShortcut("f", modifiers: [.control, .command])
                Toggle(text("menu.alwaysOnTop"), isOn: Binding(get: { front.isAlwaysOnTop }, set: { _ in coordinator.toggleAlwaysOnTop() }))
                Button(text("menu.thumbnailStrip")) { model.cycleThumbnailStripMode() }
                    .keyboardShortcut("t", modifiers: [.option, .command])
                    .disabled(!model.allows(.thumbnailStrip))
                Button(text("menu.hdrDisplay")) { model.toggleHDRDisplay() }
                    .disabled(!model.allows(.hdrDisplay))
                Menu(text("menu.spread.title")) {
                    Picker(text("settings.020.layoutMode"), selection: Binding(
                        get: { model.viewOptions.pageLayoutMode },
                        set: { model.setPageLayoutMode($0) }
                    )) {
                        ForEach(PageLayoutMode.allCases, id: \.self) { mode in
                            Text(text("menu.spread.mode.\(mode.rawValue)")).tag(mode)
                        }
                    }
                    Divider()
                    Picker(text("settings.020.readingDirection"), selection: Binding(
                        get: { model.viewOptions.readingDirection },
                        set: { model.setReadingDirection($0) }
                    )) {
                        ForEach(ReadingDirection.allCases, id: \.self) { direction in
                            Text(text("menu.spread.direction.\(direction.rawValue)")).tag(direction)
                        }
                    }
                    Divider()
                    Picker(text("settings.020.pairingOffset"), selection: Binding(
                        get: { model.viewOptions.spreadPairingOffset },
                        set: { model.setSpreadPairingOffset($0) }
                    )) {
                        ForEach(SpreadPairingOffset.allCases, id: \.self) { offset in
                            Text(text("menu.spread.offset.\(offset.rawValue)")).tag(offset)
                        }
                    }
                    Divider()
                    Button(text("menu.spread.shiftPairing")) { model.shiftPagePairing() }
                }
                .disabled(model.shortcutContext.hasBlockingFocus)
                Divider()
                Button(text("menu.browserMode")) { model.toggleBrowserMode() }
                    .keyboardShortcut("g", modifiers: .command)
                    .disabled(!model.allows(.browserMode))
                Button(text("menu.prevFolder")) { Task { await model.jumpContainer(.previous) } }
                    .keyboardShortcut(.leftArrow, modifiers: .option)
                    .disabled(ShortcutGate.decide(.containerJumpPrevious, context: model.shortcutContext) == .deny)
                Button(text("menu.nextFolder")) { Task { await model.jumpContainer(.next) } }
                    .keyboardShortcut(.rightArrow, modifiers: .option)
                    .disabled(ShortcutGate.decide(.containerJumpNext, context: model.shortcutContext) == .deny)
            }
            .disabled(!front.hasWindow)
        }
    }
}
