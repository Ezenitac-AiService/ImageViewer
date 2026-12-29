import Foundation
import Synchronization
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T016 + `028` T012 (contract C2, FR-005, FR-009).
@Suite("019/028 FileOperationLock (T016, T012)", .serialized)
@MainActor
struct FileOperationLockTests {
    private static let volumeA = VolumeLockKey(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 100))
    private static let volumeB = VolumeLockKey(mountPath: "/Volumes/External", fsID: VolumeFSID(val0: 2, val1: 200))
    private static let volumeBRemounted = VolumeLockKey(mountPath: "/Volumes/External", fsID: VolumeFSID(val0: 3, val1: 300))

    @Test("One owner per volume, and only the owner releases it")
    func ownership() {
        let lock = FileOperationLock()
        let (a, b) = (UUID(), UUID())

        // Same volume key blocks a second acquire (including same session) and only owner releases.
        #expect(lock.acquire(by: a, on: [Self.volumeA]))
        #expect(!lock.acquire(by: b, on: [Self.volumeA]))
        #expect(!lock.acquire(by: a, on: [Self.volumeA]))
        #expect(lock.isHeld(byOtherThan: b, on: Self.volumeA))
        #expect(!lock.isHeld(byOtherThan: a, on: Self.volumeA))

        // Distinct volume key acquires concurrently without blocking.
        #expect(!lock.isHeld(byOtherThan: b, on: Self.volumeB))
        #expect(lock.acquire(by: b, on: [Self.volumeB]))
        #expect(lock.owner(on: Self.volumeA) == a)
        #expect(lock.owner(on: Self.volumeB) == b)

        // Non-owner cannot release another session's volume key.
        lock.release(by: b, on: [Self.volumeA])
        #expect(lock.owner(on: Self.volumeA) == a)

        lock.release(by: a, on: [Self.volumeA])
        #expect(lock.owner(on: Self.volumeA) == nil)
        #expect(lock.owner(on: Self.volumeB) == b)
        #expect(lock.acquire(by: b, on: [Self.volumeA]))
        lock.release(by: b, on: [Self.volumeA, Self.volumeB])
        #expect(lock.owner(on: Self.volumeA) == nil)
        #expect(lock.owner(on: Self.volumeB) == nil)

        // Backward-compatible global fallback overload still behaves as fail-closed.
        #expect(lock.acquire(by: a))
        #expect(!lock.acquire(by: b))
        #expect(!lock.acquire(by: a))
        #expect(!lock.acquire(by: b, on: [Self.volumeA]))
        #expect(lock.isHeld(byOtherThan: b) && !lock.isHeld(byOtherThan: a))
        lock.release(by: b)
        #expect(lock.owner == a)
        lock.release(by: a)
        #expect(lock.owner == nil)
        #expect(lock.acquire(by: b))
    }

    @Test("Same mountPath with different fsID are distinct volume lock keys")
    func distinctFSIDAtSameMountPath() {
        let lock = FileOperationLock()
        let (a, b) = (UUID(), UUID())
        #expect(Self.volumeB != Self.volumeBRemounted)
        #expect(lock.acquire(by: a, on: [Self.volumeB]))
        #expect(lock.acquire(by: b, on: [Self.volumeBRemounted]))
        #expect(lock.owner(on: Self.volumeB) == a)
        #expect(lock.owner(on: Self.volumeBRemounted) == b)
        lock.release(by: a, on: [Self.volumeB])
        #expect(lock.owner(on: Self.volumeB) == nil)
        #expect(lock.owner(on: Self.volumeBRemounted) == b)
    }

    @Test("Sorted multi-key acquire is deadlock-free and rolls back cleanly on conflict")
    func multiKeyAcquireAtomicAndSorted() {
        let lock = FileOperationLock()
        let (a, b) = (UUID(), UUID())

        // Pre-occupy volumeB; requesting [volumeB, volumeA] or [volumeA, volumeB] must not leak volumeA.
        #expect(lock.acquire(by: b, on: [Self.volumeB]))
        #expect(!lock.acquire(by: a, on: [Self.volumeA, Self.volumeB]))
        #expect(lock.owner(on: Self.volumeA) == nil)
        #expect(lock.owner(on: Self.volumeB) == b)

        #expect(!lock.acquire(by: a, on: [Self.volumeB, Self.volumeA]))
        #expect(lock.owner(on: Self.volumeA) == nil)
        #expect(lock.owner(on: Self.volumeB) == b)

        lock.release(by: b, on: [Self.volumeB])

        // Reversed input order with duplicates acquires both deterministically.
        #expect(lock.acquire(by: a, on: [Self.volumeB, Self.volumeA, Self.volumeB]))
        #expect(lock.owner(on: Self.volumeA) == a)
        #expect(lock.owner(on: Self.volumeB) == a)

        // Sorting order is deterministic and independent of input order.
        #expect(Self.volumeA < Self.volumeB)
        #expect(VolumeLockKey.unknownFallback < Self.volumeA)
        #expect(Self.volumeB < Self.volumeBRemounted)

        lock.release(by: a, on: [Self.volumeB, Self.volumeA])
        #expect(lock.owners.isEmpty)
    }

    @Test("Resolve falls back to unknownFallback on nil mount table, disconnected mount, and symlink to disconnected mount")
    func negativeSecurityResolve() throws {
        let rootVol = MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: true)
        let extURL = URL(fileURLWithPath: "/Volumes/Removable/folder/image.png", isDirectory: false)
        let extVol = MountedVolume(mountPath: "/Volumes/Removable", fsID: VolumeFSID(val0: 9, val1: 42), isLocal: false)

        // Nil mount table -> fail-closed unknownFallback.
        let nilTable = MountedVolumes(provider: { nil })
        #expect(VolumeLockKey.resolve(for: extURL, in: nilTable) == .unknownFallback)

        // Empty table -> fail-closed unknownFallback.
        let emptyTable = MountedVolumes(provider: { [] })
        #expect(VolumeLockKey.resolve(for: extURL, in: emptyTable) == .unknownFallback)

        // Initially mounted, then disconnected -> fail-closed unknownFallback.
        let table = Mutex<[MountedVolume]?>([rootVol, extVol])
        let dynamicVolumes = MountedVolumes(provider: { table.withLock { $0 } })
        #expect(VolumeLockKey.resolve(for: extURL, in: dynamicVolumes) == VolumeLockKey(mountPath: "/Volumes/Removable", fsID: extVol.fsID))

        table.withLock { $0 = [rootVol] }
        dynamicVolumes.refresh()
        #expect(dynamicVolumes.isDisconnectedMount(for: extURL))
        #expect(VolumeLockKey.resolve(for: extURL, in: dynamicVolumes) == .unknownFallback)

        // Symlink pointing into a distinct mounted volume resolves to the target volume.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("vol-lock-\(UUID().uuidString)", isDirectory: true)
        let realDir = tmp.appendingPathComponent("real", isDirectory: true)
        let linkURL = tmp.appendingPathComponent("link", isDirectory: false)
        try FileManager.default.createDirectory(at: realDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let targetFile = realDir.appendingPathComponent("photo.png", isDirectory: false)
        try Data().write(to: targetFile)
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: targetFile)

        let canonicalRealDir = realDir.resolvingSymlinksInPath()
        let symlinkVolumes = MountedVolumes(provider: {
            [
                rootVol,
                MountedVolume(mountPath: canonicalRealDir.path, fsID: VolumeFSID(val0: 7, val1: 77), isLocal: true),
            ]
        })
        symlinkVolumes.refresh()
        let resolvedKey = VolumeLockKey.resolve(for: linkURL, in: symlinkVolumes)
        #expect(resolvedKey == VolumeLockKey(mountPath: canonicalRealDir.path, fsID: VolumeFSID(val0: 7, val1: 77)))

        // Symlink pointing to a disconnected mount resolves to fail-closed unknownFallback.
        let disconnectedLink = tmp.appendingPathComponent("disconnected-link", isDirectory: false)
        try FileManager.default.createSymbolicLink(at: disconnectedLink, withDestinationURL: extURL)
        #expect(VolumeLockKey.resolve(for: disconnectedLink, in: dynamicVolumes) == .unknownFallback)
    }

    @Test("The lock is free on its target volume after success, failure, cancel, and a failed rollback")
    func released() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let lock = f.context.fileLock

        let ok = await f.session(showing: f.b)
        let targetKey = ok.activeVolumeLockKey
        await ok.moveItems(ok.items("img001.png", "img002.png"), to: dest)
        #expect(ok.lastUndoableAction != nil && lock.owner(on: targetKey) == nil && lock.owner == nil)
        ok.undoLastAction()
        #expect(lock.owner(on: targetKey) == ok.id)
        #expect(await waitUntil { lock.owner(on: targetKey) == nil })

        let failing = await f.session(showing: f.b, organizer: FailingFileOrganizer(failingNames: ["img002.png"]))
        await failing.moveItems(failing.items("img001.png", "img002.png"), to: dest)
        #expect(failing.fileActionMessage != nil && lock.owner(on: targetKey) == nil)

        let stuck = await f.session(showing: f.b, organizer: FailingFileOrganizer(failingNames: ["img002.png"], failRollbackNames: ["img001.png"]))
        await stuck.moveItems(stuck.items("img001.png", "img002.png"), to: dest)
        guard case .rollbackFailed = stuck.batchRunner.state else { Issue.record("expected a failed rollback"); return }
        #expect(lock.owner(on: targetKey) == nil)

        let organizer = BlockingOrganizer()
        let slow = await f.session(showing: f.b, organizer: organizer)
        let copy = Task { await slow.copyItems(slow.items("img003.png", "img004.png"), to: dest) }
        #expect(await waitUntil { organizer.hasStarted })
        #expect(lock.owner(on: targetKey) == slow.id)
        slow.batchRunner.cancel()
        organizer.release.signal()
        organizer.release.signal()
        await copy.value
        #expect(lock.owner(on: targetKey) == nil)
        slow.toggleColorTag(.red, forItems: slow.items("img003.png", "img004.png"))
        #expect(lock.owner(on: targetKey) == slow.id)
        #expect(await waitUntil { lock.owner(on: targetKey) == nil })
    }

    @Test("Confirming a Trash while another window works on the same volume moves nothing and says why", arguments: [1, 2])
    func confirmWhileBusy(count: Int) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        let targetKey = model.activeVolumeLockKey

        if count == 1 {
            model.viewMode = .singleImage
            model.requestMoveToTrash()
        } else {
            await model.requestBatchTrash(model.items("img001.png", "img002.png"))
        }
        #expect(model.isTrashConfirmationPresented)
        let other = UUID()
        #expect(f.context.fileLock.acquire(by: other, on: [targetKey]))
        if count == 1 { await model.confirmMoveToTrashAsync() } else { await model.confirmBatchTrash() }
        #expect(!model.isTrashConfirmationPresented)
        #expect(f.trash.trashedNames.isEmpty)
        #expect(model.fileActionMessage == model.localized("batch.busyElsewhere"))
        #expect(f.context.fileLock.owner(on: targetKey) == other)
    }

    @Test("A lock on a distinct volume does not block Trash confirmation")
    func confirmAllowedWhenDistinctVolumeBusy() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        let targetKey = model.activeVolumeLockKey
        let distinctKey = VolumeLockKey(mountPath: "/Volumes/OtherDisk", fsID: VolumeFSID(val0: 99, val1: 99))
        #expect(distinctKey != targetKey)

        let other = UUID()
        #expect(f.context.fileLock.acquire(by: other, on: [distinctKey]))
        #expect(model.fileCommandBlockedReason == nil)

        model.viewMode = .singleImage
        model.requestMoveToTrash()
        #expect(model.isTrashConfirmationPresented)
        await model.confirmMoveToTrashAsync()
        #expect(!model.isTrashConfirmationPresented)
        #expect(!f.trash.trashedNames.isEmpty)
        #expect(f.context.fileLock.owner(on: distinctKey) == other)
        #expect(f.context.fileLock.owner(on: targetKey) == nil)
    }
}
