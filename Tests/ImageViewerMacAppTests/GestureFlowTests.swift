import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("018 Gestures, W/S, and edge click flow (T032)", .serialized)
@MainActor
struct GestureFlowTests {
    private func setUp() async throws -> (GalleryFixtureBuilder.SiblingTree, MacViewerModel) {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        let model = GalleryTestModel.make(settingsDir: tree.root)
        model.openFolder(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        await model.openContainer(try #require(ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent)), origin: .user)
        model.viewMode = .singleImage
        return (tree, model)
    }

    @Test("W and S run the same actions as ⌘↑ and ⌘[ through the gate")
    func keyTwins() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        await model.runInputCommand(.goUpKey)
        #expect(model.currentContainer == ContainerLocation.folder(tree.parent, authorizedRoot: tree.parent))
        await model.runInputCommand(.historyBackKey)
        #expect(model.currentContainer == ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent))
        // At the authorized root, W does nothing and posts no notice (contract C3).
        await model.runInputCommand(.goUpKey)
        model.gallery.notice = nil
        await model.runInputCommand(.goUpKey)
        #expect(model.currentContainer == ContainerLocation.folder(tree.parent, authorizedRoot: tree.parent))
        #expect(model.gallery.notice == nil)
    }

    @Test("Gesture and key commands are suppressed by text focus and overlays")
    func suppressed() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let before = model.currentContainer
        model.isTextInputFocused = true
        await model.runInputCommand(.goUpKey)
        await model.runInputCommand(.containerJumpNext)
        #expect(model.currentContainer == before)
        model.isTextInputFocused = false
        model.isRenamePresented = true
        await model.runInputCommand(.goUp)
        #expect(model.currentContainer == before)
        #expect(GalleryKeyMap.keyCommand(for: "W") == .goUpKey)
        #expect(GalleryKeyMap.keyCommand(for: "s") == .historyBackKey)
        #expect(GalleryKeyMap.keyCommand(for: "x") == nil)
    }

    @Test("Gestures disarm the 017 boundary hint; an edge click keeps it armed and confirms")
    func boundaryArming() async throws {
        let (tree, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        // The hint waits 2 s for the second press, which a busy machine can miss with the real clock.
        model.gallery.arbiter = BoundaryAdvanceArbiter(clock: ManualClock())
        model.selectEntry(at: model.session.entries.count - 1)
        await model.navigateItem(.next)
        #expect(model.gallery.arbiter.isArmed)
        await model.runInputCommand(.historyBackKey)  // a gesture/key twin is non-boundary input
        #expect(!model.gallery.arbiter.isArmed)

        await model.openContainer(try #require(ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent)), origin: .user)
        model.selectEntry(at: model.session.entries.count - 1)
        await model.navigateItem(.next)
        #expect(model.gallery.arbiter.isArmed)
        await model.runEdgeClick(.next)  // the confirming second press
        #expect(model.currentContainer != ContainerLocation.folder(tree.folderA, authorizedRoot: tree.parent))
    }

    private func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )!
    }

    @Test("Gestures work on a video; clean right clicks and everything else stay with the player (T104)")
    func videoGestures() {
        let view = VideoCanvasNSView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let player = RightClickRecorder(frame: view.bounds)
        view.addSubview(player)
        var commands: [GalleryCommand] = []
        var hints: [DragDirection?] = []
        view.onGestureCommand = { commands.append($0) }
        view.onGestureHint = { hints.append($0) }

        // Off (default): the view never takes a right click.
        #expect(!view.takesRightClick)
        view.mouseOptions = CanvasMouseOptions(rightDragGesturesEnabled: true)
        #expect(view.takesRightClick)
        view.isPointerInputSuppressed = true
        #expect(!view.takesRightClick)
        view.isPointerInputSuppressed = false

        view.rightMouseDown(with: event(.rightMouseDown, 200, 150))
        view.rightMouseDragged(with: event(.rightMouseDragged, 140, 150))
        #expect(hints == [.left])
        view.rightMouseUp(with: event(.rightMouseUp, 140, 150))
        #expect(commands == [.containerJumpPrevious])
        #expect(hints.last == .some(nil))
        #expect(player.rightDowns == 0)

        // Dragged out and back: nothing runs and no menu opens.
        view.rightMouseDown(with: event(.rightMouseDown, 200, 150))
        view.rightMouseDragged(with: event(.rightMouseDragged, 200, 210))
        view.rightMouseDragged(with: event(.rightMouseDragged, 200, 155))
        view.rightMouseUp(with: event(.rightMouseUp, 200, 155))
        #expect(commands.count == 1)
        #expect(player.rightDowns == 0)

        // A clean right click reaches the player.
        view.rightMouseDown(with: event(.rightMouseDown, 200, 150))
        view.rightMouseUp(with: event(.rightMouseUp, 201, 150))
        #expect(player.rightDowns == 1)
        #expect(commands.count == 1)
    }

    @Test("A clean right click that the player does not handle goes up the responder chain once (T104)")
    func videoRightClickBubbles() {
        let parent = RightClickRecorder(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let view = VideoCanvasNSView(frame: parent.bounds)
        parent.addSubview(view)
        view.addSubview(NSView(frame: view.bounds))  // like the player: passes the event to its superview
        view.mouseOptions = CanvasMouseOptions(rightDragGesturesEnabled: true)
        for _ in 0..<2 {
            view.rightMouseDown(with: event(.rightMouseDown, 200, 150))
            view.rightMouseUp(with: event(.rightMouseUp, 200, 150))
        }
        #expect(parent.rightDowns == 2)
    }

    @Test("With gestures on, a committed or cancelled right drag opens no context menu; a clean right click does (SC-006)")
    func contextMenuSuppression() {
        let canvas = CanvasHostNSView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        canvas.mouseOptions = CanvasMouseOptions(rightDragGesturesEnabled: true)
        var commands: [GalleryCommand] = []
        var hints: [DragDirection?] = []
        var presented = 0
        canvas.onGestureCommand = { commands.append($0) }
        canvas.onGestureHint = { hints.append($0) }
        canvas.contextMenuProvider = { NSMenu() }
        canvas.presentContextMenu = { _, _, _ in presented += 1 }

        // Committed drag to the right.
        canvas.rightMouseDown(with: event(.rightMouseDown, 200, 150))
        canvas.rightMouseDragged(with: event(.rightMouseDragged, 260, 150))
        canvas.rightMouseUp(with: event(.rightMouseUp, 260, 150))
        #expect(commands == [.containerJumpNext])
        #expect(hints.contains(.some(.right)))
        #expect(presented == 0)

        // Cancelled drag: out past the threshold, then back under it.
        canvas.rightMouseDown(with: event(.rightMouseDown, 200, 150))
        canvas.rightMouseDragged(with: event(.rightMouseDragged, 200, 210))
        canvas.rightMouseDragged(with: event(.rightMouseDragged, 200, 160))
        canvas.rightMouseUp(with: event(.rightMouseUp, 200, 160))
        #expect(commands == [.containerJumpNext])
        #expect(presented == 0)
        #expect(hints.last == .some(nil))

        // Clean right click: the context menu still opens.
        canvas.rightMouseDown(with: event(.rightMouseDown, 200, 150))
        canvas.rightMouseUp(with: event(.rightMouseUp, 201, 150))
        #expect(presented == 1)
        #expect(canvas.contextMenuOpenCount == 1)

        // Gestures off: a right drag never dispatches a command.
        canvas.mouseOptions = CanvasMouseOptions(rightDragGesturesEnabled: false)
        canvas.rightMouseDown(with: event(.rightMouseDown, 200, 150))
        canvas.rightMouseDragged(with: event(.rightMouseDragged, 300, 150))
        canvas.rightMouseUp(with: event(.rightMouseUp, 300, 150))
        #expect(commands == [.containerJumpNext])
    }
}

/// Stands in for the player's own controls.
private final class RightClickRecorder: NSView {
    var rightDowns = 0
    override func rightMouseDown(with event: NSEvent) { rightDowns += 1 }
}
