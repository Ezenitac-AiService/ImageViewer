import AVFoundation
import AppKit
import Foundation
import ImageViewerCore
import SwiftUI
import Synchronization
import Testing
@testable import ImageViewerMacApp

@Suite("016/027 Video Media Playback, Async Check, Wish Model & Bounded AVFoundation Tests")
struct VideoMediaFlowTests {
    private static func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-vid-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static let validMP4Header = Data([
        0x00, 0x00, 0x00, 0x18,
        0x66, 0x74, 0x79, 0x70, // "ftyp"
        0x69, 0x73, 0x6F, 0x6D, // "isom"
        0x00, 0x00, 0x02, 0x00,
        0x69, 0x73, 0x6F, 0x6D,
        0x69, 0x73, 0x6F, 0x32,
    ])

    /// Builds a `MacViewerModel` whose `LocationAccess.readLeadingBytes` is controlled by a test hook.
    @MainActor
    private static func makeModel(
        in dir: URL,
        locations: LocationAccess = .direct
    ) -> MacViewerModel {
        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings-\(UUID().uuidString).json"))
        let context = ViewerAppContext(settingsStore: store, access: FolderAccessRegistry(), locationAccess: locations)
        return MacViewerModel(context: context)
    }

    /// Creates a `LocationAccess` that gates `readLeadingBytes` calls behind a manual release closure.
    private final class ReadLeadingGate: Sendable {
        struct Pending {
            let path: String
            let resume: @Sendable (Result<Data, DiskReadingError>) -> Void
        }
        private let pending = Mutex<[Pending]>([])

        var count: Int { pending.withLock { $0.count } }

        func enqueue(path: String, completion: @escaping @Sendable (Result<Data, DiskReadingError>) -> Void) {
            pending.withLock { $0.append(Pending(path: path, resume: completion)) }
        }

        func answerAll(_ result: Result<Data, DiskReadingError>) {
            let items = pending.withLock { list -> [Pending] in
                let copy = list
                list.removeAll()
                return copy
            }
            for item in items {
                item.resume(result)
            }
        }

        func answerFirst(_ result: Result<Data, DiskReadingError>) -> Bool {
            let item = pending.withLock { list -> Pending? in
                guard !list.isEmpty else { return nil }
                return list.removeFirst()
            }
            item?.resume(result)
            return item != nil
        }

        func makeAccess() -> LocationAccess {
            var access = LocationAccess.direct
            access.plainBookmark = { _ in Data([0x01]) }
            access.readLeadingBytes = { _, path, _, completion in
                self.enqueue(path: path, completion: completion)
            }
            return access
        }
    }

    // MARK: - Existing tests (updated for async video check)

    @MainActor
    @Test("openSelectedURL routes .zip/.cbz to archive mode (FR-008, Q4) and rejects spoofed video headers (V3)")
    func openSelectedURLRoutesArchiveAndRejectsSpoofedVideo() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = Self.makeModel(in: dir)

        // Spoofed HTML renamed .mp4 must fail closed and teardown cleanly
        let spoofedVideo = dir.appendingPathComponent("bad.mp4")
        try Data("<!doctype html><html></html>".utf8).write(to: spoofedVideo)
        model.openSelectedURL(spoofedVideo, acquireSecurityScope: false)
        #expect(await waitUntil { model.session.currentEntry != nil })
        _ = await model.waitForVideoCheck()
        #expect(model.session.currentEntry?.mediaKind == .video)
        #expect(model.videoController.player == nil)
        #expect(model.diagnosticMessage != nil)

        // Switching to a regular image tears down any video state cleanly
        let imgURL = dir.appendingPathComponent("a.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: imgURL)
        model.openSelectedURL(imgURL, acquireSecurityScope: false)
        #expect(await waitUntil { model.session.currentEntry?.id == "a.png" })
        #expect(model.videoController.activeURL == nil)
    }

    @MainActor
    @Test("Context-sensitive Space dispatches slideshow for images and play/pause for videos (Q5: A, W2)")
    func spaceDispatchFollowsMediaKind() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = Self.makeModel(in: dir)
        let img1 = ImageEntry(id: "1.png", url: dir.appendingPathComponent("1.png"), detectedFormat: .png, fileSizeBytes: 1)
        let img2 = ImageEntry(id: "2.png", url: dir.appendingPathComponent("2.png"), detectedFormat: .png, fileSizeBytes: 1)
        model.session = ViewerSession(
            accessMode: .folder(rootURL: dir, bookmarkState: .none),
            entries: [img1, img2],
            currentIndex: 0
        )

        model.toggleSpaceAction()
        #expect(model.session.isSlideshowActive)
        model.toggleSpaceAction()
        #expect(!model.session.isSlideshowActive)

        // Video entry: Space does NOT toggle slideshow
        let vid = ImageEntry(id: "clip.mp4", url: dir.appendingPathComponent("clip.mp4"), detectedFormat: nil, fileSizeBytes: 1, mediaKind: .video)
        model.session = ViewerSession(
            accessMode: .folder(rootURL: dir, bookmarkState: .none),
            entries: [vid, img1],
            currentIndex: 0
        )
        model.toggleSpaceAction()
        #expect(!model.session.isSlideshowActive)
    }

    @MainActor
    @Test("VideoCanvasView NSHostingView layout bounds fit cleanly")
    func videoCanvasLayoutBounds() {
        let view = VideoCanvasView(player: nil)
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 360)
        host.layoutSubtreeIfNeeded()
        #expect(host.bounds.width == 640)
        #expect(host.bounds.height == 360)
    }

    @MainActor
    @Test("Cancelling rename reloads active video instead of leaving it torn down (O2)")
    func cancelRenameReloadsActiveVideo() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let videoURL = dir.appendingPathComponent("clip.mp4")
        try Self.validMP4Header.write(to: videoURL)

        let model = Self.makeModel(in: dir)
        model.openSelectedURL(videoURL, acquireSecurityScope: false)
        _ = await model.waitForVideoPlayer()
        #expect(model.session.currentEntry?.mediaKind == .video)
        #expect(model.videoController.activeURL == videoURL)
        #expect(model.videoController.player != nil)

        model.requestRename()
        #expect(model.isRenamePresented)
        #expect(model.videoController.player == nil)
        #expect(model.videoController.activeURL == nil)

        model.cancelRename()
        _ = await model.waitForVideoPlayer()
        #expect(!model.isRenamePresented)
        #expect(model.videoController.activeURL == videoURL)
        #expect(model.videoController.player != nil)
    }

    enum Refused: CaseIterable { case textFile, otherBrand, link }

    @MainActor
    @Test("A file that would not play as a video gets no length either (V3)", arguments: Refused.allCases)
    func noLengthForRefusedFile(kind: Refused) async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let clip = try await GalleryFixtureBuilder.writeClip("clip.mp4", in: dir, frames: 60)
        let refused = dir.appendingPathComponent("refused.mp4")
        switch kind {
        case .textFile:
            try Data("<!doctype html><html></html>".utf8).write(to: refused)
        case .otherBrand:
            var bytes = try Data(contentsOf: clip)
            bytes.replaceSubrange(8..<12, with: Data("XXXX".utf8))
            try bytes.write(to: refused)
        case .link:
            try FileManager.default.createSymbolicLink(at: refused, withDestinationURL: clip)
        }
        if kind != .textFile {
            // macOS alone would read it, so only the check of the app keeps the length away.
            #expect(try await AVURLAsset(url: refused).load(.duration).seconds.rounded() == 2)
        }

        let model = Self.makeModel(in: dir)
        let scan = model.scanCoordinator
        for url in [refused, clip] {
            scan.requestDuration(for: ImageEntry(id: url.lastPathComponent, url: url, detectedFormat: nil, fileSizeBytes: 1, mediaKind: .video))
        }
        #expect(await waitUntil { scan.durationTasks.isEmpty })
        #expect(scan.videoDurations.mapValues { $0.rounded() } == ["clip.mp4": 2])

        // `T026`: updated expectation — async check ends with a refusal and no player is made.
        let resultBox = Mutex<Result<Void, ViewerError>?>(nil)
        model.videoController.load(
            url: refused,
            autoplay: false,
            muted: true,
            loop: false,
            placeReader: model.context.placeReader
        ) { result in
            resultBox.withLock { $0 = result }
        }
        #expect(await model.waitForVideoCheck())
        let outcome = resultBox.withLock { $0 }
        guard case .failure = outcome else {
            Issue.record("Expected refused file check to fail, got \(String(describing: outcome))")
            return
        }
        #expect(model.videoController.player == nil)
    }

    // MARK: - 027 T026: Silent volume, late answer, wish preservation & error mapping

    @MainActor
    @Test("Silent video holds nothing, next choice shows immediately, late answer starts no player (T026)")
    func silentVideoHoldsNothingAndIgnoresLateAnswer() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let gate = ReadLeadingGate()
        let model = Self.makeModel(in: dir, locations: gate.makeAccess())
        let slowVideo = dir.appendingPathComponent("slow.mp4")
        let img = dir.appendingPathComponent("next.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: img)

        model.session = ViewerSession(
            accessMode: .folder(rootURL: dir, bookmarkState: .none),
            entries: [
                ImageEntry(id: "slow.mp4", url: slowVideo, detectedFormat: nil, fileSizeBytes: 1, mediaKind: .video),
                ImageEntry(id: "next.png", url: img, detectedFormat: .png, fileSizeBytes: 1),
            ],
            currentIndex: 0
        )

        // Trigger async check for slow video; must return immediately without blocking main actor.
        model.scheduleDecode(url: slowVideo, isSlideshowAdvance: false)
        #expect(model.videoController.isChecking)
        #expect(model.videoController.player == nil)
        #expect(await waitUntil { gate.count == 1 })

        // Move to next entry immediately while video check is still hung.
        model.selectEntry(at: 1)
        #expect(model.session.currentEntry?.id == "next.png")
        #expect(!model.videoController.isChecking)

        // Late answer for the old video arrives; must NOT create a player.
        gate.answerAll(.success(Self.validMP4Header))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(model.videoController.player == nil)
        #expect(model.videoController.activeURL == nil)
    }

    @MainActor
    @Test("Silent video thumbnails and durations hold nothing with more videos than cores (T026)")
    func silentThumbnailsAndDurationsDoNotBlock() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let gate = ReadLeadingGate()
        let model = Self.makeModel(in: dir, locations: gate.makeAccess())
        let count = max(12, ProcessInfo.processInfo.activeProcessorCount + 4)

        for i in 0..<count {
            let url = dir.appendingPathComponent("clip-\(i).mp4")
            let entry = ImageEntry(id: url.lastPathComponent, url: url, detectedFormat: nil, fileSizeBytes: 1, mediaKind: .video)
            model.scanCoordinator.requestDuration(for: entry)
            model.thumbnailCoordinator.requestThumbnail(for: entry)
        }

        // Cooperative pool must remain responsive even while > cores checks are suspended.
        let ping = await Task.detached { 42 }.value
        #expect(ping == 42)
        #expect(await waitUntil { gate.count >= 2 })

        // Cancel everything and release the gate so no background threads leak.
        model.thumbnailCoordinator.cancelAll()
        model.scanCoordinator.reset()
        gate.answerAll(.failure(.readFailed))
    }

    @Test("AVFoundation concurrency gate never exceeds 8 concurrent operations even after cancellation (T026)")
    func avFoundationGateBoundedEvenAfterCancel() async throws {
        let gate = VideoReadingGate(maxConcurrent: 8)
        let active = Mutex<Int>(0)
        let peak = Mutex<Int>(0)
        let released = Mutex<Bool>(false)

        var waiters: [Task<Int?, Never>] = []
        for i in 0..<20 {
            waiters.append(Task {
                await gate.run { () async -> Int in
                    let now = active.withLock { count -> Int in
                        count += 1
                        return count
                    }
                    peak.withLock { if now > $0 { $0 = now } }
                    while !released.withLock({ $0 }) {
                        try? await Task.sleep(for: .milliseconds(5))
                    }
                    active.withLock { $0 -= 1 }
                    return i
                }
            })
        }

        #expect(await waitUntil { gate.activeCount == 8 && gate.queuedCount == 12 })

        // Cancel all callers; active slots MUST remain bounded at 8 until work returns,
        // and queued waiters must leave the queue immediately.
        for task in waiters { task.cancel() }
        #expect(await waitUntil { gate.queuedCount == 0 })
        #expect(gate.activeCount == 8)
        #expect(peak.withLock { $0 } <= 8)

        released.withLock { $0 = true }
        #expect(await waitUntil { gate.activeCount == 0 })
        #expect(peak.withLock { $0 } == 8)
    }

    @MainActor
    @Test("Hiding and showing tab while video checks keeps position/playing and defers player creation (T026)")
    func hideShowTabWhileCheckingDefersPlayer() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let gate = ReadLeadingGate()
        let model = Self.makeModel(in: dir, locations: gate.makeAccess())
        let videoURL = dir.appendingPathComponent("deferred.mp4")
        model.settings.videoAutoplayEnabled = true

        model.openSingleVideo(url: videoURL)
        #expect(model.videoController.isChecking)
        #expect(await waitUntil { gate.count == 1 })

        model.hideTab()
        // Check finishes while tab is hidden -> MUST NOT create AVQueuePlayer.
        gate.answerAll(.success(Self.validMP4Header))
        #expect(await model.waitForVideoCheck())
        #expect(model.videoController.player == nil)
        #expect(model.videoController.hasPendingVideo(for: videoURL))

        // Showing the tab now creates the player and preserves playing wish.
        model.showTab()
        #expect(model.videoController.player != nil)
        #expect(model.videoController.isPlaying)
        #expect(model.videoController.activeURL == videoURL)
    }

    @MainActor
    @Test("Space toggles desired playing state while video check is in flight (T026)")
    func spaceTogglesWishWhileChecking() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let gate = ReadLeadingGate()
        let model = Self.makeModel(in: dir, locations: gate.makeAccess())
        let videoURL = dir.appendingPathComponent("space.mp4")
        model.settings.videoAutoplayEnabled = true

        model.openSingleVideo(url: videoURL)
        #expect(model.videoController.isChecking)
        #expect(model.videoController.desiredPlaying)
        #expect(await waitUntil { gate.count == 1 })

        // Press Space while still checking -> wish flips to paused.
        model.toggleSpaceAction()
        #expect(!model.videoController.desiredPlaying)
        #expect(!model.videoController.isPlaying)

        gate.answerAll(.success(Self.validMP4Header))
        #expect(await model.waitForVideoPlayer())
        #expect(!model.videoController.isPlaying)
    }

    @MainActor
    @Test("Prompt opening while video checks keeps it from playing (T026)")
    func promptPreventsPlayingWhenCheckCompletes() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let gate = ReadLeadingGate()
        let model = Self.makeModel(in: dir, locations: gate.makeAccess())
        let videoURL = dir.appendingPathComponent("prompt.mp4")
        model.settings.videoAutoplayEnabled = true

        model.openSingleVideo(url: videoURL)
        #expect(model.videoController.isChecking)
        #expect(await waitUntil { gate.count == 1 })

        model.makeWayForPrompt()
        #expect(!model.videoController.desiredPlaying)

        gate.answerAll(.success(Self.validMP4Header))
        #expect(await model.waitForVideoPlayer())
        #expect(!model.videoController.isPlaying)
    }

    @MainActor
    @Test("Cancel of opening while video check runs does not start a second loading (T026)")
    func cancelOpeningWhileCheckingDoesNotDoubleLoad() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let gate = ReadLeadingGate()
        let model = Self.makeModel(in: dir, locations: gate.makeAccess())
        let videoURL = dir.appendingPathComponent("clip.mp4")

        model.openSingleVideo(url: videoURL)
        #expect(model.videoController.isChecking)
        #expect(await waitUntil { gate.count == 1 })

        model.restoreTornDownVideoIfCurrent(videoURL.lastPathComponent)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(gate.count == 1)

        gate.answerAll(.success(Self.validMP4Header))
        _ = await model.waitForVideoPlayer()
    }

    @MainActor
    @Test("Rename and Move to Trash cancel an in-flight video check, show no player behind prompt, and restore on cancel (T026)")
    func renameAndTrashCancelInFlightCheckAndRestore() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let gate = ReadLeadingGate()
        let model = Self.makeModel(in: dir, locations: gate.makeAccess())
        let videoURL = dir.appendingPathComponent("clip.mp4")
        try Self.validMP4Header.write(to: videoURL)

        // 1. Rename
        model.openSingleVideo(url: videoURL)
        #expect(model.videoController.isChecking)
        #expect(await waitUntil { gate.count == 1 })

        model.requestRename()
        #expect(model.isRenamePresented)
        #expect(!model.videoController.isChecking)
        #expect(model.videoController.player == nil)

        // Old check finishes while Rename is open -> NO player appears under prompt.
        _ = gate.answerFirst(.success(Self.validMP4Header))
        try? await Task.sleep(for: .milliseconds(40))
        #expect(model.videoController.player == nil)

        model.cancelRename()
        #expect(!model.isRenamePresented)
        #expect(await waitUntil { gate.count == 1 })
        _ = gate.answerFirst(.success(Self.validMP4Header))
        #expect(await model.waitForVideoPlayer())
        #expect(model.videoController.player != nil)

        // 2. Move to Trash
        model.settings.confirmBeforeTrash = true
        model.openSingleVideo(url: videoURL)
        #expect(model.videoController.isChecking)
        #expect(await waitUntil { gate.count == 1 })

        model.requestMoveToTrash()
        #expect(model.trashConfirmation != nil)
        #expect(!model.videoController.isChecking)
        #expect(model.videoController.player == nil)

        _ = gate.answerFirst(.success(Self.validMP4Header))
        try? await Task.sleep(for: .milliseconds(40))
        #expect(model.videoController.player == nil)

        model.cancelTrashConfirmation()
        #expect(model.trashConfirmation == nil)
        #expect(await waitUntil { gate.count == 1 })
        _ = gate.answerFirst(.success(Self.validMP4Header))
        #expect(await model.waitForVideoPlayer())
        #expect(model.videoController.player != nil)
    }

    @MainActor
    @Test("Unreadable video reports fileReadFailed and denied video reports sandboxAccessDenied, never videoUnsupported (T026)")
    func errorMessagesDistinguishReadAndPermissionErrors() async throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let gate = ReadLeadingGate()
        let model = Self.makeModel(in: dir, locations: gate.makeAccess())
        let videoURL = dir.appendingPathComponent("clip.mp4")

        // Unreadable -> fileReadFailed
        model.openSingleVideo(url: videoURL)
        #expect(await waitUntil { gate.count == 1 })
        _ = gate.answerFirst(.failure(.readFailed))
        #expect(await model.waitForVideoCheck())
        #expect(model.videoController.player == nil)
        #expect(model.diagnostic == .error(.fileReadFailed))
        #expect(model.diagnostic != .key("error.videoUnsupported"))

        // Missing permission -> sandboxAccessDenied
        model.openSingleVideo(url: videoURL)
        #expect(await waitUntil { gate.count == 1 })
        _ = gate.answerFirst(.failure(.accessDenied))
        #expect(await model.waitForVideoCheck())
        #expect(model.videoController.player == nil)
        #expect(model.diagnostic == .error(.sandboxAccessDenied))
        #expect(model.diagnostic != .key("error.videoUnsupported"))
    }
}
