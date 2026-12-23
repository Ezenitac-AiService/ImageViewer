import AppKit
import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("018 View locks and hold-to-zoom flow (T022)", .serialized)
@MainActor
struct ViewLockFlowTests {
    /// `root/parent/{L/ (6 images), M/ (2 images)}`
    private func setUp() async throws -> (root: URL, parent: URL, model: MacViewerModel) {
        let root = try GalleryFixtureBuilder.makeTempRoot("iv-018-locks")
        let parent = try GalleryFixtureBuilder.makeFolder("parent", in: root)
        let l = try GalleryFixtureBuilder.makeFolder("L", in: parent)
        for i in 1...6 { try GalleryFixtureBuilder.writeImage("l\(i).png", in: l) }
        let m = try GalleryFixtureBuilder.makeFolder("M", in: parent)
        for i in 1...2 { try GalleryFixtureBuilder.writeImage("m\(i).png", in: m) }
        let model = GalleryTestModel.make(settingsDir: root)
        model.openFolder(url: parent, persistBookmark: false, acquireSecurityScope: false)
        await model.openContainer(try #require(ContainerLocation.folder(l, authorizedRoot: parent)), origin: .user)
        model.selectEntry(at: 0)
        return (root, parent, model)
    }

    @Test("A rotation lock keeps 90° across next ×5, a container jump, and history back")
    func rotationLockCarries() async throws {
        let (root, _, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: root) }
        model.toggleRotationLock()
        model.rotateClockwise()
        #expect(model.settings.lockedQuarterTurns == 1)
        for _ in 0..<5 {
            model.nextImage()
            #expect(model.session.transform.quarterTurns == 1)
        }
        await model.jumpContainer(.next)
        #expect(model.currentContainer?.displayName == "M")
        #expect(model.session.transform.quarterTurns == 1)
        await model.navigateBack()
        #expect(model.currentContainer?.displayName == "L")
        #expect(model.session.transform.quarterTurns == 1)
    }

    @Test("The zoom lock follows the user: lock at 200%, zoom to 300%, next shows 300% (Q4: A)")
    func zoomLockFollowsUser() async throws {
        let (root, _, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: root) }
        model.zoomBy(factor: 2)
        model.toggleZoomLock()
        #expect(model.settings.lockedZoomScale == 2)
        model.zoomBy(factor: 1.5)
        model.nextImage()
        #expect(model.session.transform.fitMode == .manual)
        #expect(abs(model.session.transform.zoomScale - 3) < 1e-9)
        #expect(model.session.transform.panOffset == .zero)
        model.toggleZoomLock()
        model.nextImage()
        #expect(model.session.transform == ViewTransform())
    }

    @Test("A lock keeps the zoom mode: Actual Size stays 100%, fit stays fit (T085)", arguments: [FitMode.actualSize, .fitToWindow])
    func zoomLockKeepsMode(mode: FitMode) async throws {
        let (root, _, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: root) }
        if mode == .actualSize { model.actualSize() }
        model.toggleZoomLock()
        model.nextImage()
        #expect(model.session.transform.fitMode == mode)
        // The mode follows the user while the lock is on, and survives a relaunch.
        model.zoomBy(factor: 2)
        model.nextImage()
        #expect(model.session.transform.fitMode == .manual)
        if mode == .actualSize { model.actualSize() } else { model.fitToWindow() }
        try model.settingsStore.save(model.settings)
        let reopened = GalleryTestModel.make(settingsDir: root)
        reopened.openFolder(url: root.appendingPathComponent("parent/L"), persistBookmark: false, acquireSecurityScope: false)
        #expect(reopened.session.transform.fitMode == mode)
    }

    @Test("Both locks hold across 100 image changes: next, previous, container jumps, history (SC-005)")
    func hundredImages() async throws {
        let (root, _, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: root) }
        model.toggleRotationLock()
        model.rotateClockwise()
        model.zoomBy(factor: 2)
        model.toggleZoomLock()
        for step in 0..<100 {
            switch step % 10 {
            case 7: await model.jumpContainer(.next)
            case 8: await model.navigateBack()
            case 3: model.previousImage()
            default: model.nextImage()
            }
            #expect(model.session.transform.quarterTurns == 1, "step \(step)")
            #expect(model.session.transform.zoomScale == 2, "step \(step)")
            #expect(model.session.transform.fitMode == .manual, "step \(step)")
        }
    }

    @Test("Locks survive a settings save and reload")
    func locksPersist() async throws {
        let (root, _, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: root) }
        model.toggleRotationLock()
        model.rotateClockwise()
        model.rotateClockwise()
        model.toggleZoomLock()
        model.zoomBy(factor: 4)
        let store = SettingsStore(fileURL: root.appendingPathComponent("settings.json"))
        var reloaded = store.load().settings
        for _ in 0..<100 where reloaded.lockedZoomScale != 4 {
            try await Task.sleep(for: .milliseconds(20))
            reloaded = store.load().settings
        }
        #expect(reloaded.rotationLockEnabled && reloaded.zoomLockEnabled)
        #expect(reloaded.lockedQuarterTurns == 2)
        #expect(reloaded.lockedZoomScale == 4)
        let second = GalleryTestModel.make(settingsDir: root)
        #expect(second.viewLocks == ViewLockState(rotation: true, zoom: true, quarterTurns: 2, zoomScale: 4))
    }

    @Test("Releasing a hold restores the prior transform exactly; holds never move the lock (SC-004)")
    func holdRestoresExactly() async throws {
        let (root, _, model) = try await setUp()
        defer { try? FileManager.default.removeItem(at: root) }
        model.toggleZoomLock()
        model.zoomBy(factor: 1.7)
        model.rotateCounterClockwise()
        model.panBy(delta: CGPoint(x: 13, y: -7))
        let before = model.session.transform
        let lockBefore = model.viewLocks

        let clock = ContinuousClock()
        let elapsed = clock.measure { model.beginHold(.left, anchoredPan: CGPoint(x: 5, y: 5)) }
        #expect(elapsed < PerfBudget.scaled(.milliseconds(100)), "hold apply: \(elapsed)")
        #expect(model.session.transform.fitMode == .actualSize)
        model.zoomBy(factor: 1.0)  // input during a hold must not record the held transform
        #expect(model.viewLocks == lockBefore)
        model.endHold()
        #expect(model.session.transform == before)

        model.beginHold(.right)
        #expect(model.session.transform.fitMode == .fitToWindow)
        model.endHold()
        #expect(model.session.transform == before)
        #expect(model.viewLocks == lockBefore)
    }
}
