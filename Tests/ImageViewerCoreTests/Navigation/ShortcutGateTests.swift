import Foundation
import Testing
@testable import ImageViewerCore

@Suite("017 ShortcutGate (T008, contract C1)")
struct ShortcutGateTests {
    private func ctx(
        trash: Bool = false, password: Bool = false, rename: Bool = false, text: Bool = false,
        mode: GateAccessMode = .folder, view: GalleryViewMode = .single, atRoot: Bool = false, zoomed: Bool = false
    ) -> ShortcutContext {
        ShortcutContext(
            isTrashOverlay: trash, isPasswordOverlay: password, isRenameOverlay: rename,
            isTextInputFocused: text, accessMode: mode, viewMode: view,
            isAtAuthorizedRoot: atRoot, isZoomedBeyondFit: zoomed
        )
    }

    @Test("Every command is denied while any overlay or text input is active", arguments: GalleryCommand.allCases)
    func modalAndTextGuards(command: GalleryCommand) {
        for blocked in [ctx(trash: true), ctx(password: true), ctx(rename: true), ctx(text: true)] {
            #expect(ShortcutGate.decide(command, context: blocked) == .deny)
        }
    }

    @Test("Single-file mode returns needsFolderAccess for container jumps and Go Up (Q25)")
    func singleFileNeedsFolderAccess() {
        let single = ctx(mode: .singleFile)
        for command in [GalleryCommand.containerJumpNext, .containerJumpPrevious, .goUp] {
            #expect(ShortcutGate.decide(command, context: single) == .needsFolderAccess)
        }
        #expect(ShortcutGate.decide(.nextItem, context: single) == .allow)
    }

    @Test("Go Up is denied at the authorized root")
    func goUpAtRoot() {
        #expect(ShortcutGate.decide(.goUp, context: ctx(atRoot: true)) == .deny)
        #expect(ShortcutGate.decide(.goUp, context: ctx(mode: .archive, atRoot: false)) == .allow)
    }

    @Test("Row moves only in the browser; pans only in a zoomed single view (FR-012)")
    func arrowKeysByViewMode() {
        #expect(ShortcutGate.decide(.rowDown, context: ctx(view: .browser)) == .allow)
        #expect(ShortcutGate.decide(.rowDown, context: ctx(view: .single)) == .deny)
        #expect(ShortcutGate.decide(.panDown, context: ctx(view: .single, zoomed: true)) == .allow)
        #expect(ShortcutGate.decide(.panDown, context: ctx(view: .single, zoomed: false)) == .deny)
        #expect(ShortcutGate.decide(.panUp, context: ctx(view: .browser, zoomed: true)) == .deny)
    }

    @Test("Folder and archive contexts allow jumps, history and the filter")
    func normalContextsAllow() {
        for mode in [GateAccessMode.folder, .archive] {
            for command in [GalleryCommand.containerJumpNext, .historyBack, .historyForward, .openFilter, .toggleBrowser, .previousItem] {
                #expect(ShortcutGate.decide(command, context: ctx(mode: mode)) == .allow)
                #expect(ShortcutGate.allows(command, context: ctx(mode: mode)))
            }
        }
    }
}

@Suite("018 ShortcutGate additions (T017, contract C3)")
struct ShortcutGate018Tests {
    private func ctx(
        mode: GateAccessMode = .folder, view: GalleryViewMode = .single, atRoot: Bool = false
    ) -> ShortcutContext {
        ShortcutContext(accessMode: mode, viewMode: view, isAtAuthorizedRoot: atRoot)
    }

    @Test("W and S mirror the enable rules of Go Up and History Back")
    func keyTwinsMirrorCommands() {
        let contexts = [
            ctx(), ctx(atRoot: true), ctx(mode: .archive), ctx(mode: .singleFile), ctx(view: .browser),
            ctx(view: .browser, atRoot: true),
        ]
        for context in contexts {
            #expect(ShortcutGate.decide(.goUpKey, context: context) == ShortcutGate.decide(.goUp, context: context))
            #expect(ShortcutGate.decide(.historyBackKey, context: context) == ShortcutGate.decide(.historyBack, context: context))
        }
    }

    @Test("The New Folder prompt, batch progress, and text focus deny every command", arguments: GalleryCommand.allCases)
    func newOverlaysDeny(command: GalleryCommand) {
        var prompt = ctx()
        prompt.isNewFolderPromptOverlay = true
        var progress = ctx()
        progress.isBatchProgressOverlay = true
        var text = ctx()
        text.isTextInputFocused = true
        for blocked in [prompt, progress, text] {
            #expect(blocked.hasBlockingFocus)
            #expect(ShortcutGate.decide(command, context: blocked) == .deny)
        }
    }
}
