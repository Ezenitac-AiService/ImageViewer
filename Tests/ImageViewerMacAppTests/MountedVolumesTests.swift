import Foundation
import Synchronization
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

private final class RecordingPrefetchTransport: DecoderXPCTransport, Sendable {
    private let count = Mutex<Int>(0)

    var decodeThumbnailCount: Int {
        count.withLock { $0 }
    }

    func decodeThumbnail(generationID: UInt64, fileHandle: FileHandle, maxPixelSize: Int, limits: ResourceLimits) async throws -> IsolatedDecodedFrame {
        count.withLock { $0 += 1 }
        throw ViewerError.decodeFailed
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

    func invalidate() async {}
}

@Suite("027 MountedVolumes table (T002)")
struct MountedVolumesTests {
    private static let rootVolume = MountedVolume(
        mountPath: "/",
        fsID: VolumeFSID(val0: 1, val1: 1),
        isLocal: true
    )
    private static let volumeA = MountedVolume(
        mountPath: "/Volumes/A",
        fsID: VolumeFSID(val0: 10, val1: 1),
        isLocal: false
    )
    private static let volumeAB = MountedVolume(
        mountPath: "/Volumes/AB",
        fsID: VolumeFSID(val0: 20, val1: 1),
        isLocal: true
    )
    private static let externalOutsideVolumes = MountedVolume(
        mountPath: "/private/tmp/mnt/webdav",
        fsID: VolumeFSID(val0: 30, val1: 1),
        isLocal: false
    )

    @Test("Longest matching mount path wins and prefix-only names do not match")
    func longestMatchRespectsDelimiters() {
        let table = MountedVolumes { [Self.rootVolume, Self.volumeA, Self.volumeAB] }
        table.refresh()

        #expect(table.volume(for: URL(fileURLWithPath: "/Volumes/A/photo.jpg")) == Self.volumeA)
        #expect(table.volume(for: URL(fileURLWithPath: "/Volumes/A")) == Self.volumeA)
        #expect(table.volume(for: URL(fileURLWithPath: "/Volumes/AB/photo.jpg")) == Self.volumeAB)
        #expect(table.volume(for: URL(fileURLWithPath: "/Volumes/ABC/photo.jpg")) == Self.rootVolume)
        #expect(table.volume(for: URL(fileURLWithPath: "/Users/example/pic.png")) == Self.rootVolume)
    }

    @Test("Local mark reflects MNT_LOCAL flag from the table")
    func localMark() {
        let table = MountedVolumes { [Self.rootVolume, Self.volumeA, Self.volumeAB] }
        table.refresh()

        #expect(table.isLocal(for: URL(fileURLWithPath: "/Users/example/a.jpg")) == true)
        #expect(table.isLocal(for: URL(fileURLWithPath: "/Volumes/A/a.jpg")) == false)
        #expect(table.isLocal(for: URL(fileURLWithPath: "/Volumes/AB/a.jpg")) == true)
    }

    @Test("Volume reconnected at the same path with a new f_fsid is distinct")
    func reconnectedVolumeIsNew() {
        let current = Mutex<[MountedVolume]>([Self.rootVolume, Self.volumeA])
        let table = MountedVolumes { current.withLock { $0 } }
        table.refresh()
        let first = table.volume(for: URL(fileURLWithPath: "/Volumes/A/a.jpg"))

        let reconnected = MountedVolume(
            mountPath: "/Volumes/A",
            fsID: VolumeFSID(val0: 10, val1: 2),
            isLocal: false
        )
        current.withLock { $0 = [Self.rootVolume, reconnected] }
        table.refresh()
        let second = table.volume(for: URL(fileURLWithPath: "/Volumes/A/a.jpg"))

        #expect(first != second)
        #expect(second == reconnected)
    }

    @Test("Unreadable table returns unknown and treats locality as false")
    func unreadableTableReturnsUnknown() {
        let table = MountedVolumes { nil }
        table.refresh()

        #expect(table.volume(for: URL(fileURLWithPath: "/Users/example/a.jpg")) == nil)
        #expect(table.isLocal(for: URL(fileURLWithPath: "/Users/example/a.jpg")) == false)
        #expect(table.isDisconnectedMount(for: URL(fileURLWithPath: "/Volumes/A/a.jpg")) == false)
    }

    @Test("Remembered mount path outside /Volumes is known as disconnected until remounted")
    func remembersDisconnectedMountOutsideVolumes() {
        let current = Mutex<[MountedVolume]>([Self.rootVolume, Self.externalOutsideVolumes])
        let table = MountedVolumes { current.withLock { $0 } }
        table.refresh()

        #expect(table.isDisconnectedMount(for: URL(fileURLWithPath: "/private/tmp/mnt/webdav/sub")) == false)

        // Volume disappears from table (e.g. unmounted).
        current.withLock { $0 = [Self.rootVolume] }
        table.refresh()

        #expect(table.isDisconnectedMount(for: URL(fileURLWithPath: "/private/tmp/mnt/webdav")) == true)
        #expect(table.isDisconnectedMount(for: URL(fileURLWithPath: "/private/tmp/mnt/webdav/sub")) == true)
        #expect(table.isDisconnectedMount(for: URL(fileURLWithPath: "/private/tmp/mnt/webdav-other")) == false)
        #expect(table.isDisconnectedMount(for: URL(fileURLWithPath: "/Users/example/file.jpg")) == false)

        // Remounted at the same path: no longer disconnected.
        let remounted = MountedVolume(
            mountPath: "/private/tmp/mnt/webdav",
            fsID: VolumeFSID(val0: 30, val1: 9),
            isLocal: false
        )
        current.withLock { $0 = [Self.rootVolume, remounted] }
        table.refresh()

        #expect(table.isDisconnectedMount(for: URL(fileURLWithPath: "/private/tmp/mnt/webdav/sub")) == false)
    }

    private static func makeTempEntries(count: Int) throws -> (dir: URL, entries: [ImageEntry]) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("prefetch-local-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var entries: [ImageEntry] = []
        for index in 1...count {
            let url = dir.appendingPathComponent("\(index).png")
            try Data([0x89, 0x50, 0x4E, 0x47]).write(to: url)
            entries.append(ImageEntry(id: "\(index).png", url: url, detectedFormat: .png, fileSizeBytes: 4))
        }
        return (dir, entries)
    }

    @Test("scheduleIdlePrefetch does not read ahead on a non-local volume from MountedVolumes")
    @MainActor
    func prefetchSkippedOnNonLocalVolume() async throws {
        let (dir, entries) = try Self.makeTempEntries(count: 3)
        defer { try? FileManager.default.removeItem(at: dir) }

        let volumes = MountedVolumes {
            [MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: false)]
        }
        let transport = RecordingPrefetchTransport()
        let client = IsolatedDecoderClient(timeoutDuration: .seconds(5)) { transport }
        let coordinator = ThumbnailCoordinator(client: client, volumes: volumes)

        coordinator.scheduleIdlePrefetch(entries: entries, currentIndex: 0)
        try await Task.sleep(for: .milliseconds(60))

        #expect(transport.decodeThumbnailCount == 0)
    }

    @Test("scheduleIdlePrefetch does not read ahead when MountedVolumes table cannot be read")
    @MainActor
    func prefetchSkippedWhenMountTableUnreadable() async throws {
        let (dir, entries) = try Self.makeTempEntries(count: 3)
        defer { try? FileManager.default.removeItem(at: dir) }

        let volumes = MountedVolumes { nil }
        let transport = RecordingPrefetchTransport()
        let client = IsolatedDecoderClient(timeoutDuration: .seconds(5)) { transport }
        let coordinator = ThumbnailCoordinator(client: client, volumes: volumes)

        coordinator.scheduleIdlePrefetch(entries: entries, currentIndex: 0)
        try await Task.sleep(for: .milliseconds(60))

        #expect(transport.decodeThumbnailCount == 0)
    }

    @Test("scheduleIdlePrefetch permits read-ahead on a local volume from MountedVolumes")
    @MainActor
    func prefetchRunsOnLocalVolume() async throws {
        let (dir, entries) = try Self.makeTempEntries(count: 3)
        defer { try? FileManager.default.removeItem(at: dir) }

        let volumes = MountedVolumes {
            [MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: true)]
        }
        let transport = RecordingPrefetchTransport()
        let client = IsolatedDecoderClient(timeoutDuration: .seconds(5)) { transport }
        let coordinator = ThumbnailCoordinator(client: client, volumes: volumes)

        coordinator.scheduleIdlePrefetch(entries: entries, currentIndex: 0)
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline && transport.decodeThumbnailCount == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }

        coordinator.cancelAll()
        #expect(transport.decodeThumbnailCount >= 1)
    }
}
