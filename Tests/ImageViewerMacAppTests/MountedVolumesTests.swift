import Foundation
import Synchronization
import Testing
@testable import ImageViewerMacApp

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
}
