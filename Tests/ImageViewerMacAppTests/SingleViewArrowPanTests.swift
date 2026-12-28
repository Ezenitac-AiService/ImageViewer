import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("017 Single-view ↑/↓ pan (T034, FR-012)", .serialized)
@MainActor
struct SingleViewArrowPanTests {
    private func makeModel() async throws -> (URL, MacViewerModel) {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        let model = GalleryTestModel.make(settingsDir: tree.root)
        await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false)
        model.viewMode = .singleImage
        model.canvasViewportSize = CGSize(width: 800, height: 600)
        model.currentInfo = ImageInfoSnapshot(
            url: tree.folderA.appendingPathComponent("a1.png"),
            metadata: ImageMetadata(format: .png, pixelWidth: 800, pixelHeight: 600, frameCount: 1, fileSizeBytes: 100),
            zoomScale: 1
        )
        return (tree.root, model)
    }

    @Test("Zoomed beyond fit: ↑/↓ pan vertically and clamp at the image edges")
    func panAndClamp() async throws {
        let (root, model) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: root) }
        model.session.setZoom(2)  // content 1600×1200 → vertical limit ±300
        let entryBefore = model.session.currentEntry?.id

        model.panVertically(.down)
        #expect(model.session.panOffset.y == 60)
        model.panVertically(.up)
        model.panVertically(.up)
        #expect(model.session.panOffset.y == -60)
        for _ in 0..<20 { model.panVertically(.down) }
        #expect(model.session.panOffset.y == 300)
        #expect(model.session.panOffset.x == 0)
        #expect(model.session.currentEntry?.id == entryBefore)
    }

    @Test("At fit, ↑/↓ do nothing")
    func noOpAtFit() async throws {
        let (root, model) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: root) }
        model.panVertically(.down)
        #expect(model.session.panOffset == .zero)
    }

    @Test("Modals and text focus suppress ↑/↓; the browser view does not pan")
    func suppressed() async throws {
        let (root, model) = try await makeModel()
        defer { try? FileManager.default.removeItem(at: root) }
        model.session.setZoom(2)
        model.isTextInputFocused = true
        model.panVertically(.down)
        #expect(model.session.panOffset.y == 0)
        model.isTextInputFocused = false
        model.isRenamePresented = true
        model.panVertically(.down)
        #expect(model.session.panOffset.y == 0)
        model.isRenamePresented = false
        model.viewMode = .browser
        model.panVertically(.down)
        #expect(model.session.panOffset.y == 0)
    }

    @Test("Arrow key codes map to directions; ⌘↑ stays Go Up (gate)")
    func keyCodes() {
        #expect(GalleryArrowKey.direction(forKeyCode: 126) == .up)
        #expect(GalleryArrowKey.direction(forKeyCode: 125) == .down)
        #expect(GalleryArrowKey.direction(forKeyCode: 123) == nil)
        let context = ShortcutContext(accessMode: .folder, viewMode: .single, isAtAuthorizedRoot: false)
        #expect(ShortcutGate.decide(.goUp, context: context) == .allow)
    }
}
