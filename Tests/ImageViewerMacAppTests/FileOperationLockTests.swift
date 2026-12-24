import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// `019` T016 (contract C4, FR-005, R4).
@Suite("019 FileOperationLock (T016)", .serialized)
@MainActor
struct FileOperationLockTests {
    @Test("One owner, and only the owner releases it")
    func ownership() {
        let lock = FileOperationLock()
        let (a, b) = (UUID(), UUID())
        #expect(lock.acquire(by: a))
        #expect(!lock.acquire(by: b))
        #expect(!lock.acquire(by: a))
        #expect(lock.isHeld(byOtherThan: b) && !lock.isHeld(byOtherThan: a))
        lock.release(by: b)
        #expect(lock.owner == a)
        lock.release(by: a)
        #expect(lock.owner == nil)
        #expect(lock.acquire(by: b))
    }

    @Test("The lock is free after success, failure, cancel, and a failed rollback")
    func released() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let dest = try GalleryFixtureBuilder.makeFolder("dest", in: f.root)
        let lock = f.context.fileLock

        let ok = await f.session(showing: f.b)
        await ok.moveItems(ok.items("img001.png", "img002.png"), to: dest)
        #expect(ok.lastUndoableAction != nil && lock.owner == nil)
        ok.undoLastAction()
        #expect(lock.owner == ok.id)
        #expect(await waitUntil { lock.owner == nil })

        let failing = await f.session(showing: f.b, organizer: FailingFileOrganizer(failingNames: ["img002.png"]))
        await failing.moveItems(failing.items("img001.png", "img002.png"), to: dest)
        #expect(failing.fileActionMessage != nil && lock.owner == nil)

        let stuck = await f.session(showing: f.b, organizer: FailingFileOrganizer(failingNames: ["img002.png"], failRollbackNames: ["img001.png"]))
        await stuck.moveItems(stuck.items("img001.png", "img002.png"), to: dest)
        guard case .rollbackFailed = stuck.batchRunner.state else { Issue.record("expected a failed rollback"); return }
        #expect(lock.owner == nil)

        let organizer = BlockingOrganizer()
        let slow = await f.session(showing: f.b, organizer: organizer)
        let copy = Task { await slow.copyItems(slow.items("img003.png", "img004.png"), to: dest) }
        #expect(await waitUntil { organizer.hasStarted })
        #expect(lock.owner == slow.id)
        slow.batchRunner.cancel()
        organizer.release.signal()
        organizer.release.signal()
        await copy.value
        #expect(lock.owner == nil)
        slow.toggleColorTag(.red, forItems: slow.items("img003.png", "img004.png"))
        #expect(lock.owner == slow.id)
        #expect(await waitUntil { lock.owner == nil })
    }

    @Test("Confirming a Trash while another window works moves nothing and says why", arguments: [1, 2])
    func confirmWhileBusy(count: Int) async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let model = await f.session(showing: f.a)
        if count == 1 {
            model.viewMode = .singleImage
            model.requestMoveToTrash()
        } else {
            await model.requestBatchTrash(model.items("img001.png", "img002.png"))
        }
        #expect(model.isTrashConfirmationPresented)
        let other = UUID()
        #expect(f.context.fileLock.acquire(by: other))
        if count == 1 { model.confirmMoveToTrash() } else { await model.confirmBatchTrash() }
        #expect(!model.isTrashConfirmationPresented)
        #expect(f.trash.trashedNames.isEmpty)
        #expect(model.fileActionMessage == model.localized("batch.busyElsewhere"))
        #expect(f.context.fileLock.owner == other)
    }
}
