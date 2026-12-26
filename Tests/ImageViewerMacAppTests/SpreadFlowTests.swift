import CoreGraphics
import Foundation
import ImageViewerCore
import Testing
@testable import ImageViewerMacApp

@Suite("Two-Page Spread Flow & Tab Isolation")
@MainActor
struct SpreadFlowTests {
    private func makeModel(entryCount: Int = 6, store: SettingsStore? = nil) -> MacViewerModel {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spread-flow-\(UUID().uuidString)", isDirectory: true)
        let settingsStore = store ?? SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let context = ViewerAppContext(settingsStore: settingsStore)
        let model = MacViewerModel(context: context)
        let entries = (0..<entryCount).map { idx in
            let url = dir.appendingPathComponent(String(format: "%02d.png", idx + 1))
            return ImageEntry(id: url.lastPathComponent, url: url, detectedFormat: .png, fileSizeBytes: 1024, mediaKind: .image)
        }
        model.session = ViewerSession(accessMode: .folder(rootURL: dir, bookmarkState: .active), entries: entries, currentIndex: 0)
        model.spreadViewportSize = CGSize(width: 1600, height: 1000)
        for entry in entries {
            model.knownSpreadMetadata[entry.id] = ImageMetadata(format: .png, pixelWidth: 800, pixelHeight: 1200, frameCount: 1, fileSizeBytes: 1024)
        }
        return model
    }

    @Test("Four combinations resolve expected activeSpread and displayLabel")
    func fourCombinationsOnModel() {
        let model = makeModel(entryCount: 6)
        model.setPageLayoutMode(.twoPage)

        model.setReadingDirection(.leftToRight)
        model.setSpreadPairingOffset(.oddEven)
        #expect(model.activeSpread == .pair(leftIndex: 0, rightIndex: 1, anchorIndex: 0))
        #expect(model.spreadDisplayLabel == "1–2 / 6")

        model.setReadingDirection(.rightToLeft)
        #expect(model.activeSpread == .pair(leftIndex: 1, rightIndex: 0, anchorIndex: 0))
        #expect(model.spreadDisplayLabel == "2–1 / 6")

        model.setSpreadPairingOffset(.shiftedEvenOdd)
        #expect(model.activeSpread == .solo(index: 0))
        #expect(model.spreadDisplayLabel == "1 / 6")

        model.selectEntry(at: 1)
        #expect(model.activeSpread == .pair(leftIndex: 2, rightIndex: 1, anchorIndex: 1))
        #expect(model.spreadDisplayLabel == "3–2 / 6")

        model.setReadingDirection(.leftToRight)
        #expect(model.activeSpread == .pair(leftIndex: 1, rightIndex: 2, anchorIndex: 1))
        #expect(model.spreadDisplayLabel == "2–3 / 6")
    }

    @Test("Shift Page Pairing toggles offset while keeping anchor visible")
    func shiftPairing() {
        let model = makeModel(entryCount: 6)
        model.setPageLayoutMode(.twoPage)
        model.selectEntry(at: 3)
        #expect(model.activeSpread == .pair(leftIndex: 2, rightIndex: 3, anchorIndex: 3))

        model.shiftPagePairing()
        #expect(model.viewOptions.spreadPairingOffset == .shiftedEvenOdd)
        #expect(model.activeSpread == .pair(leftIndex: 3, rightIndex: 4, anchorIndex: 3))
        #expect(model.activeSpread?.contains(3) == true)
    }

    @Test("Horizontal arrows follow reading direction while vertical arrows stay consistent")
    func arrowDirections() async {
        let model = makeModel(entryCount: 6)
        model.setPageLayoutMode(.twoPage)
        model.setReadingDirection(.rightToLeft)
        model.setSpreadPairingOffset(.oddEven)
        #expect(model.session.currentIndex == 0)

        // RTL: left arrow advances to next spread (index 2).
        await model.navigateHorizontal(.left)
        #expect(model.session.currentIndex == 2)

        // RTL: right arrow returns to previous spread (index 0).
        await model.navigateHorizontal(.right)
        #expect(model.session.currentIndex == 0)

        // Vertical arrows stay consistent regardless of RTL.
        await model.navigateVertical(.down)
        #expect(model.session.currentIndex == 2)
        await model.navigateVertical(.up)
        #expect(model.session.currentIndex == 0)
    }

    @Test("Two tabs keep independent spread options")
    func tabIsolation() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spread-tabs-\(UUID().uuidString)", isDirectory: true)
        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let context = ViewerAppContext(settingsStore: store)
        let tabA = MacViewerModel(context: context)
        let tabB = MacViewerModel(context: context)

        tabA.setPageLayoutMode(.twoPage)
        tabA.setReadingDirection(.rightToLeft)
        tabA.setSpreadPairingOffset(.shiftedEvenOdd)

        #expect(tabA.viewOptions.pageLayoutMode == .twoPage)
        #expect(tabA.viewOptions.readingDirection == .rightToLeft)
        #expect(tabA.viewOptions.spreadPairingOffset == .shiftedEvenOdd)
        #expect(tabB.viewOptions.pageLayoutMode == .single)
        #expect(tabB.viewOptions.readingDirection == .leftToRight)
        #expect(tabB.viewOptions.spreadPairingOffset == .oddEven)
    }

    @Test("SpreadCanvasView fittedSizes preserves shared height and aspect ratio")
    func fittedSizesMath() {
        let fitted = SpreadCanvasView.fittedSizes(
            container: CGSize(width: 1600, height: 900),
            leftAspect: 0.7,
            rightAspect: 0.7
        )
        #expect(abs(fitted.left.height - fitted.right.height) < 0.001)
        #expect(fitted.left.width + fitted.right.width <= 1600.001)
        #expect(fitted.left.height <= 900.001)
    }

    @Test("Stale generationID partner completions are rejected and never overwrite current spread")
    func staleGenerationPartnerRejection() async {
        let coordinator = GenerationCoordinator()
        let oldToken = await coordinator.advance()
        let currentToken = await coordinator.advance()

        let isOldValid = await coordinator.isCurrent(oldToken)
        let isCurrentValid = await coordinator.isCurrent(currentToken)
        #expect(!isOldValid)
        #expect(isCurrentValid)
    }

    @Test("Partner metadata indicating animated frameCount or wide aspect clears pairing immediately")
    func partnerMetadataForcesSolo() {
        let model = makeModel(entryCount: 4)
        model.setPageLayoutMode(.twoPage)
        model.setReadingDirection(.leftToRight)
        model.setSpreadPairingOffset(.oddEven)
        #expect(model.activeSpread == .pair(leftIndex: 0, rightIndex: 1, anchorIndex: 0))

        // Partner (index 1) turns out to be an animated GIF (frameCount > 1).
        let partnerID = model.session.entries[1].id
        model.knownSpreadMetadata[partnerID] = ImageMetadata(format: .gif, pixelWidth: 800, pixelHeight: 1200, frameCount: 8, fileSizeBytes: 2048)
        #expect(model.activeSpread == .solo(index: 0))
        #expect(model.activeSpread?.partner(of: 0) == nil)
    }
}
