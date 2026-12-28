import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("017 Toolbar layout bounds (T044, Q23)", .serialized)
@MainActor
struct ToolbarLayoutBoundsTests {
    @Test("Hosted toolbar at 640/1280 pt fits without clipping and keeps the left controls", arguments: [CGFloat(640), 1280])
    func hostedWidths(width: CGFloat) async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent)

        let host = NSHostingView(rootView: UnifiedToolbarView(model: model).frame(width: width))
        host.frame = CGRect(x: 0, y: 0, width: width, height: UnifiedToolbarView.height)
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width <= width + 0.5)

        let level = ToolbarCollapsePlanner.level(forWidth: width, measured: model.toolbarMeasurements())
        let controls = ToolbarCollapsePlanner.visibleControls(at: level)
        #expect(controls.isSuperset(of: [.backForward, .browserToggle, .sidebarToggle, .favorites, .more]))
        if width >= 1280 { #expect(level == .full) }
    }

    @Test("Breadcrumbs end at the current container and are capped at the root")
    func breadcrumbs() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false, authorizedParentRoot: tree.parent)
        let segments = model.breadcrumbSegments
        #expect(segments.last?.name == "A" && segments.last?.isCurrent == true)
        #expect(segments.contains { $0.isLocked })
        #expect(segments.filter { !$0.isLocked }.map(\.name) == ["parent", "A"])
    }

    @Test("Summary reads Counting… for nil counts and filtered / total when filtered")
    func summaryText() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        let model = GalleryTestModel.make(settingsDir: tree.root)
        #expect(model.summaryText(.counting, short: false) == model.localized("summary.counting"))
        await model.openFolderAndWait(url: tree.folderA, persistBookmark: false, acquireSecurityScope: false)
        #expect(model.summaryText(model.mediaSummary, short: false) == String(format: model.localized("summary.image.other"), 2))
        var filtered = model.mediaSummary
        filtered.filtered = MediaCounts(images: 1)
        #expect(model.summaryText(filtered, short: false) == String(format: model.localized("summary.filtered"), 1, 2))
        await model.openFolderAndWait(url: tree.parent, persistBookmark: false, acquireSecurityScope: false)
        let parentSummary = model.mediaSummary
        #expect(parentSummary.folders == 3 && parentSummary.archives == 3)
    }
}
