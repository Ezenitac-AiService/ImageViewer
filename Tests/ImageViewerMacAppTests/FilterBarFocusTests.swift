import AppKit
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("018 Filter field focus and card menu in an archive (T103, FR-019)", .serialized)
@MainActor
struct FilterBarFocusTests {
    /// A window that is never really key; `actsAsKey` is what the filter bar is told.
    /// It records that a text field asked for the focus and refuses it: real text input starts
    /// system helper views, and their replies crash a test runner that has no running application.
    private final class TestWindow: NSWindow {
        var actsAsKey = false
        private(set) var textFocusRequests = 0
        override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
            guard responder is NSTextField || responder is NSText else { return super.makeFirstResponder(responder) }
            textFocusRequests += 1
            return false
        }
    }

    private struct Host: View {
        @ObservedObject var model: MacViewerModel
        var body: some View {
            VStack {
                if model.isFilterBarVisible { FilterBarView(model: model, isKeyWindow: { ($0 as? TestWindow)?.actsAsKey == true }) }
                Spacer()
            }
            .frame(width: 640, height: 200)
        }
    }

    private func window(_ model: MacViewerModel, key: Bool) -> TestWindow {
        let window = TestWindow(contentRect: CGRect(x: -4000, y: -4000, width: 640, height: 200),
                                styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.actsAsKey = key
        window.contentView = NSHostingView(rootView: Host(model: model))
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    private func askedForFocus(_ window: TestWindow) -> Bool { window.textFocusRequests > 0 }

    @Test("Opening the filter bar moves the focus to its field")
    func oneWindow() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        let only = window(model, key: true)
        defer { only.close() }
        #expect(!askedForFocus(only))
        model.toggleFilterBar()
        #expect(await waitUntil { askedForFocus(only) })
    }

    @Test("With two windows, only the key window's field gets the focus", arguments: [0, 1])
    func twoWindows(keyIndex: Int) async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        let windows = [window(model, key: keyIndex == 0), window(model, key: keyIndex == 1)]
        defer { for window in windows { window.close() } }
        model.toggleFilterBar()
        #expect(await waitUntil { askedForFocus(windows[keyIndex]) })
        try await Task.sleep(for: .milliseconds(200))
        #expect(!askedForFocus(windows[1 - keyIndex]))
    }

    enum NamePrompt: CaseIterable, Sendable { case newFolder, rename }

    @Test("A name prompt asks for the focus again when it lost it, as while a context menu closes (019 T094)", arguments: NamePrompt.allCases)
    func namePromptKeepsFocus(prompt: NamePrompt) async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false)
        let entry = try #require(model.session.entries.first)
        let window = TestWindow(contentRect: CGRect(x: -4000, y: -4000, width: 640, height: 400),
                                styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        switch prompt {
        case .newFolder:
            model.newFolderPrompt = NewFolderPromptState(name: "New", error: nil, itemIDs: [entry.id])
            window.contentView = NSHostingView(rootView: NewFolderPromptOverlay(model: model))
        case .rename:
            model.requestRename(entry)
            window.contentView = NSHostingView(rootView: RenameOverlay(model: model, originalExtension: "png"))
        }
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(await waitUntil { askedForFocus(window) })
        // The window refuses every request, so the field never has the focus. SwiftUI repeats a request
        // at once, but not later, when the menu is gone.
        try await Task.sleep(for: .milliseconds(40))
        let early = window.textFocusRequests
        #expect(await waitUntil { window.textFocusRequests > early })
    }

    @Test("Inside an archive every tag in the card menu is disabled; in a folder none is")
    func archiveTagItems() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false)
        model.viewMode = .browser
        func tagItems() throws -> [NSMenuItem] {
            let item = try #require(model.browserItems.first)
            let menu = NSHostingMenu(rootView: BrowserCardContextMenu(model: model, item: item))
            menu.update()
            let tags = try #require(menu.items.first { $0.title == model.localized("selection.menu.tags") }?.submenu)
            tags.update()
            return tags.items
        }
        #expect(try tagItems().count == FinderColorTag.allCases.count)
        #expect(try tagItems().allSatisfy(\.isEnabled))
        model.session = ViewerSession(
            accessMode: .archive(archiveURL: tree.root.appendingPathComponent("a.zip"), entryCount: 1),
            entries: model.session.entries, currentIndex: 0
        )
        try #require(model.isArchiveSession)
        #expect(try tagItems().allSatisfy { !$0.isEnabled })
    }
}
