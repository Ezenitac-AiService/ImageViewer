import AppKit
import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `027` T021: layout and behavior of `WaitingPlaceView` with Cancel in Korean and English,
/// and `LocationChecks` detecting disconnected volumes outside `/Volumes`.
@Suite("027 Waiting place Cancel & disconnected volumes (T021)", .serialized)
@MainActor
struct WaitingPlaceCancelTests {
    @Test("WaitingPlaceView with Cancel fits a narrow window and keeps readable contrast in ko and en",
          arguments: ["ko", "en"], [NSAppearance.Name.aqua, .darkAqua])
    func layoutWithCancel(language: String, appearance: NSAppearance.Name) throws {
        let bundle = try #require(Bundle.module(forLocalization: language))
        let format = bundle.localizedString(forKey: "tab.waiting", value: "?", table: nil)
        let cancelTitle = bundle.localizedString(forKey: "batch.cancel", value: "?", table: nil)
        #expect(format != "?" && cancelTitle != "?")
        let text = String(format: format, String(repeating: language == "ko" ? "아주 긴 폴더 이름 " : "Very long folder name ", count: 10))
        let rendered = try Rendered(
            WaitingPlaceView(text: text, showsIndicator: false, cancelTitle: cancelTitle, onCancel: {}),
            appearance,
            size: CGSize(width: 320, height: 400)
        )
        #expect(rendered.contrast >= 4.5, "\(rendered.contrast) to 1")
        let columns = try #require(rendered.inkedColumns)
        #expect(columns.lowerBound >= 16 && columns.upperBound <= 304, "\(columns)")
    }

    @Test("Cancel in a waiting restored tab exposes a Cancel button and moves it to not reachable")
    func cancelMovesRestoredTabToNoAnswer() async throws {
        let volume = SilentVolume(["*"])
        let fixture = try WindowFixture(locations: volume.access)
        defer {
            volume.answer()
            fixture.cleanUp()
        }
        fixture.coordinator.newTab()
        let tab = try #require(fixture.coordinator.openTab(ClosedTabRecord(location: .folder(fixture.files.b), currentItemID: nil, viewMode: .browser)))
        #expect(await waitUntil { tab.model.isWaitingForPlace })
        tab.model.cancelWaitingForPlace()
        #expect(!tab.model.isWaitingForPlace)
        #expect(tab.model.missingLocation?.reason == .noAnswer)
        #expect(tab.model.madeFor != nil, "Keeps madeFor so showing the tab again can retry")
    }

    @Test("LocationChecks treats a disconnected mount outside /Volumes as noAnswer")
    func disconnectedMountOutsideVolumes() async throws {
        let mountPath = "/tmp/iv-ext-mount-\(UUID().uuidString)"
        let targetURL = URL(fileURLWithPath: mountPath + "/photos", isDirectory: true)
        let mounted = MountedVolume(mountPath: mountPath, fsID: VolumeFSID(val0: 42, val1: 7), isLocal: false)
        let table = Mutex<[MountedVolume]>([mounted])
        let volumes = MountedVolumes(provider: { table.withLock { $0 } })
        #expect(volumes.refresh())
        // Simulate unmounting the volume outside /Volumes.
        table.withLock { $0 = [] }
        #expect(volumes.refresh())
        #expect(volumes.isDisconnectedMount(for: targetURL))

        var access = LocationAccess.direct
        access.state = { _, _ in .notFound }
        let checks = LocationChecks(access: access, grants: FolderAccessRegistry(), volumes: volumes)
        let record = ClosedTabRecord(location: .folder(targetURL), currentItemID: nil, viewMode: .browser)
        let answer = await checks.answer(for: record, connectsVolume: false, within: .seconds(1))
        if case .missing(let reason, let parent) = answer {
            #expect(reason == .noAnswer)
            #expect(parent == nil)
        } else {
            Issue.record("Expected .missing(.noAnswer, nearestParent: nil) for disconnected mount outside /Volumes, got \(answer)")
        }
    }
}
