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
