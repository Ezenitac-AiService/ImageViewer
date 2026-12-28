import AppKit
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("Toolbar in fullscreen beside the menu bar (019 T197)", .serialized)
@MainActor
struct FullscreenTopChromeTests {
    /// Measured on a MacBook Pro 14 (M5) with a real pointer: the window lies below the notch, the menu bar beside it.
    private static let notched = CGRect(x: 0, y: 0, width: 1512, height: 982)

    @Test("The pointer counts as at the top in the hover zone and above the content, also when it jumps over the zone", arguments: [
        (936, false), (937, true), (949, true), (950, true), (982, true),
    ] as [(CGFloat, Bool)])
    func pointerWithNotch(y: CGFloat, isAtTop: Bool) {
        let content = CGRect(x: 0, y: 0, width: 1512, height: 949)
        let bar = CGRect(x: 0, y: 949, width: 1512, height: 32)
        #expect(FullscreenTopChrome(pointer: CGPoint(x: 439, y: y), content: content, screen: Self.notched, titleBar: bar) == .init(isPointerAtTop: isAtTop, covered: 0))
    }

    @Test("The title bar covers what it reaches into the content: moving, down, with tabs, and without a notch", arguments: [
        (CGRect(x: 0, y: 0, width: 1512, height: 949), CGRect(x: 0, y: 934, width: 1512, height: 32), 15),
        (CGRect(x: 0, y: 0, width: 1512, height: 949), CGRect(x: 0, y: 917, width: 1512, height: 32), 32),
        (CGRect(x: 0, y: 0, width: 1512, height: 913), CGRect(x: 0, y: 881, width: 1512, height: 68), 32),
        (CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 0, y: 926, width: 1512, height: 32), 56),
    ] as [(CGRect, CGRect, CGFloat)])
    func covered(content: CGRect, titleBar: CGRect, covered: CGFloat) {
        let chrome = FullscreenTopChrome(pointer: CGPoint(x: 400, y: 800), content: content, screen: Self.notched, titleBar: titleBar)
        #expect(chrome == .init(isPointerAtTop: false, covered: covered))
    }

    @Test("A pointer on another display is not at the top")
    func otherDisplay() {
        let content = CGRect(x: 0, y: 0, width: 1512, height: 949)
        for pointer in [CGPoint(x: 700, y: 1_200), CGPoint(x: 1_700, y: 960), CGPoint(x: -5, y: 960)] {
            #expect(!FullscreenTopChrome(pointer: pointer, content: content, screen: Self.notched, titleBar: nil).isPointerAtTop)
        }
    }

    @Test("The title bar of a window is found, with and without tabs, and covers nothing outside fullscreen")
    func titleBarOfWindow() throws {
        let windows = [OffscreenWindow(), OffscreenWindow()]
        defer { for window in windows { window.close() } }
        for window in windows { window.isReleasedWhenClosed = false; window.tabbingIdentifier = ViewerWindowController.tabbingIdentifier }
        for tabs in [false, true] {
            if tabs { windows[0].addTabbedWindow(windows[1], ordered: .above) }
            let window = windows[0]
            let bar = try #require(FullscreenTopChrome.titleBar(of: window))
            #expect(bar.width == window.frame.width && bar.maxY == window.frame.maxY && bar.minY == window.convertToScreen(window.contentLayoutRect).maxY, "\(bar)")
        }
    }

    // MARK: The toolbar follows

    /// What the window reports, changed by a test while the model goes on reading it.
    @MainActor private final class Report {
        var now: FullscreenTopChrome?
        init(_ now: FullscreenTopChrome?) { self.now = now }
    }

    private func inFullscreen(_ body: @MainActor (MacViewerModel, SessionFixture) async throws -> Void) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = MacViewerModel(context: f.context)
        await model.openFolderAndWait(url: f.a, persistBookmark: false)
        await model.decodeTask?.value
        model.isFullscreen = true
        try await body(model, f)
    }

    @Test("The toolbar stays while the pointer goes to the menu bar and back, moves with the title bar, and goes with it")
    func follows() async throws {
        try await inFullscreen { model, _ in
            let report = Report(.init(isPointerAtTop: true))
            model.readTopChrome = { report.now }
            model.isTopHovering = true
            model.followTopChrome()
            #expect(model.shouldShowTopChrome)

            model.isTopHovering = false  // the pointer is in the menu bar, outside the window
            #expect(model.shouldShowTopChrome)
            report.now?.covered = 32
            #expect(await waitUntil { model.topChrome.covered == 32 })

            report.now?.isPointerAtTop = false  // over the title bar, on the way back to the toolbar
            #expect(await waitUntil { !model.topChrome.isPointerAtTop })
            #expect(model.shouldShowTopChrome)

            report.now?.covered = 0
            #expect(await waitUntil { !model.shouldShowTopChrome })
            #expect(await waitUntil { model.topChromeTask == nil }, "it goes on looking")
        }
    }

    @Test("A pointer that jumps into the menu bar shows the toolbar without touching the top of the window")
    func jump() async throws {
        try await inFullscreen { model, _ in
            model.readTopChrome = { .init(isPointerAtTop: false) }
            model.followTopChrome()
            #expect(!model.shouldShowTopChrome && model.topChromeTask == nil)
            model.readTopChrome = { .init(isPointerAtTop: true) }
            model.followTopChrome()
            #expect(model.shouldShowTopChrome)
            model.isFullscreen = false
            #expect(model.topChrome == .init())
        }
    }

    @Test("A window, a hidden tab, and a window on another Space follow nothing")
    func notInFront() async throws {
        try await inFullscreen { model, _ in
            let report = Report(.init(isPointerAtTop: true, covered: 32))
            model.readTopChrome = { report.now }
            model.followTopChrome()
            #expect(model.topChrome.covered == 32)
            report.now = nil
            #expect(await waitUntil { !model.shouldShowTopChrome && model.topChromeTask == nil })
            report.now = .init(isPointerAtTop: true, covered: 32)
            model.isTabHidden = true
            model.followTopChrome()
            #expect(!model.shouldShowTopChrome)
            model.isTabHidden = false
            model.isFullscreen = false
            model.followTopChrome()
            #expect(model.topChrome == .init())
        }
    }

    @Test("Under the title bar the toolbar moves down by as much, over the picture, which keeps its place")
    func layout() async throws {
        try await inFullscreen { model, _ in
            model.readTopChrome = { model.topChrome }
            model.topChrome = .init(isPointerAtTop: true, covered: 0)
            let size = CGSize(width: 1_280, height: 700)
            let hosted = Hosted(MainViewerView(model: model), size: size)
            defer { hosted.window.close() }
            try await AccessibilityTree.enabled {
                let name = model.localized("toolbar.sidebar")
                @MainActor func sidebarButton() async throws -> CGRect {
                    await hosted.layout()
                    let button = AccessibilityTree.elements(in: hosted.host).first { $0.label == name }
                    return try #require(button?.frame)
                }
                /// Where the picture begins to get the clicks, from the top.
                @MainActor func pictureTop() -> CGFloat? {
                    stride(from: 1, to: size.height, by: 1).first { y in
                        let point = CGPoint(x: size.width / 2, y: hosted.host.isFlipped ? y : size.height - y)
                        let hit = hosted.host.hitTest(hosted.host.convert(point, to: hosted.host.superview))
                        return sequence(first: hit, next: { $0?.superview }).prefix { $0 != nil }.contains { $0 is CanvasHostNSView }
                    }
                }
                let before = try await sidebarButton()
                let pictureBefore = try #require(pictureTop())
                let canvas = model.canvasViewportSize
                try #require(before.height > 0 && canvas.height > 0)
                model.topChrome.covered = 32
                let after = try await sidebarButton()
                #expect(abs((before.minY - after.minY) - 32) < 1, "\(before) \(after)")
                #expect(model.canvasViewportSize == canvas)
                #expect(try #require(pictureTop()) == pictureBefore + 32, "the part over the picture takes the clicks, not the picture")
            }
        }
    }

    @Test("The toolbar comes over the picture, which keeps its size; the thumbnails make room as before", arguments: [BrowserViewMode.singleImage, .browser])
    func pictureKeepsItsSize(mode: BrowserViewMode) async throws {
        try await inFullscreen { model, _ in
            model.viewMode = mode
            model.readTopChrome = { model.topChrome }
            let hosted = Hosted(MainViewerView(model: model), size: CGSize(width: 1_280, height: 700))
            defer { hosted.window.close() }
            await hosted.layout()
            let hidden = model.canvasViewportSize
            try #require(hidden.height > 0 && !model.shouldShowTopChrome)
            model.topChrome.isPointerAtTop = true
            await hosted.layout()
            let shown = model.canvasViewportSize
            #expect(mode == .singleImage ? shown == hidden : shown.height <= hidden.height - UnifiedToolbarView.height, "\(hidden) \(shown)")
        }
    }

    @Test("The lock indicator, with the Info HUD below it, goes below the toolbar, also when the title bar is down, and back up again")
    func statusStaysReadable() async throws {
        try await inFullscreen { model, _ in
            model.toggleZoomLock()
            model.readTopChrome = { model.topChrome }
            let hosted = Hosted(MainViewerView(model: model), size: CGSize(width: 1_280, height: 700))
            defer { hosted.window.close() }
            try await AccessibilityTree.enabled {
                let (lock, button) = (try #require(model.viewLockIndicatorText), model.localized("toolbar.sidebar"))
                /// The top of the indicator and the bottom of the toolbar button, on the screen, where up is more.
                @MainActor func edges() async throws -> (status: CGFloat, button: CGFloat?) {
                    await hosted.layout()
                    let elements = AccessibilityTree.elements(in: hosted.host)
                    let status = elements.first { $0.label == lock }?.frame
                    return (try #require(status).maxY, elements.first { $0.label == button }?.frame?.minY)
                }
                let alone = try await edges()
                #expect(alone.button == nil)
                for covered in [0, 32] as [CGFloat] {
                    model.topChrome = .init(isPointerAtTop: true, covered: covered)
                    let shown = try await edges()
                    #expect(shown.status < (try #require(shown.button)), "\(covered): \(shown)")
                }
                model.topChrome = .init()
                #expect(try await edges().status == alone.status)
            }
        }
    }
    @Test("Nothing of the picture shows through the bars over it: a message and the banner of a single file", arguments: [NSAppearance.Name.aqua, .darkAqua], [true, false])
    func barsAreOpaque(appearance: NSAppearance.Name, isMessage: Bool) async throws {
        try await inFullscreen { model, f in
            if isMessage {
                model.diagnostic = .verbatim(String(repeating: "The file could not be moved to the Trash. ", count: 40))
            } else {
                model.openSingleFile(url: f.a.appendingPathComponent(SessionFixture.names[0]))
                await model.decodeTask?.value
                guard case .singleFile = model.session.accessMode else { Issue.record("no single file"); return }
            }
            model.isTabHidden = true  // draws nothing in place of the picture, so that the backdrop stands for it
            model.topChrome.isPointerAtTop = true
            /// The bars below the toolbar, each of which is at least `28 pt` high.
            @MainActor func bars(over backdrop: Color) async throws -> [Double] {
                let hosted = Hosted(MainViewerView(model: model).background(backdrop), size: CGSize(width: 900, height: 600))
                defer { hosted.window.close() }
                hosted.window.appearance = NSAppearance(named: appearance)
                await hosted.layout()
                let picture = try Rendered(hosted.host)
                let row = picture.columns * picture.scale
                return Array(picture.values[(Int(UnifiedToolbarView.height) + 2) * row..<(Int(UnifiedToolbarView.height) + 28) * row])
            }
            let (white, black) = (try await bars(over: .white), try await bars(over: .black))
            let difference = zip(white, black).map { abs($0 - $1) }.max() ?? 1
            #expect(difference < 0.01, "\(difference)")
        }
    }

    @Test("A moved pointer is followed in the front session, any other event is not; so is one that comes into the hover zone")
    func startsWithPointer() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let model = f.coordinator.openWindow()
        model.isFullscreen = true
        model.readTopChrome = { .init(isPointerAtTop: true) }
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        }
        f.delegate.followPointer(try event(.leftMouseDown))
        #expect(!model.shouldShowTopChrome)
        f.delegate.followPointer(try event(.mouseMoved))
        #expect(model.topChrome.isPointerAtTop && model.topChromeTask != nil)

        model.isFullscreen = false
        #expect(await waitUntil { model.topChromeTask == nil })
        model.readTopChrome = { .init() }
        model.isFullscreen = true
        model.readTopChrome = { .init(isPointerAtTop: true) }
        model.isTopHovering = true
        #expect(model.topChrome.isPointerAtTop && model.topChromeTask != nil)
        model.isFullscreen = false
    }

    @Test("A tab chosen under the title bar has its toolbar at once, also a new one, which gets into fullscreen later")
    func chosenTab() async throws {
        let f = try WindowFixture()
        defer { f.cleanUp() }
        let model = f.coordinator.openWindow()
        model.isFullscreen = true
        model.readTopChrome = { .init(covered: 32) }
        model.hideTab()
        #expect(!model.shouldShowTopChrome)
        f.coordinator.updateVisibility()
        #expect(!model.isTabHidden && model.topChrome.covered == 32 && model.shouldShowTopChrome)

        model.isFullscreen = false
        #expect(await waitUntil { model.topChromeTask == nil })
        model.isFullscreen = true
        #expect(model.topChrome.covered == 32 && model.shouldShowTopChrome)
        model.isFullscreen = false
    }
}
