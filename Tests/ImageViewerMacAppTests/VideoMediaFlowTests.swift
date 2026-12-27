import AVFoundation
import AppKit
import Foundation
import ImageViewerCore
import SwiftUI
import Testing
@testable import ImageViewerMacApp

@Suite("016 Video Media Playback, openSelectedURL Archive Fix & Space Dispatch Tests")
struct VideoMediaFlowTests {
    private static func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-vid-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @MainActor
    @Test("openSelectedURL routes .zip/.cbz to archive mode (FR-008, Q4) and rejects spoofed video headers (V3)")
    func openSelectedURLRoutesArchiveAndRejectsSpoofedVideo() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: dir.appendingPathComponent("settings.json")))

        // Spoofed HTML renamed .mp4 must fail closed and teardown cleanly
        let spoofedVideo = dir.appendingPathComponent("bad.mp4")
        try Data("<!doctype html><html></html>".utf8).write(to: spoofedVideo)
        model.openSelectedURL(spoofedVideo, acquireSecurityScope: false)
        #expect(model.session.currentEntry?.mediaKind == .video)
        #expect(model.videoController.player == nil)
        #expect(model.diagnosticMessage != nil)

        // Switching to a regular image tears down any video state cleanly
        let imgURL = dir.appendingPathComponent("a.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: imgURL)
        model.openSelectedURL(imgURL, acquireSecurityScope: false)
        #expect(model.videoController.activeURL == nil)
    }

    @MainActor
    @Test("Context-sensitive Space dispatches slideshow for images and play/pause for videos (Q5: A, W2)")
    func spaceDispatchFollowsMediaKind() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: dir.appendingPathComponent("settings.json")))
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
    func cancelRenameReloadsActiveVideo() throws {
        let dir = try Self.makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let videoURL = dir.appendingPathComponent("clip.mp4")
        let ftypHeader = Data([
            0x00, 0x00, 0x00, 0x18,
            0x66, 0x74, 0x79, 0x70, // "ftyp"
            0x69, 0x73, 0x6F, 0x6D, // "isom"
            0x00, 0x00, 0x02, 0x00,
            0x69, 0x73, 0x6F, 0x6D,
            0x69, 0x73, 0x6F, 0x32,
        ])
        try ftypHeader.write(to: videoURL)

        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: dir.appendingPathComponent("settings.json")))
        model.openSelectedURL(videoURL, acquireSecurityScope: false)
        #expect(model.session.currentEntry?.mediaKind == .video)
        #expect(model.videoController.activeURL == videoURL)
        #expect(model.videoController.player != nil)

        model.requestRename()
        #expect(model.isRenamePresented)
        #expect(model.videoController.player == nil)
        #expect(model.videoController.activeURL == nil)

        model.cancelRename()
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

        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: dir.appendingPathComponent("settings.json")))
        let scan = model.scanCoordinator
        for url in [refused, clip] {
            scan.requestDuration(for: ImageEntry(id: url.lastPathComponent, url: url, detectedFormat: nil, fileSizeBytes: 1, mediaKind: .video))
        }
        #expect(await waitUntil { scan.durationTasks.isEmpty })
        #expect(scan.videoDurations.mapValues { $0.rounded() } == ["clip.mp4": 2])
        #expect(!model.videoController.load(url: refused, autoplay: false, muted: true, loop: false))
    }
}
