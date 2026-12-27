import AppKit
import CoreVideo
import Foundation
import IOSurface
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// Decode transport whose replies are released by the test. Like the live XPC transport, a pending
/// call ignores task cancellation, and `invalidate()` fails every pending call with `.helperCrashed`.
private final class GatedTransport: DecoderXPCTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [(id: UInt64, continuation: CheckedContinuation<IsolatedDecodedFrame, Error>)] = []
    private var _invalidateCount = 0
    private var _paths: [String] = []

    var waitingIDs: [UInt64] { lock.withLock { waiting.map(\.id) } }
    var invalidateCount: Int { lock.withLock { _invalidateCount } }
    /// `folder/file` of every decoded file, resolved from the descriptor the helper received.
    var paths: [String] { lock.withLock { _paths } }
    func forgetPaths() { lock.withLock { _paths = [] } }

    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        _ = fcntl(fileHandle.fileDescriptor, F_GETPATH, &buffer)
        let path = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            .split(separator: "/").suffix(2).joined(separator: "/")
        return try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                _paths.append(path)
                waiting.append((generationID, continuation))
            }
        }
    }

    func release(_ id: UInt64) throws {
        let frame = try Self.makeFrame(generationID: id)
        let match = lock.withLock { () -> CheckedContinuation<IsolatedDecodedFrame, Error>? in
            guard let index = waiting.firstIndex(where: { $0.id == id }) else { return nil }
            return waiting.remove(at: index).continuation
        }
        match?.resume(returning: frame)
    }

    func releaseAll() throws {
        for id in waitingIDs { try release(id) }
    }

    func invalidate() async {
        let dropped = lock.withLock {
            _invalidateCount += 1
            defer { waiting.removeAll() }
            return waiting
        }
        for call in dropped { call.continuation.resume(throwing: ViewerError.helperCrashed) }
    }

    func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata {
        throw ViewerError.decodeFailed
    }

    func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.decodeFailed
    }

    func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult {
        throw ViewerError.decodeFailed
    }

    func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.decodeFailed
    }

    func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        throw ViewerError.decodeFailed
    }

    private static func makeFrame(generationID: UInt64) throws -> IsolatedDecodedFrame {
        let properties: [IOSurfacePropertyKey: Any] = [
            .width: 16, .height: 16, .pixelFormat: kCVPixelFormatType_32BGRA, .bytesPerElement: 4,
        ]
        guard let surface = IOSurface(properties: properties) else { throw ViewerError.decodeFailed }
        return IsolatedDecodedFrame(surface: surface, metadata: DecodedFrameMetadata(
            generationID: generationID,
            format: .png,
            pixelWidth: 16,
            pixelHeight: 16,
            frameCount: 1,
            fileSizeBytes: 4,
            exifOrientation: .up,
            frameDurationSeconds: 0.1,
            colorSpace: ColorSpacePayload(canonicalName: "kCGColorSpaceSRGB", iccProfileData: nil),
            declaredPixelFormat: .bgra8
        ))
    }
}

@Suite("Thumbnail cancel-then-re-request regressions", .serialized)
@MainActor
struct ThumbnailCancellationTests {
    private struct Fixture {
        let dir: URL
        let entries: [ImageEntry]
        let transport = GatedTransport()
        let client: IsolatedDecoderClient
        let coordinator: ThumbnailCoordinator

        @MainActor
        init(count: Int) throws {
            dir = FileManager.default.temporaryDirectory.appendingPathComponent("thumb-cancel-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var made: [ImageEntry] = []
            for index in 1...count {
                let url = dir.appendingPathComponent("\(index).png")
                try Data([0x89, 0x50, 0x4E, 0x47]).write(to: url)
                made.append(ImageEntry(id: "\(index).png", url: url, detectedFormat: .png, fileSizeBytes: 4))
            }
            entries = made
            let transport = self.transport
            client = IsolatedDecoderClient(timeoutDuration: .seconds(30)) { transport }
            coordinator = ThumbnailCoordinator(client: client)
        }

        func cleanUp() { try? FileManager.default.removeItem(at: dir) }
    }

    /// Polls a condition; the gate, not the clock, decides the order of events.
    private func waitUntil(_ what: Comment, _ condition: () -> Bool) async throws {
        // Long, because on a CI runner the other suites can keep the main actor busy for many seconds.
        let deadline = ContinuousClock.now + .seconds(60)
        while ContinuousClock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("timed out: \(what)")
    }

    /// Lets tasks that were just resumed run to their end.
    private func settle() async throws { try await Task.sleep(for: .milliseconds(40)) }

    @Test("Cancelling one decode keeps the helper alive and does not fail another decode")
    func cancelledDecodeKeepsSharedTransport() async throws {
        let f = try Fixture(count: 2)
        defer { f.cleanUp() }
        let client = f.client
        let (first, second) = (f.entries[0].url, f.entries[1].url)
        let cancelled = Task { try await client.decodeThumbnail(url: first, generationID: 1) }
        let survivor = Task { try await client.decodeThumbnail(url: second, generationID: 2) }
        try await waitUntil("both calls pending") { f.transport.waitingIDs.count == 2 }

        cancelled.cancel()
        try await settle()
        try f.transport.release(1)
        // On a busy machine the reply can win the race against the cancellation; both ends are fine.
        // Any other error fails the test.
        do { _ = try await cancelled.value } catch is CancellationError {}
        #expect(f.transport.invalidateCount == 0)

        try f.transport.release(2)
        let frame = try await survivor.value
        #expect(frame.metadata.generationID == 2)
    }

    @Test("A cancelled decode that ends late cannot touch the new request for the same entry")
    func staleTaskCannotTouchNewRequest() async throws {
        let f = try Fixture(count: 1)
        defer { f.cleanUp() }
        let entry = f.entries[0]
        f.coordinator.requestThumbnail(for: entry)
        try await waitUntil("old call pending") { f.transport.waitingIDs == [1] }
        f.coordinator.resetForNewSession()
        f.coordinator.requestThumbnail(for: entry)
        try await waitUntil("new call pending") { f.transport.waitingIDs == [1, 2] }

        try f.transport.release(1)
        try await settle()
        #expect(f.coordinator.activeVisibleCount == 1)
        #expect(f.coordinator.states[entry.id] == .loading)

        try f.transport.release(2)
        try await waitUntil("ready") { f.coordinator.states[entry.id] == .ready }
        #expect(f.coordinator.images[entry.id] != nil)
    }

    @Test("One card disappearing keeps the request another card for the same entry still needs")
    func disappearingCardKeepsOtherCardsRequest() async throws {
        let f = try Fixture(count: 1)
        defer { f.cleanUp() }
        let entry = f.entries[0]
        let (browserCard, stripCard) = (UUID(), UUID())
        f.coordinator.requestThumbnail(for: entry, pixelSize: 320, profile: .browser, owner: browserCard)
        f.coordinator.requestThumbnail(for: entry, pixelSize: 160, profile: .strip, owner: stripCard)
        f.coordinator.cancelThumbnail(for: entry.id, owner: browserCard)
        #expect(f.coordinator.activeVisibleCount == 1)

        // A card of an earlier session disappearing late changes nothing either.
        f.coordinator.cancelThumbnail(for: entry.id, owner: UUID())
        #expect(f.coordinator.activeVisibleCount == 1)

        f.coordinator.cancelThumbnail(for: entry.id, owner: stripCard)
        #expect(f.coordinator.activeVisibleCount == 0)
        #expect(f.coordinator.states[entry.id] == .idle)
    }

    @Test("Cancelling an idle prefetch marks no valid file as failed")
    func cancelledPrefetchIsNotAFailure() async throws {
        let f = try Fixture(count: 3)
        defer { f.cleanUp() }
        f.coordinator.scheduleIdlePrefetch(entries: f.entries, currentIndex: 0)
        try await waitUntil("prefetch pending") { f.transport.waitingIDs == [1] }
        f.coordinator.scheduleIdlePrefetch(entries: f.entries, currentIndex: nil)
        try f.transport.release(1)
        try await settle()
        #expect(!f.coordinator.states.values.contains(.failedPlaceholder))
        #expect(f.transport.invalidateCount == 0)
    }

    /// Hosts a real view in an ordered-out window so SwiftUI runs `onAppear` / `onDisappear`.
    private func host(_ view: some View) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.layoutIfNeeded()
        return window
    }

    private func model(for f: Fixture) -> MacViewerModel {
        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: f.dir.appendingPathComponent("settings.json")))
        model.session = ViewerSession(
            accessMode: .folder(rootURL: f.dir, bookmarkState: .active), entries: f.entries, currentIndex: 0
        )
        return model
    }

    @Test("Cards that stay on screen across a session reset are requested again", arguments: [true, false])
    func visibleCardsReloadAfterReset(browser: Bool) async throws {
        let f = try Fixture(count: 3)
        defer { f.cleanUp() }
        let model = model(for: f)
        let window = browser
            ? host(ThumbnailBrowserView(model: model, coordinator: f.coordinator))
            : host(ThumbnailStripView(model: model, coordinator: f.coordinator))
        defer { window.close() }

        func loadAll(_ what: Comment) async throws {
            try await waitUntil(what) {
                window.layoutIfNeeded()
                try? f.transport.releaseAll()
                return f.entries.allSatisfy { f.coordinator.images[$0.id] != nil }
            }
        }
        try await loadAll("first load")
        for _ in 0..<3 {
            f.coordinator.resetForNewSession()
            try await loadAll("load after reset")
        }
        #expect(f.entries.allSatisfy { f.coordinator.states[$0.id] == .ready })
    }

    @Test("Cards purged by a batch and restored by Undo load again", arguments: [true, false])
    func purgedCardsReloadAfterUndo(browser: Bool) async throws {
        let f = try Fixture(count: 4)
        defer { f.cleanUp() }
        let model = model(for: f)
        let window = browser
            ? host(ThumbnailBrowserView(model: model, coordinator: f.coordinator))
            : host(ThumbnailStripView(model: model, coordinator: f.coordinator))
        defer { window.close() }
        func loadAll(_ what: Comment, _ entries: [ImageEntry]) async throws {
            try await waitUntil(what) {
                window.layoutIfNeeded()
                try? f.transport.releaseAll()
                return entries.allSatisfy { f.coordinator.states[$0.id] == .ready }
            }
        }
        for _ in 0..<3 {
            // Purge while decodes are still running, as a batch Trash right after opening does.
            try await waitUntil("decodes pending") { window.layoutIfNeeded(); return !f.transport.waitingIDs.isEmpty }
            let moved = Array(f.entries.prefix(3))
            f.coordinator.purgeThumbnails(for: Set(moved.map(\.id)))
            model.session.removeEntries(ids: Set(moved.map(\.id)))
            try await loadAll("remaining card", [f.entries[3]])
            model.session.insertRestoredEntries(moved.enumerated().map { (entry: $0.element, index: $0.offset) })
            try await loadAll("restored cards", f.entries)
            #expect(!f.coordinator.states.values.contains(.failedPlaceholder))
            f.coordinator.resetForNewSession()
        }
    }

    @Test("Sibling folders with equal file names each decode their own files", arguments: [true, false])
    func siblingFoldersWithEqualNames(browser: Bool) async throws {
        let f = try Fixture(count: 1)
        defer { f.cleanUp() }
        let png = try Data(contentsOf: f.entries[0].url)
        for folder in ["C", "D"] {
            let dir = f.dir.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for name in ["1.png", "2.png"] { try png.write(to: dir.appendingPathComponent(name)) }
        }
        let model = MacViewerModel(settingsStore: SettingsStore(fileURL: f.dir.appendingPathComponent("settings.json")))
        let folderC = f.dir.appendingPathComponent("C")
        let folderD = f.dir.appendingPathComponent("D")
        model.session = ViewerSession(accessMode: .folder(rootURL: folderC, bookmarkState: .active), entries: Self.entries(in: folderC), currentIndex: 0)
        let window = browser
            ? host(ThumbnailBrowserView(model: model, coordinator: f.coordinator))
            : host(ThumbnailStripView(model: model, coordinator: f.coordinator))
        defer { window.close() }
        func loadAll(_ what: Comment) async throws {
            try await waitUntil(what) {
                window.layoutIfNeeded()
                try? f.transport.releaseAll()
                return ["1.png", "2.png"].allSatisfy { f.coordinator.images[$0] != nil }
            }
        }
        try await loadAll("folder C")
        f.transport.forgetPaths()
        model.session = ViewerSession(accessMode: .folder(rootURL: folderD, bookmarkState: .active), entries: Self.entries(in: folderD), currentIndex: 0)
        f.coordinator.resetForNewSession()
        try await loadAll("folder D")
        #expect(Set(f.transport.paths) == ["D/1.png", "D/2.png"])
    }

    @Test("A recursive listing shows and purges equal file names separately", arguments: [ThumbnailCacheProfile.strip, .browser])
    func recursiveListingWithEqualNames(profile: ThumbnailCacheProfile) async throws {
        let f = try Fixture(count: 1)
        defer { f.cleanUp() }
        let png = try Data(contentsOf: f.entries[0].url)
        try FileManager.default.removeItem(at: f.entries[0].url)
        for folder in ["C", "D"] {
            let dir = f.dir.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try png.write(to: dir.appendingPathComponent("1.png"))
        }
        let entries = try DirectoryEnumerator().enumerateImages(in: f.dir, sortMode: .windowsCompatible, recursive: true)
        try #require(entries.map(\.id) == ["C/1.png", "D/1.png"])
        let coordinator = f.coordinator
        func load(_ entry: ImageEntry) async throws {
            coordinator.requestThumbnail(for: entry, pixelSize: 160, profile: profile)
            try await waitUntil("\(entry.id) ready") {
                try? f.transport.releaseAll()
                return coordinator.states[entry.id] == .ready && coordinator.activeVisibleCount == 0
            }
        }

        // One after the other, so the second request finds the first thumbnail already cached.
        for entry in entries { try await load(entry) }
        #expect(f.transport.paths == ["C/1.png", "D/1.png"])
        let images = entries.map { coordinator.images[$0.id] }
        #expect(images[0] !== images[1])

        // Purging one entry, alone or in a batch, drops only that entry's cached thumbnail.
        for purge in [{ coordinator.purgeThumbnail(for: "C/1.png") }, { coordinator.purgeThumbnails(for: ["C/1.png"]) }] {
            f.transport.forgetPaths()
            purge()
            for entry in entries { try await load(entry) }
            #expect(f.transport.paths == ["C/1.png"])
            #expect(coordinator.images["D/1.png"] === images[1])
        }
    }

    @Test("Folders with different file names each decode their own files, through repeated changes", arguments: [true, false])
    func repeatedFolderChanges(browser: Bool) async throws {
        let f = try Fixture(count: 5)
        defer { f.cleanUp() }
        var folders: [[ImageEntry]] = []
        for (folder, count) in [("A", 4), ("B", 3)] {
            let dir = f.dir.appendingPathComponent(folder)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            folders.append(try (1...count).map { index in
                let name = "\(folder.lowercased())\(index).png"
                let url = dir.appendingPathComponent(name)
                try Data([0x89, 0x50, 0x4E, 0x47]).write(to: url)
                return ImageEntry(id: name, url: url, detectedFormat: .png, fileSizeBytes: 4)
            })
        }
        let model = model(for: f)
        let window = browser
            ? host(ThumbnailBrowserView(model: model, coordinator: f.coordinator))
            : host(ThumbnailStripView(model: model, coordinator: f.coordinator))
        defer { window.close() }
        for step in 0..<6 {
            let entries = folders[step % 2]
            f.transport.forgetPaths()
            model.session = ViewerSession(accessMode: .folder(rootURL: f.dir, bookmarkState: .active), entries: entries, currentIndex: 0)
            f.coordinator.resetForNewSession()
            try await waitUntil("step \(step)") {
                window.layoutIfNeeded()
                try? f.transport.releaseAll()
                return entries.allSatisfy { f.coordinator.images[$0.id] != nil }
            }
            #expect(Set(f.coordinator.images.keys) == Set(entries.map(\.id)))
        }
    }

    private static func entries(in folder: URL) -> [ImageEntry] {
        ["1.png", "2.png"].map { ImageEntry(id: $0, url: folder.appendingPathComponent($0), detectedFormat: .png, fileSizeBytes: 4) }
    }

    @Test("Submitting archive password clears failed thumbnails and re-decodes them (O8)")
    func submitArchivePasswordRetriesFailedThumbnails() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-thumb-pw-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let archiveURL = dir.appendingPathComponent("locked.zip")
        try Data("PK\u{03}\u{04}".utf8).write(to: archiveURL)
        let desc = ArchiveEntryDescriptor(
            id: "01.png",
            displayName: "01.png",
            localHeaderOffset: 0,
            compressedSize: 4,
            uncompressedSize: 4,
            compressionMethod: 0,
            generalPurposeFlags: 1,
            crc32: 0,
            isEncrypted: true
        )
        let entry = ImageEntry(
            id: "01.png",
            url: archiveURL,
            detectedFormat: .png,
            fileSizeBytes: 4,
            archiveDescriptor: desc
        )

        final class PasswordArchiveTransport: DecoderXPCTransport, @unchecked Sendable {
            func decodeArchiveThumbnail(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
                guard passwordData == Data("secret".utf8) else {
                    throw ViewerError.decodeFailed
                }
                let props: [IOSurfacePropertyKey: Any] = [
                    .width: 16, .height: 16, .pixelFormat: kCVPixelFormatType_32BGRA, .bytesPerElement: 4,
                ]
                guard let surface = IOSurface(properties: props) else { throw ViewerError.decodeFailed }
                return IsolatedDecodedFrame(surface: surface, metadata: DecodedFrameMetadata(
                    generationID: generationID,
                    format: .png,
                    pixelWidth: 16,
                    pixelHeight: 16,
                    frameCount: 1,
                    fileSizeBytes: 4,
                    exifOrientation: .up,
                    frameDurationSeconds: 0.1,
                    colorSpace: ColorSpacePayload(canonicalName: "kCGColorSpaceSRGB", iccProfileData: nil),
                    declaredPixelFormat: .bgra8
                ))
            }
            func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.decodeFailed }
            func inspectMetadata(generationID: UInt64, fileHandle: FileHandle, limits: ResourceLimits) async throws -> DecodedFrameMetadata { throw ViewerError.decodeFailed }
            func decodeFrame(generationID: UInt64, fileHandle: FileHandle, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.decodeFailed }
            func indexArchive(generationID: UInt64, fileHandle: FileHandle, maxEntries: Int, sortMode: NaturalSortMode) async throws -> ArchiveIndexResult { throw ViewerError.decodeFailed }
            func decodeArchiveEntry(generationID: UInt64, fileHandle: FileHandle, descriptor: ArchiveEntryDescriptor, passwordData: Data?, frameIndex: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame { throw ViewerError.decodeFailed }
            func invalidate() async {}
        }

        let coordinator = ThumbnailCoordinator(client: IsolatedDecoderClient(transportFactory: { PasswordArchiveTransport() }))
        let model = MacViewerModel(
            settingsStore: SettingsStore(fileURL: dir.appendingPathComponent("settings.json")),
            thumbnailCoordinator: coordinator
        )
        model.session = ViewerSession(
            accessMode: .archive(archiveURL: archiveURL, entryCount: 1),
            entries: [entry],
            currentIndex: 0
        )

        coordinator.requestThumbnail(for: entry)
        try await waitUntil("initial thumbnail fails without password") {
            coordinator.states[entry.id] == .failedPlaceholder && coordinator.activeVisibleCount == 0
        }

        model.submitArchivePassword("secret")
        try await waitUntil("thumbnail recovers after password unlock") {
            coordinator.states[entry.id] == .ready && coordinator.images[entry.id] != nil
        }
        #expect(coordinator.states[entry.id] == .ready)
        #expect(coordinator.images[entry.id] != nil)
    }
}
