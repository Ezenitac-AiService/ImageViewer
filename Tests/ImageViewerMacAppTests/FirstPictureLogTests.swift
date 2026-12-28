import AppKit
import ImageViewerCore
import MetalKit
import OSLog
import Testing
@testable import ImageViewerMacApp

/// The launch check reads this entry from the log of the system, so it may stand there only after a picture was drawn (`019` T164).
@Suite("Entry after the first picture", .serialized)
@MainActor
struct FirstPictureLogTests {
    @Test("Only a drawn picture is reported, not an empty canvas", .enabled(if: MTLCreateSystemDefaultDevice() != nil))
    func reportsOnlyAPicture() async throws {
        let host = CanvasHostNSView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        guard host.isUsingMetal else { return }
        let metalView = try #require(host.subviews.compactMap { $0 as? MTKView }.first)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        let drawn = OSAllocatedUnfairLock(initialState: 0)
        let renderer = try #require(metalView.delegate as? MetalImageRenderer)
        renderer.pictureWasDrawn = { drawn.withLock { $0 += 1 } }

        try await show(nil, in: host, metalView)
        #expect(drawn.withLock { $0 } == 0)
        try await show(try picture(), in: host, metalView)
        #expect(drawn.withLock { $0 } > 0)
    }

    @Test("A canvas reports to the log only in a window that macOS asked for", .enabled(if: MTLCreateSystemDefaultDevice() != nil))
    func onlyWhenAsked() throws {
        let host = CanvasHostNSView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        guard host.isUsingMetal else { return }
        let metalView = try #require(host.subviews.compactMap { $0 as? MTKView }.first)
        let renderer = try #require(metalView.delegate as? MetalImageRenderer)
        #expect(renderer.pictureWasDrawn == nil)
        host.reportsPicture = true
        #expect(renderer.pictureWasDrawn != nil)
        host.reportsPicture = false
        #expect(renderer.pictureWasDrawn == nil)
    }

    @Test("Only the window of the file that macOS opens reports it, never a restored one", arguments: [FinderOpenTarget.newWindow, .newTab])
    func restoredWindowsDoNotCount(target: FinderOpenTarget) async throws {
        let restore = WindowRestoreTests()
        let f = try WindowFixture()
        defer { f.cleanUp() }
        f.files.context.settings.update {
            $0.restoreWindowsAndTabs = true
            $0.finderOpenTarget = target
        }
        f.coordinator.open([f.files.a])
        #expect(await waitUntil { !f.coordinator.hasPendingExternalOpens && f.coordinator.controllers.count == 1 })
        #expect(await f.shown())
        f.coordinator.saveWindows()
        let next = restore.nextRun(f)
        defer { restore.close(next) }
        next.open([f.files.b])
        next.finishLaunching()
        #expect(await waitUntil { next.restoring == nil && next.controllers.count == 2 && next.sessions.contains { $0.wasOpenedByMacOS && $0.place != nil } })
        let reporting = next.sessions.filter(\.wasOpenedByMacOS)
        #expect(reporting.map { $0.place?.url.lastPathComponent } == [f.files.b.lastPathComponent])
        // The mark reaches the canvas in the view of each window or tab.
        for controller in next.controllers {
            controller.model.viewMode = .singleImage
            controller.window.tabGroup?.selectedWindow = controller.window
            next.updateVisibility()
            let isAsked = controller.model.wasOpenedByMacOS
            #expect(await waitUntil { canvas(in: controller.window.contentView)?.reportsPicture == isAsked })
        }
    }

    private func canvas(in view: NSView?) -> CanvasHostNSView? {
        (view as? CanvasHostNSView) ?? view?.subviews.lazy.compactMap { self.canvas(in: $0) }.first
    }

    @Test("The log of the system gets one entry, without the name of a file")
    func writesOneEntry() throws {
        let start = Date.now
        let log = FirstPictureLog()
        for _ in 0..<3 { log.pictureWasDrawn() }
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        let entries = try store.getEntries(at: store.position(date: start), matching: NSPredicate(format: "subsystem == %@ AND category == %@", "com.ezenitac.imageviewer", "launch"))
        #expect(entries.map(\.composedMessage) == ["first picture drawn"])
    }

    private func show(_ image: CGImage?, in host: CanvasHostNSView, _ view: MTKView) async throws {
        host.display(image: image, transform: ViewTransform(), transitionTrigger: 0, transitionEffect: .none, transitionDuration: 0)
        view.layer?.setNeedsDisplay()
        view.layer?.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
    }

    private func picture() throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return try #require(context.makeImage())
    }
}
