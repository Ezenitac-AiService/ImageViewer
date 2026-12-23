import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// The browser crashed ("Index out of range") when many cards disappeared at once: the rendered
/// rows and columns looked items up by an index from the previous, longer list.
@Suite("018 Browser survives a shrinking item list", .serialized)
@MainActor
struct BrowserShrinkTests {
    private func render(_ host: NSView) async {
        for _ in 0..<4 {
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test("Trashing everything, undoing, and filtering re-render in every layout", arguments: BrowserLayoutStyle.allCases)
    func shrink(style: BrowserLayoutStyle) async throws {
        let tree = try SelectionFixtureBuilder.build(imageCount: 30)
        defer { tree.cleanUp() }
        let model = await SelectionTestModel.make(tree: tree, trash: FolderTrashOperator(trash: tree.trash))
        model.updateGallerySettings { $0.browserLayoutStyle = style }
        let host = NSHostingView(rootView: ThumbnailBrowserView(model: model, coordinator: model.thumbnailCoordinator))
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        await render(host)
        let count = model.browserItems.count

        #expect(model.selectAllBrowserItems())
        // The read-only folder cannot be moved by the fake Trash operator.
        let items = model.selectedBrowserItems.filter { $0.name != "readonly" }
        await model.requestBatchTrash(items)
        await model.confirmBatchTrash()
        #expect(model.browserItems.count == count - items.count)
        await render(host)
        await model.undoAndWait()
        #expect(model.browserItems.count == count)
        await render(host)
        model.filterText = "no such name"
        #expect(model.browserItems.isEmpty)
        await render(host)
        model.filterText = ""
        await render(host)
    }
}
