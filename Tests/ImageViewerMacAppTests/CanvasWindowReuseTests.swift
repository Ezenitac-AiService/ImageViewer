import AppKit
import Foundation
import MetalKit
import Testing
@testable import ImageViewerMacApp

/// SwiftUI closes and re-shows the same `NSWindow` when a launch carries an open event
/// (`open -a ImageViewer.app <folder>`). `MTKView` permanently cancels its internal redraw
/// source on `NSWindow.willCloseNotification`, so the reused window used to stay blank.
@Suite("Canvas redraw after window reuse", .serialized)
@MainActor
struct CanvasWindowReuseTests {
    private final class DrawSpy: NSObject, MTKViewDelegate {
        var drawCount = 0
        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
        func draw(in view: MTKView) { drawCount += 1 }
    }

    @Test("The canvas still draws after its window is closed and reused",
          .enabled(if: MTLCreateSystemDefaultDevice() != nil))
    func drawsAfterWindowReuse() async throws {
        let host = CanvasHostNSView(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        guard host.isUsingMetal else { return }
        let metalView = try #require(host.subviews.compactMap { $0 as? MTKView }.first)
        let spy = DrawSpy()
        metalView.delegate = spy

        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }

        #expect(try await redraw(metalView, spy: spy) > 0, "Precondition: the canvas draws before the close")
        window.close()
        #expect(try await redraw(metalView, spy: spy) > 0, "The canvas must draw again after its window was closed and reused")
    }

    /// Runs one on-demand redraw through the layer display path and returns the number of draws.
    private func redraw(_ view: MTKView, spy: DrawSpy) async throws -> Int {
        spy.drawCount = 0
        view.layer?.setNeedsDisplay()
        view.layer?.displayIfNeeded()
        // A stock `MTKView` defers the draw to a main-queue dispatch source.
        try await Task.sleep(for: .milliseconds(200))
        return spy.drawCount
    }
}
