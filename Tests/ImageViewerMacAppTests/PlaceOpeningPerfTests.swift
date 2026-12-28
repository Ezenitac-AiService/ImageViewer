import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `027` T054 (SC-004): baseline measurement for opening a 10,000-picture folder on the internal disk
/// until the first picture is shown. Budget: <= 1 s (1,000 ms).
@Suite("027 Place opening performance baseline (T054, SC-004)", .serialized, .takesTurns)
@MainActor
struct PlaceOpeningPerfTests {
    private static let pictureCount = 10_000

    @Test("Opening a 10,000-picture folder shows the first picture within 1 s")
    func openTenThousandPictures() async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot("iv-027-opening-perf")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try GalleryFixtureBuilder.makeFolder("pictures", in: root)
        for index in 0..<Self.pictureCount {
            let name = String(format: "img%05d.png", index)
            try GalleryFixtureBuilder.pngBytes.write(to: folder.appendingPathComponent(name))
        }

        let context = ViewerAppContext(
            settingsStore: SettingsStore(fileURL: root.appendingPathComponent("settings.json")),
            locationAccess: .direct
        )
        let client = RecognitionFlowTransport.Desk().client()
        let model = MacViewerModel(context: context, isolatedDecoderClient: client)

        let limit = PerfBudget.scaled(.seconds(1))
        await MainActorProbe.waitForQuiet()

        let start = ContinuousClock.now
        let opened = await model.openFolderAndWait(url: folder, persistBookmark: false)
        await model.decodeTask?.value
        let elapsed = start.duration(to: .now)

        PerfBudget.report("openFolder 10,000 pictures to first shown picture", elapsed, limit: limit)

        #expect(opened)
        #expect(model.session.entries.count == Self.pictureCount)
        #expect(model.isPictureOfCurrentItem)
        #expect(model.currentSurface != nil)
        #expect(elapsed <= limit, "openFolder 10,000 pictures to first shown picture: \(elapsed)")
    }
}
