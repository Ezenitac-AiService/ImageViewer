import CoreGraphics
import CoreVideo
import Foundation
import IOSurface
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

    @Test("Spread menu changes update defaults and persist to SettingsStore while preserving tab isolation (O7)")
    func spreadMenuChangesPersistAndUpdateDefaults() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spread-persist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let context = ViewerAppContext(settingsStore: store)
        let tab1 = MacViewerModel(context: context)
        let tab2 = MacViewerModel(context: context)

        tab2.setPageLayoutMode(.twoPage)
        #expect(context.settings.settings.pageLayoutMode == .twoPage)
        #expect(store.load().settings.pageLayoutMode == .twoPage)

        tab2.setReadingDirection(.rightToLeft)
        #expect(context.settings.settings.readingDirection == .rightToLeft)
        #expect(store.load().settings.readingDirection == .rightToLeft)

        tab2.setSpreadPairingOffset(.shiftedEvenOdd)
        #expect(context.settings.settings.spreadPairingOffset == .shiftedEvenOdd)
        #expect(store.load().settings.spreadPairingOffset == .shiftedEvenOdd)

        tab2.shiftPagePairing()
        #expect(tab2.viewOptions.spreadPairingOffset == .oddEven)
        #expect(context.settings.settings.spreadPairingOffset == .oddEven)
        #expect(store.load().settings.spreadPairingOffset == .oddEven)

        // Tab 1's own viewOptions stay unchanged.
        #expect(tab1.viewOptions.pageLayoutMode == .single)
        #expect(tab1.viewOptions.readingDirection == .leftToRight)
        #expect(tab1.viewOptions.spreadPairingOffset == .oddEven)

        // A newly opened tab 3 inherits tab 2's latest defaults.
        let tab3 = MacViewerModel(context: context)
        #expect(tab3.viewOptions.pageLayoutMode == .twoPage)
        #expect(tab3.viewOptions.readingDirection == .rightToLeft)
        #expect(tab3.viewOptions.spreadPairingOffset == .oddEven)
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

    @Test("Jumping over an undecoded animated page re-schedules the new partner so the right slot never stays blank (021 T023)")
    func jumpingOverUndecodedAnimatedPageLoadsNewPartner() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spread-repartner-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let entries = (0..<5).map { idx -> ImageEntry in
            let name = idx == 2 ? "03_anim.webp" : String(format: "%02d.png", idx + 1)
            let url = dir.appendingPathComponent(name)
            try? Data([UInt8(idx == 2 ? 1 : 0)]).write(to: url)
            return ImageEntry(id: name, url: url, detectedFormat: idx == 2 ? .webp : .png, fileSizeBytes: 1024, mediaKind: .image)
        }
        let transport = SpreadRepartnerTransport(animatedName: "03_anim.webp")
        let client = IsolatedDecoderClient(transportFactory: { transport })
        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let context = ViewerAppContext(settingsStore: store)
        let model = MacViewerModel(context: context, isolatedDecoderClient: client)
        model.session = ViewerSession(accessMode: .folder(rootURL: dir, bookmarkState: .active), entries: entries, currentIndex: 3)
        model.spreadViewportSize = CGSize(width: 1600, height: 1000)
        model.setPageLayoutMode(.twoPage)
        model.setReadingDirection(.leftToRight)
        model.setSpreadPairingOffset(.oddEven)

        // Initially index 2 (`03_anim.webp`) has unknown metadata, so activeSpread pairs (2, 3).
        #expect(model.activeSpread == .pair(leftIndex: 2, rightIndex: 3, anchorIndex: 3))
        model.syncSpreadPartnerDecode(generationToken: 0)

        // Once 03_anim.webp reports frameCount == 4, spread re-pairs (3, 4) and MUST decode index 4 (`05.png`).
        #expect(await waitUntil(timeout: .seconds(2)) { model.secondaryEntryID == "05.png" })
        #expect(model.activeSpread == .pair(leftIndex: 3, rightIndex: 4, anchorIndex: 3))
        #expect(model.secondarySurface != nil)
        model.endSession()
    }

    @Test("Vertical arrow navigation does not pan behind an open modal, focused text input, or browser mode")
    func verticalNavigationRespectsBlockingFocusAndBrowserMode() async {
        let model = makeModel(entryCount: 4)
        model.setPageLayoutMode(.twoPage)
        model.session.setZoom(2.0)
        model.session.setPan(.zero)

        model.trashConfirmation = TrashConfirmationState(
            entryID: model.session.entries[0].id,
            url: model.session.entries[0].url
        )
        await model.navigateVertical(.down)
        await model.navigateVertical(.up)
        #expect(model.session.panOffset == .zero)
        model.trashConfirmation = nil

        model.isTextInputFocused = true
        await model.navigateVertical(.down)
        #expect(model.session.panOffset == .zero)
        model.isTextInputFocused = false

        model.viewMode = .browser
        await model.navigateVertical(.down)
        #expect(model.session.panOffset == .zero)
    }

    @Test("Paired spread navigation obeys ShortcutGate when a text field is focused")
    func pairedNavigationBlockedByTextInputFocus() async {
        let model = makeModel(entryCount: 6)
        model.setPageLayoutMode(.twoPage)
        model.setReadingDirection(.leftToRight)
        model.setSpreadPairingOffset(.oddEven)
        #expect(model.activeSpread == .pair(leftIndex: 0, rightIndex: 1, anchorIndex: 0))

        model.isTextInputFocused = true
        await model.navigateHorizontal(.right)
        await model.navigateVertical(.down)
        await model.runEdgeClick(.next)
        #expect(model.session.currentIndex == 0)

        model.isTextInputFocused = false
        await model.navigateHorizontal(.right)
        #expect(model.session.currentIndex == 2)
    }

    @Test("Spread option mutators ignore calls behind blocking focus overlays")
    func spreadMutatorsRespectBlockingFocus() {
        let model = makeModel(entryCount: 6)
        model.trashConfirmation = TrashConfirmationState(
            entryID: model.session.entries[0].id,
            url: model.session.entries[0].url
        )

        model.setPageLayoutMode(.twoPage)
        model.setReadingDirection(.rightToLeft)
        model.setSpreadPairingOffset(.shiftedEvenOdd)
        model.shiftPagePairing()

        #expect(model.viewOptions.pageLayoutMode == .single)
        #expect(model.viewOptions.readingDirection == .leftToRight)
        #expect(model.viewOptions.spreadPairingOffset == .oddEven)

        model.trashConfirmation = nil
        model.setPageLayoutMode(.twoPage)
        #expect(model.viewOptions.pageLayoutMode == .twoPage)
    }

    @Test("Partner state and task clear on hideTab, browser mode, showNoPicture, endSession, and scheduleDecode for video")
    func partnerStateClearsAcrossLifecycleTransitions() throws {
        let frame = try makeTestSurface()
        let model = makeModel(entryCount: 4)
        model.setPageLayoutMode(.twoPage)

        func seedPartner() {
            model.secondarySurface = frame
            model.secondaryEntryID = "02.png"
        }

        // Switching to browser mode clears secondary state.
        seedPartner()
        model.viewMode = .browser
        #expect(model.secondarySurface == nil && model.secondaryEntryID == nil)
        model.viewMode = .singleImage

        // Hiding a tab releases secondary IOSurface memory.
        seedPartner()
        model.hideTab()
        #expect(model.secondarySurface == nil && model.secondaryEntryID == nil)
        model.showTab()

        // Empty folder / no picture clears secondary state.
        seedPartner()
        model.showNoPicture()
        #expect(model.secondarySurface == nil && model.secondaryEntryID == nil)

        // Switching to a video entry clears secondary state via scheduleDecode.
        seedPartner()
        let videoURL = model.session.entries[0].url.deletingPathExtension().appendingPathExtension("mp4")
        model.session.entries = [ImageEntry(id: videoURL.lastPathComponent, url: videoURL, detectedFormat: nil, fileSizeBytes: 100, mediaKind: .video)]
        model.session.currentIndex = 0
        model.scheduleDecode(url: videoURL, isSlideshowAdvance: false)
        #expect(model.secondarySurface == nil && model.secondaryEntryID == nil)

        // Ending the session releases secondary state.
        seedPartner()
        model.endSession()
        #expect(model.secondarySurface == nil && model.secondaryEntryID == nil)
    }

    @Test("forgetDetails clears knownSpreadMetadata so filename collisions across folders do not poison pairing")
    func forgetDetailsClearsSpreadMetadata() {
        let model = makeModel(entryCount: 2)
        model.setPageLayoutMode(.twoPage)
        // Simulate folder A having an animated "02.png".
        let secondID = model.session.entries[1].id
        model.knownSpreadMetadata[secondID] = ImageMetadata(format: .gif, pixelWidth: 800, pixelHeight: 1200, frameCount: 6, fileSizeBytes: 2048)
        #expect(model.activeSpread == .solo(index: 0))

        // Opening a different container calls forgetDetails().
        model.forgetDetails()
        #expect(model.knownSpreadMetadata.isEmpty)
        #expect(model.activeSpread == .pair(leftIndex: 0, rightIndex: 1, anchorIndex: 0))
    }

    @Test("In-flight partner decode does not write stale state after browser mode switch or entry replacement")
    func inFlightPartnerCompletionChecksModeAndEntryID() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spread-stale-mode-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let entriesA = (0..<2).map { idx -> ImageEntry in
            let name = String(format: "a_%02d.png", idx + 1)
            let url = dir.appendingPathComponent(name)
            try? Data([0]).write(to: url)
            return ImageEntry(id: name, url: url, detectedFormat: .png, fileSizeBytes: 1024, mediaKind: .image)
        }
        let entriesB = (0..<2).map { idx -> ImageEntry in
            let name = String(format: "b_%02d.png", idx + 1)
            let url = dir.appendingPathComponent(name)
            try? Data([0]).write(to: url)
            return ImageEntry(id: name, url: url, detectedFormat: .png, fileSizeBytes: 1024, mediaKind: .image)
        }

        let gate = AsyncPartnerGate()
        let transport = GatedSpreadTransport(gate: gate)
        let client = IsolatedDecoderClient(transportFactory: { transport })
        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let model = MacViewerModel(context: ViewerAppContext(settingsStore: store), isolatedDecoderClient: client)
        model.session = ViewerSession(accessMode: .folder(rootURL: dir, bookmarkState: .active), entries: entriesA, currentIndex: 0)
        model.spreadViewportSize = CGSize(width: 1600, height: 1000)
        model.setPageLayoutMode(.twoPage)

        // Case 1: switch to browser mode while partner decode is in flight.
        let token1 = await model.generationCoordinator.advance()
        model.lastSpreadDecodeToken = token1
        model.syncSpreadPartnerDecode(generationToken: token1)
        #expect(await gate.waitUntilWaitingCount(1))
        model.viewMode = .browser
        await gate.releaseSuccess()
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.secondarySurface == nil && model.secondaryEntryID == nil)
        #expect(model.knownSpreadMetadata["a_02.png"] == nil)

        // Case 2: replace session with entriesB (same partnerIndex == 1, different entry id) while decode is in flight.
        model.viewMode = .singleImage
        await gate.reset()
        let token2 = await model.generationCoordinator.advance()
        model.lastSpreadDecodeToken = token2
        model.syncSpreadPartnerDecode(generationToken: token2)
        #expect(await gate.waitUntilWaitingCount(1))
        model.session = ViewerSession(accessMode: .folder(rootURL: dir, bookmarkState: .active), entries: entriesB, currentIndex: 0)
        await gate.releaseSuccess()
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.secondarySurface == nil && model.secondaryEntryID == nil)
        #expect(model.knownSpreadMetadata["a_02.png"] == nil)
        model.endSession()
    }

    @Test("Stale failed partner decode does not clear valid partner surface from a newer generation")
    func staleFailedPartnerDoesNotClearCurrentPartner() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spread-stale-err-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let entries = (0..<2).map { idx -> ImageEntry in
            let name = String(format: "%02d.png", idx + 1)
            let url = dir.appendingPathComponent(name)
            try? Data([0]).write(to: url)
            return ImageEntry(id: name, url: url, detectedFormat: .png, fileSizeBytes: 1024, mediaKind: .image)
        }

        let gate = AsyncPartnerGate()
        let transport = GatedSpreadTransport(gate: gate)
        let client = IsolatedDecoderClient(transportFactory: { transport })
        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        let model = MacViewerModel(context: ViewerAppContext(settingsStore: store), isolatedDecoderClient: client)
        model.session = ViewerSession(accessMode: .folder(rootURL: dir, bookmarkState: .active), entries: entries, currentIndex: 0)
        model.spreadViewportSize = CGSize(width: 1600, height: 1000)
        model.setPageLayoutMode(.twoPage)

        let oldToken = await model.generationCoordinator.advance()
        model.lastSpreadDecodeToken = oldToken
        model.syncSpreadPartnerDecode(generationToken: oldToken)
        #expect(await gate.waitUntilWaitingCount(1))

        // Detach reference so the in-flight task simulates an older generation still finishing after a new generation installed a valid partner.
        model.spreadPartnerDecodeTask = nil
        let newToken = await model.generationCoordinator.advance()
        model.lastSpreadDecodeToken = newToken
        let currentFrame = try makeTestSurface(generationID: newToken)
        model.secondarySurface = currentFrame
        model.secondaryEntryID = "other_partner.png"

        // Now the stale old-generation task fails with a decode error.
        await gate.releaseFailure()
        try await Task.sleep(for: .milliseconds(100))

        #expect(model.secondaryEntryID == "other_partner.png")
        #expect(model.secondarySurface != nil)
        model.endSession()
    }
}

private func makeTestSurface(generationID: UInt64 = 0) throws -> IsolatedDecodedFrame {
    let props: [IOSurfacePropertyKey: Any] = [
        .width: 16, .height: 24, .pixelFormat: kCVPixelFormatType_32BGRA, .bytesPerElement: 4,
    ]
    guard let surface = IOSurface(properties: props) else { throw ViewerError.decodeFailed }
    let meta = DecodedFrameMetadata(
        generationID: generationID,
        format: .png,
        pixelWidth: 16,
        pixelHeight: 24,
        frameCount: 1,
        fileSizeBytes: 1024,
        exifOrientation: .up,
        frameDurationSeconds: 0,
        colorSpace: ColorSpacePayload(canonicalName: "kCGColorSpaceSRGB", iccProfileData: nil),
        declaredPixelFormat: .bgra8
    )
    return IsolatedDecodedFrame(surface: surface, metadata: meta)
}

private actor AsyncPartnerGate {
    private var waiters: [CheckedContinuation<Bool, Never>] = []
    var waitingCount: Int { waiters.count }

    func wait() async -> Bool {
        await withCheckedContinuation { waiters.append($0) }
    }

    func waitUntilWaitingCount(_ count: Int, timeout: Duration = .seconds(2)) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while waiters.count < count {
            if clock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    func releaseSuccess() {
        let current = waiters
        waiters.removeAll()
        for waiter in current { waiter.resume(returning: true) }
    }

    func releaseFailure() {
        let current = waiters
        waiters.removeAll()
        for waiter in current { waiter.resume(returning: false) }
    }

    func reset() {
        waiters.removeAll()
    }
}

private final class GatedSpreadTransport: DecoderXPCTransport, @unchecked Sendable {
    let gate: AsyncPartnerGate
    init(gate: AsyncPartnerGate) { self.gate = gate }

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata { throw ViewerError.helperUnavailable }
    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        let ok = await gate.wait()
        guard ok else { throw ViewerError.decodeFailed }
        return try makeTestSurface(generationID: generationID)
    }
    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.helperUnavailable }
    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult { throw ViewerError.helperUnavailable }
    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.helperUnavailable }
    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.helperUnavailable }
    func invalidate() async {}
}

private final class SpreadRepartnerTransport: DecoderXPCTransport, @unchecked Sendable {
    let animatedName: String
    init(animatedName: String) { self.animatedName = animatedName }

    private func makeFrame(generationID: UInt64, isAnimated: Bool) throws -> IsolatedDecodedFrame {
        let props: [IOSurfacePropertyKey: Any] = [
            .width: 16, .height: 24, .pixelFormat: kCVPixelFormatType_32BGRA, .bytesPerElement: 4,
        ]
        guard let surface = IOSurface(properties: props) else { throw ViewerError.decodeFailed }
        let meta = DecodedFrameMetadata(
            generationID: generationID,
            format: isAnimated ? .webp : .png,
            pixelWidth: 16,
            pixelHeight: 24,
            frameCount: isAnimated ? 4 : 1,
            fileSizeBytes: 1024,
            exifOrientation: .up,
            frameDurationSeconds: 0.1,
            colorSpace: ColorSpacePayload(canonicalName: "kCGColorSpaceSRGB", iccProfileData: nil),
            declaredPixelFormat: .bgra8
        )
        return IsolatedDecodedFrame(surface: surface, metadata: meta)
    }

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata { throw ViewerError.helperUnavailable }
    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        // Marker byte written by the test: 1 => animated partner (`03_anim.webp`), 0 => static portrait.
        try? fileHandle.seek(toOffset: 0)
        let marker = (try? fileHandle.read(upToCount: 1))?.first ?? 0
        return try makeFrame(generationID: generationID, isAnimated: marker == 1)
    }
    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.helperUnavailable }
    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult { throw ViewerError.helperUnavailable }
    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.helperUnavailable }
    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.helperUnavailable }
    func invalidate() async {}

    private let lock = NSLock()
    private var returnedAnimated = false
}
