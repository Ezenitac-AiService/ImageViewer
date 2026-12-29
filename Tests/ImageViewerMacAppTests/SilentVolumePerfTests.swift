import CoreVideo
import Darwin
import Foundation
import IOSurface
import Synchronization
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// Minimal stand-in transport that can hold a specific generation open until released,
/// allowing contract C5 verification (next picture sent within `1 s` when helper stands still).
private final class StandingTransport: DecoderXPCTransport, Sendable {
    private struct State {
        var heldGenerations: Set<UInt64> = []
        var waiters: [UInt64: CheckedContinuation<Void, Never>] = [:]
        var callTimes: [UInt64: ContinuousClock.Instant] = [:]
        var released = false
    }

    private let state = Mutex(State())
    let id: Int
    private let holdGeneration: @Sendable (UInt64) -> Bool
    private let onCall: @Sendable (Int, UInt64, ContinuousClock.Instant) -> Void

    init(
        id: Int,
        holdGeneration: @escaping @Sendable (UInt64) -> Bool = { _ in false },
        onCall: @escaping @Sendable (Int, UInt64, ContinuousClock.Instant) -> Void
    ) {
        self.id = id
        self.holdGeneration = holdGeneration
        self.onCall = onCall
    }

    private func makeFrame(generationID: UInt64, width: Int = 16, height: Int = 16) throws -> IsolatedDecodedFrame {
        let props: [IOSurfacePropertyKey: Any] = [
            .width: width,
            .height: height,
            .pixelFormat: kCVPixelFormatType_32BGRA,
            .bytesPerElement: 4,
        ]
        guard let surface = IOSurface(properties: props) else { throw ViewerError.decodeFailed }
        let meta = DecodedFrameMetadata(
            generationID: generationID,
            format: .png,
            pixelWidth: width,
            pixelHeight: height,
            frameCount: 1,
            fileSizeBytes: 128,
            exifOrientation: .up,
            frameDurationSeconds: 0.1,
            colorSpace: ColorSpacePayload(canonicalName: "kCGColorSpaceSRGB", iccProfileData: nil),
            declaredPixelFormat: .bgra8
        )
        return IsolatedDecodedFrame(surface: surface, metadata: meta)
    }

    private func recordAndWaitIfHeld(generationID: UInt64) async {
        let now = ContinuousClock.now
        onCall(id, generationID, now)
        let shouldHold = holdGeneration(generationID) && state.withLock { !$0.released }
        guard shouldHold else { return }
        await withCheckedContinuation { continuation in
            let resumeNow = state.withLock { s -> Bool in
                if s.released { return true }
                s.heldGenerations.insert(generationID)
                s.waiters[generationID] = continuation
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }

    func releaseAll() {
        let pending = state.withLock { s -> [CheckedContinuation<Void, Never>] in
            s.released = true
            let list = Array(s.waiters.values)
            s.waiters.removeAll()
            s.heldGenerations.removeAll()
            return list
        }
        for c in pending { c.resume() }
    }

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
        await recordAndWaitIfHeld(generationID: generationID)
        return try makeFrame(generationID: generationID).metadata
    }

    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        await recordAndWaitIfHeld(generationID: generationID)
        return try makeFrame(generationID: generationID)
    }

    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        await recordAndWaitIfHeld(generationID: generationID)
        return try makeFrame(generationID: generationID)
    }

    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
        await recordAndWaitIfHeld(generationID: generationID)
        return ArchiveIndexResult(entries: [], hasEncryptedEntries: false)
    }

    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        await recordAndWaitIfHeld(generationID: generationID)
        return try makeFrame(generationID: generationID)
    }

    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        await recordAndWaitIfHeld(generationID: generationID)
        return try makeFrame(generationID: generationID)
    }

    func invalidate() async {}
}

private final class StandingTransportFactory: Sendable {
    private struct State {
        var nextID = 0
        var transports: [StandingTransport] = []
        var calls: [(transportID: Int, generationID: UInt64, at: ContinuousClock.Instant)] = []
    }

    private let state = Mutex(State())
    private let holdFirstGen1: Bool

    init(holdFirstGen1: Bool = true) {
        self.holdFirstGen1 = holdFirstGen1
    }

    func make() -> StandingTransport {
        let id = state.withLock { s -> Int in
            let current = s.nextID
            s.nextID += 1
            return current
        }
        let hold: @Sendable (UInt64) -> Bool
        if holdFirstGen1 && id == 0 {
            hold = { $0 == 1 }
        } else {
            hold = { _ in false }
        }
        let transport = StandingTransport(id: id, holdGeneration: hold, onCall: { [weak self] tID, genID, at in
            guard let self else { return }
            self.state.withLock { $0.calls.append((transportID: tID, generationID: genID, at: at)) }
        })
        state.withLock { $0.transports.append(transport) }
        return transport
    }

    func callTime(generationID: UInt64) -> ContinuousClock.Instant? {
        state.withLock { $0.calls.first(where: { $0.generationID == generationID })?.at }
    }

    func transportCount() -> Int {
        state.withLock { $0.transports.count }
    }

    func releaseAll() {
        let list = state.withLock { $0.transports }
        for t in list { t.releaseAll() }
    }
}

/// `027` T029 (SC-001, SC-002, SC-003, contract C5):
/// A single `40 s` silence test covering:
/// - Input, Cancel, closing, and a new choice take effect within `100 ms` (SC-002),
///   including a silent item from outside and a helper standing still (next picture sent `<= 1 s`, C5).
/// - Folder timeout ends at `30 s ± 1 s`.
/// - 100 tries with folders, archives, pictures, and videos, plus a scrolled grid of silent pictures,
///   with memory growth `<= 10 MB` (10× under sanitizers via `PerfBudget.scaled`) and threads `<= 16` (SC-003).
@Suite("027 Silent volume budgets (T029, SC-001, SC-002, SC-003)", .serialized, .takesTurns)
@MainActor
struct SilentVolumePerfTests {
    /// Physical memory charged to this process (`phys_footprint`), matching Activity Monitor.
    private func footprintBytes() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    /// Number of Mach threads in the current process.
    private func threadCount() -> Int {
        var threads: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        let result = task_threads(mach_task_self_, &threads, &count)
        guard result == KERN_SUCCESS else { return -1 }
        if let threads {
            let size = vm_size_t(Int(count) * MemoryLayout<thread_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: threads), size)
        }
        return Int(count)
    }

    @Test("40 s silence: responsiveness <= 100 ms, C5 helper stall <= 1 s, timeout 30 s ± 1 s, 100 tries + grid <= 10 MB & <= 16 threads")
    func singleFortySecondSilence() async throws {
        let root = try GalleryFixtureBuilder.makeTempRoot("iv-027-silent-perf")
        defer { try? FileManager.default.removeItem(at: root) }

        // Prepare disposable files BEFORE silencing and BEFORE capturing baseline memory.
        let healthyDir = try GalleryFixtureBuilder.makeFolder("healthy", in: root)
        try GalleryFixtureBuilder.pngBytes.write(to: healthyDir.appendingPathComponent("a.png"))
        try GalleryFixtureBuilder.pngBytes.write(to: healthyDir.appendingPathComponent("b.png"))

        let timeoutFolder = try GalleryFixtureBuilder.makeFolder("silent-timeout", in: root)
        let cancelFolder = try GalleryFixtureBuilder.makeFolder("silent-cancel", in: root)
        let closeFolder = try GalleryFixtureBuilder.makeFolder("silent-close", in: root)
        let replaceFolder = try GalleryFixtureBuilder.makeFolder("silent-replace", in: root)
        let outsideFile = root.appendingPathComponent("silent-outside.png")
        try GalleryFixtureBuilder.pngBytes.write(to: outsideFile)

        let stallDir = try GalleryFixtureBuilder.makeFolder("stall", in: root)
        let stallPic1 = stallDir.appendingPathComponent("stall1.png")
        let stallPic2 = stallDir.appendingPathComponent("stall2.png")
        try GalleryFixtureBuilder.pngBytes.write(to: stallPic1)
        try GalleryFixtureBuilder.pngBytes.write(to: stallPic2)
        let stallBookmark = try stallDir.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)

        var silentNames: Set<String> = [
            "silent-timeout",
            "silent-cancel",
            "silent-close",
            "silent-replace",
            "silent-outside.png",
        ]

        var tryFolders: [URL] = []
        var tryArchives: [URL] = []
        var tryPictures: [URL] = []
        var tryVideos: [URL] = []
        for i in 0..<25 {
            let fName = "try-folder-\(i)"
            let aName = "try-archive-\(i).cbz"
            let pName = "try-pic-\(i).png"
            let vName = "try-video-\(i).mp4"
            tryFolders.append(try GalleryFixtureBuilder.makeFolder(fName, in: root))
            let aURL = root.appendingPathComponent(aName)
            try Data([0x50, 0x4B, 0x05, 0x06] + [UInt8](repeating: 0, count: 18)).write(to: aURL)
            tryArchives.append(aURL)
            let pURL = root.appendingPathComponent(pName)
            try GalleryFixtureBuilder.pngBytes.write(to: pURL)
            tryPictures.append(pURL)
            let vURL = root.appendingPathComponent(vName)
            try Data(repeating: 0, count: 64).write(to: vURL)
            tryVideos.append(vURL)
            silentNames.formUnion([fName, aName, pName, vName])
        }

        var gridEntries: [ImageEntry] = []
        let gridFolder = try GalleryFixtureBuilder.makeFolder("silent-grid", in: root)
        for i in 0..<50 {
            let name = String(format: "grid-%03d.png", i)
            let url = gridFolder.appendingPathComponent(name)
            try GalleryFixtureBuilder.pngBytes.write(to: url)
            silentNames.insert(name)
            gridEntries.append(
                ImageEntry(
                    id: url.path,
                    url: url,
                    detectedFormat: .png,
                    fileSizeBytes: Int64(GalleryFixtureBuilder.pngBytes.count)
                )
            )
        }

        let silent = SilentVolume(silentNames)
        let factory = StandingTransportFactory(holdFirstGen1: true)
        defer {
            silent.answer()
            factory.releaseAll()
        }

        let context = ViewerAppContext(
            settingsStore: SettingsStore(fileURL: root.appendingPathComponent("settings.json")),
            locationAccess: silent.access
        )
        let reader = context.placeReader
        let volumes = reader.volumes

        let stallClient = IsolatedDecoderClient(
            timeoutDuration: .seconds(15),
            standingDelay: .seconds(1),
            placeReader: reader,
            transportFactory: { factory.make() },
            bookmarkProvider: { _ in stallBookmark }
        )
        let mainFactory = StandingTransportFactory(holdFirstGen1: false)
        let mainClient = IsolatedDecoderClient(
            timeoutDuration: .seconds(15),
            standingDelay: .seconds(1),
            placeReader: reader,
            transportFactory: { mainFactory.make() },
            bookmarkProvider: { _ in stallBookmark }
        )
        let thumbs = ThumbnailCoordinator(client: mainClient, volumes: volumes)

        let timeoutModel = MacViewerModel(context: context, isolatedDecoderClient: mainClient)
        let workModel = MacViewerModel(context: context, isolatedDecoderClient: mainClient)
        let closeModel = MacViewerModel(context: context, isolatedDecoderClient: mainClient)

        // Warm up healthy folder so baseline memory reflects a running session.
        let healthyOpened = await workModel.openFolderAndWait(url: healthyDir, persistBookmark: false, acquireSecurityScope: false)
        #expect(healthyOpened)
        #expect(workModel.session.entries.count == 2)
        await MainActorProbe.waitForQuiet()

        let baselineBytes = footprintBytes()
        let baselineThreads = threadCount()

        let reactLimit = PerfBudget.scaled(.milliseconds(100))
        let stallLimit = PerfBudget.scaled(.seconds(1))
        let timeoutLower = Duration.seconds(29)
        let timeoutUpper = PerfBudget.scaled(.seconds(31))
        let memoryLimitBytes = PerfBudget.scaled(10_000_000)
        let threadLimit = 16

        // Begin the single 40 s silence window.
        let silenceStart = ContinuousClock.now

        // 1. Start the 30 s folder timeout on timeoutModel (runs concurrently with everything else).
        let timeoutStart = ContinuousClock.now
        _ = timeoutModel.openFolder(url: timeoutFolder, persistBookmark: false, acquireSecurityScope: false)
        #expect(timeoutModel.isOpeningArchive)

        // 2. Contract C5: helper stands still on gen 1; gen 2 must be sent <= 1 s after gen 1 began.
        let stuckTask = Task { try await stallClient.decodeFrame(url: stallPic1, generationID: 1) }
        #expect(await waitUntil(timeout: .seconds(2)) { factory.callTime(generationID: 1) != nil })
        let stuckBegan = try #require(factory.callTime(generationID: 1))
        let nextPicTask = Task { try await stallClient.decodeFrame(url: stallPic2, generationID: 2) }
        stuckTask.cancel()
        #expect(await waitUntil(timeout: .seconds(3)) { factory.callTime(generationID: 2) != nil })
        let nextSentAt = try #require(factory.callTime(generationID: 2))
        let nextPicDelay = stuckBegan.duration(to: nextSentAt)
        PerfBudget.report("C5 next picture sent after helper stalled", nextPicDelay, limit: stallLimit)
        #expect(nextPicDelay <= stallLimit, "next picture delay \(nextPicDelay) exceeded \(stallLimit)")
        _ = try await nextPicTask.value

        // 3. Input while waiting on a silent folder (<= 100 ms).
        _ = workModel.openFolder(url: cancelFolder, persistBookmark: false, acquireSecurityScope: false)
        #expect(workModel.isOpeningArchive)
        let inputStart = ContinuousClock.now
        workModel.nextImage()
        let inputElapsed = inputStart.duration(to: .now)
        PerfBudget.report("input (next image) while silent folder waits", inputElapsed, limit: reactLimit)
        #expect(inputElapsed <= reactLimit)
        #expect(workModel.isOpeningArchive)

        // 4. Cancel takes effect within 100 ms.
        let cancelStart = ContinuousClock.now
        workModel.cancelArchiveOpening()
        let cancelElapsed = cancelStart.duration(to: .now)
        PerfBudget.report("cancel silent folder opening", cancelElapsed, limit: reactLimit)
        #expect(cancelElapsed <= reactLimit)
        #expect(!workModel.isOpeningArchive)

        // 5. New choice ends earlier waiting within 100 ms.
        _ = workModel.openFolder(url: replaceFolder, persistBookmark: false, acquireSecurityScope: false)
        #expect(workModel.isOpeningArchive)
        let replaceStart = ContinuousClock.now
        _ = workModel.openFolder(url: healthyDir, persistBookmark: false, acquireSecurityScope: false)
        let replaceElapsed = replaceStart.duration(to: .now)
        PerfBudget.report("new choice replaces silent folder waiting", replaceElapsed, limit: reactLimit)
        #expect(replaceElapsed <= reactLimit)

        // 6. Silent item from outside (openSelectedURL) takes effect within 100 ms without blocking.
        let outsideBlock = await MainActorProbe.longestBlock {
            workModel.openSelectedURL(outsideFile, acquireSecurityScope: false)
            try? await Task.sleep(for: .milliseconds(50))
        }
        PerfBudget.report("main actor block on silent external item (openSelectedURL)", outsideBlock, limit: reactLimit)
        #expect(outsideBlock <= reactLimit)

        // 7. Closing a tab waiting on a silent folder takes effect within 100 ms.
        _ = closeModel.openFolder(url: closeFolder, persistBookmark: false, acquireSecurityScope: false)
        #expect(closeModel.isOpeningArchive)
        let closeStart = ContinuousClock.now
        closeModel.endSession()
        let closeElapsed = closeStart.duration(to: .now)
        PerfBudget.report("closing tab waiting on silent folder", closeElapsed, limit: reactLimit)
        #expect(closeElapsed <= reactLimit)
        #expect(!closeModel.isOpeningArchive)

        // 8. 100 tries with folders (25), archives (25), pictures (25), and videos (25),
        //    plus a scrolled grid of 50 silent pictures.
        let hundredBlock = await MainActorProbe.longestBlock {
            for i in 0..<25 {
                _ = workModel.openFolder(url: tryFolders[i], persistBookmark: false, acquireSecurityScope: false)
                workModel.cancelArchiveOpening()
                workModel.openArchive(url: tryArchives[i], acquireSecurityScope: false)
                workModel.cancelArchiveOpening()
                workModel.openSelectedURL(tryPictures[i], acquireSecurityScope: false)
                workModel.cancelArchiveOpening()
                workModel.openSelectedURL(tryVideos[i], acquireSecurityScope: false)
                workModel.cancelArchiveOpening()
            }

            // Scrolled grid of 50 silent pictures: request visible window and cancel scrolled-out items.
            for (index, entry) in gridEntries.enumerated() {
                thumbs.requestThumbnail(for: entry, pixelSize: 256, profile: .browser)
                if index >= 10 {
                    thumbs.cancelThumbnail(for: gridEntries[index - 10].id)
                }
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        PerfBudget.report("main actor block during 100 silent tries + scrolled grid", hundredBlock, limit: reactLimit)
        #expect(hundredBlock <= reactLimit)

        // 9. Wait for the 30 s folder timeout on timeoutModel.
        let timedOut = await waitUntil(timeout: .seconds(35)) { !timeoutModel.isOpeningArchive }
        let timeoutElapsed = timeoutStart.duration(to: .now)
        PerfBudget.report("folder timeout elapsed", timeoutElapsed, limit: timeoutUpper)
        #expect(timedOut, "folder opening did not time out within 35 s")
        #expect(timeoutElapsed >= timeoutLower, "folder timed out too early: \(timeoutElapsed)")
        #expect(timeoutElapsed <= timeoutUpper, "folder timed out too late: \(timeoutElapsed)")
        let expectedNoAnswer = String(format: timeoutModel.localized("missing.noAnswer"), timeoutFolder.lastPathComponent)
        #expect(timeoutModel.diagnosticMessage == expectedNoAnswer)

        // 10. Complete the full 40 s silence window.
        let elapsedSoFar = silenceStart.duration(to: .now)
        if elapsedSoFar < .seconds(40) {
            try? await Task.sleep(for: .seconds(40) - elapsedSoFar)
        }

        // Measure memory growth and thread count while silence is still active.
        let finalBytes = footprintBytes()
        let deltaBytes = max(0, finalBytes - baselineBytes)
        let deltaMB = Double(deltaBytes) / 1_000_000.0
        let limitMB = Double(memoryLimitBytes) / 1_000_000.0
        let finalThreads = threadCount()

        PerfBudget.report("memory growth after 100 silent tries + grid", deltaMB, limit: limitMB, unit: "MB")
        PerfBudget.report("threads during 40 s silence (baseline \(baselineThreads))", Double(finalThreads), limit: Double(threadLimit), unit: "threads")

        #expect(deltaBytes <= memoryLimitBytes, "memory grew by \(deltaMB) MB (limit \(limitMB) MB)")
        #expect(finalThreads >= 0 && finalThreads <= threadLimit, "thread count \(finalThreads) exceeded \(threadLimit) (baseline \(baselineThreads))")

        // Release everything cleanly.
        await thumbs.endSession()
        workModel.endSession()
        timeoutModel.endSession()
        silent.answer()
        factory.releaseAll()
        _ = try? await stuckTask.value
    }

    /// Thread-safe manual clock for deterministic file-command timeout measurements.
    private final class ManualClock: MonotonicClock, @unchecked Sendable {
        private let state = Mutex(ContinuousClock.now)

        func now() -> ContinuousClock.Instant {
            state.withLock { $0 }
        }

        func advance(by duration: Duration) {
            state.withLock { $0 = $0.advanced(by: duration) }
        }
    }

    /// Reusable semaphore gate simulating blocking OS filesystem calls.
    private final class BlockingCommandGate: Sendable {
        private let started = DispatchSemaphore(value: 0)
        private let release = DispatchSemaphore(value: 0)

        func enter() {
            started.signal()
            release.wait()
        }

        func waitUntilStarted(count: Int, timeout: DispatchTimeInterval = .seconds(5)) -> Bool {
            for _ in 0..<count {
                if started.wait(timeout: .now() + timeout) != .success {
                    return false
                }
            }
            return true
        }

        func releaseAll(count: Int) {
            for _ in 0..<count {
                release.signal()
            }
        }
    }

    @Test("Saturated silent volume (8 standing calls) leaves healthy volume <= 100 ms (028 T021, SC-003, SC-005)")
    func saturatedSilentVolumeKeepsHealthyVolumeFast() async throws {
        let gate = BlockingCommandGate()
        let executor = FileCommandExecutor(timeout: .milliseconds(50))
        let reactLimit = PerfBudget.scaled(.milliseconds(100))

        // Saturate volume A with 8 standing calls using a short injectable timeout.
        // Detached so the tasks do not wait on @MainActor while we wait on the semaphore.
        let saturatedTasks = (0..<FileCommandExecutor.maxStandingPerVolume).map { _ in
            Task.detached {
                try? await executor.run(volumeKey: "silent-vol-a") { () -> Void in
                    gate.enter()
                }
            }
        }

        #expect(gate.waitUntilStarted(count: FileCommandExecutor.maxStandingPerVolume))
        #expect(executor.standingCount(on: "silent-vol-a") == FileCommandExecutor.maxStandingPerVolume)

        // Ensure the 9th call on saturated volume A fails immediately while calls stand.
        await #expect(throws: FileCommandError.tooManyWaiting) {
            try await executor.run(volumeKey: "silent-vol-a") { 1 }
        }

        // Measure healthy volume B execution while volume A is fully saturated.
        let healthyStart = ContinuousClock.now
        let healthyValue = try await executor.run(volumeKey: "healthy-vol-b") { "ok" }
        let healthyElapsed = healthyStart.duration(to: .now)
        PerfBudget.report("healthy volume response while silent volume saturated", healthyElapsed, limit: reactLimit)

        #expect(healthyValue == "ok")
        #expect(healthyElapsed <= reactLimit, "healthy volume took \(healthyElapsed), limit \(reactLimit)")

        gate.releaseAll(count: FileCommandExecutor.maxStandingPerVolume)
        for task in saturatedTasks {
            await task.value
        }
        #expect(await waitUntil(timeout: .seconds(5)) { executor.totalStandingCount == 0 })
    }

    @Test("Repeated timed-out file commands stay within <= 10 MB memory growth (028 T021, SC-005)")
    func repeatedTimedOutFileCommandsMemoryBudget() async throws {
        let clock = ManualClock()
        let gate = BlockingCommandGate()
        let triggerTimeout = Mutex(false)
        let executor = FileCommandExecutor(
            clock: clock,
            timeout: .seconds(30),
            sleep: { duration in
                if triggerTimeout.withLock({ $0 }) {
                    clock.advance(by: duration)
                } else {
                    try await Task.sleep(for: .seconds(60))
                }
            }
        )

        // Warm up before taking baseline memory footprint.
        let warmup = try await executor.run(volumeKey: "silent-vol-a") { 1 }
        #expect(warmup == 1)
        await MainActorProbe.waitForQuiet()

        triggerTimeout.withLock { $0 = true }
        let baselineBytes = footprintBytes()
        let memoryLimitBytes = PerfBudget.scaled(10_000_000)
        let batchSize = FileCommandExecutor.maxStandingPerVolume
        let batches = 12 // 96 timed-out commands total.

        for _ in 0..<batches {
            for _ in 0..<batchSize {
                await #expect(throws: FileCommandError.timedOutUnverified) {
                    try await executor.run(volumeKey: "silent-vol-a") { () -> Void in
                        gate.enter()
                    }
                }
            }
            #expect(gate.waitUntilStarted(count: batchSize))
            #expect(executor.standingCount(on: "silent-vol-a") == batchSize)

            gate.releaseAll(count: batchSize)
            #expect(await waitUntil(timeout: .seconds(5)) { executor.totalStandingCount == 0 })
        }

        let finalBytes = footprintBytes()
        let deltaBytes = max(0, finalBytes - baselineBytes)
        let deltaMB = Double(deltaBytes) / 1_000_000.0
        let limitMB = Double(memoryLimitBytes) / 1_000_000.0

        PerfBudget.report("memory growth after \(batches * batchSize) timed-out file commands", deltaMB, limit: limitMB, unit: "MB")
        #expect(deltaBytes <= memoryLimitBytes, "memory grew by \(deltaMB) MB (limit \(limitMB) MB)")
        #expect(executor.totalStandingCount == 0)
    }
}
