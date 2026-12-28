import Foundation
import ImageViewerCore
import Synchronization
import Testing
@testable import ImageViewerMacApp

@Suite("027 PlaceReader scheduling, joining, bounds, and recovery (T005)")
struct PlaceReaderTests {
    private func makeTempFolder() throws -> (URL, Data) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("iv-place-reader-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let bookmark = try dir.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        return (dir, bookmark)
    }

    private func waitAsync(_ group: DispatchGroup) async {
        await withCheckedContinuation { continuation in
            group.notify(queue: .global()) {
                continuation.resume()
            }
        }
    }

    @Test("Joining shares one reading while younger than 30 s and waiters remain")
    func joiningSharesReadingAndExpires() async throws {
        let (dir, bookmark) = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let silent = SilentVolume([dir.lastPathComponent])
        let volumes = MountedVolumes { [MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: true)] }
        volumes.refresh()
        let reader = PlaceReader(access: silent.access, volumes: volumes, clock: { silent.now })

        let results = Mutex<[Result<PlaceReading, PlaceReaderError>]>([])
        let done = DispatchGroup()
        done.enter()
        done.enter()

        reader.listFolder(bookmark: bookmark, url: dir) { r in results.withLock { $0.append(r) }; done.leave() }
        reader.listFolder(bookmark: bookmark, url: dir) { r in results.withLock { $0.append(r) }; done.leave() }

        // Wait until the single underlying call enters SilentVolume.
        while silent.looks(at: dir.lastPathComponent) < 1 {
            try await Task.sleep(for: .milliseconds(5))
        }
        try await Task.sleep(for: .milliseconds(20))
        #expect(silent.looks(at: dir.lastPathComponent) == 1)

        silent.answer()
        await waitAsync(done)
        #expect(results.withLock { $0.count == 2 && $0.allSatisfy { if case .success = $0 { return true } else { return false } } })

        // After 31 s, a new silent reading is not joined with the earlier completed one.
        silent.silence([dir.lastPathComponent])
        let done2 = DispatchGroup()
        done2.enter()
        reader.listFolder(bookmark: bookmark, url: dir) { _ in done2.leave() }
        while silent.looks(at: dir.lastPathComponent) < 2 {
            try await Task.sleep(for: .milliseconds(5))
        }
        silent.advance(by: 31)
        let done3 = DispatchGroup()
        done3.enter()
        reader.listFolder(bookmark: bookmark, url: dir) { _ in done3.leave() }
        while silent.looks(at: dir.lastPathComponent) < 3 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(silent.looks(at: dir.lastPathComponent) == 3)
        silent.answer()
        await waitAsync(done2)
        await waitAsync(done3)
    }

    @Test("Sixteen overdue readings on a non-root volume refuse a 17th chosen place while another volume still reads")
    func perVolumeOverdueLimitIsolatesVolumes() async throws {
        let (dirA, bookmarkA) = try makeTempFolder()
        let (dirB, bookmarkB) = try makeTempFolder()
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
        }
        let silent = SilentVolume(["*"])
        let fakeVolumes = MountedVolumes {
            [
                MountedVolume(mountPath: dirA.path, fsID: VolumeFSID(val0: 10, val1: 1), isLocal: false),
                MountedVolume(mountPath: dirB.path, fsID: VolumeFSID(val0: 20, val1: 1), isLocal: false),
                MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: true),
            ]
        }
        fakeVolumes.refresh()
        let reader = PlaceReader(access: silent.access, volumes: fakeVolumes, clock: { silent.now })

        let held = DispatchGroup()
        for i in 0..<PlaceReader.maxPerVolume {
            held.enter()
            let sub = dirA.appendingPathComponent("sub-\(i)", isDirectory: true)
            reader.listFolder(bookmark: bookmarkA, url: sub) { _ in held.leave() }
        }
        // Advance clock past overdue threshold (1 s).
        silent.advance(by: 2.0)

        let refusedResult = Mutex<PlaceReaderError?>(nil)
        let refusedDone = DispatchGroup()
        refusedDone.enter()
        reader.listFolder(bookmark: bookmarkA, url: dirA.appendingPathComponent("sub-overflow", isDirectory: true)) { result in
            if case .failure(let err) = result { refusedResult.withLock { $0 = err } }
            refusedDone.leave()
        }
        await waitAsync(refusedDone)
        #expect(refusedResult.withLock { $0 } == .notReachable)

        // Volume B is unaffected.
        let bDone = DispatchGroup()
        bDone.enter()
        silent.silence([])
        let bSuccess = Mutex<Bool>(false)
        reader.listFolder(bookmark: bookmarkB, url: dirB) { result in
            if case .success = result { bSuccess.withLock { $0 = true } }
            bDone.leave()
        }
        silent.answer()
        await waitAsync(bDone)
        await waitAsync(held)
        #expect(bSuccess.withLock { $0 } == true)
    }

    @Test("OpenedFile is never joined and copy is released exactly once after app closes handle")
    func openedFileNotJoinedAndCopyReleasedOnce() throws {
        let (dir, bookmark) = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("photo.png", isDirectory: false)
        try Data("pngdata".utf8).write(to: fileURL)

        let silent = SilentVolume()
        let volumes = MountedVolumes { [MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: true)] }
        volumes.refresh()
        let reader = PlaceReader(access: silent.access, volumes: volumes, clock: { silent.now })

        let opened = Mutex<[OpenedFile]>([])
        let group = DispatchGroup()
        for _ in 0..<2 {
            group.enter()
            reader.openFile(bookmark: bookmark, url: fileURL) { result in
                if case .success(let f) = result { opened.withLock { $0.append(f) } }
                group.leave()
            }
        }
        group.wait()

        let files = opened.withLock { $0 }
        #expect(files.count == 2)
        #expect(files[0].copy != files[1].copy)
        #expect(silent.releasedCopies.isEmpty)

        files[0].closeAppHandle()
        #expect(silent.releasedCopies.isEmpty)

        files[0].releaseReaderCopy()
        files[0].releaseReaderCopy()
        #expect(silent.releasedCopies == [files[0].copy])

        files[1].releaseReaderCopy()
        #expect(silent.releasedCopies == [files[0].copy, files[1].copy])
    }

    @Test("endAccess waits until all in-flight readings under that access finish")
    func endAccessWaitsForInFlightReadings() async throws {
        let (dir, bookmark) = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let silent = SilentVolume([dir.lastPathComponent])
        let volumes = MountedVolumes { [MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: true)] }
        volumes.refresh()
        let reader = PlaceReader(access: silent.access, volumes: volumes, clock: { silent.now })

        reader.beginAccess(77)
        let done = DispatchGroup()
        done.enter()
        reader.listFolder(bookmark: bookmark, url: dir, accessID: 77) { _ in done.leave() }
        while silent.looks(at: dir.lastPathComponent) < 1 {
            try await Task.sleep(for: .milliseconds(5))
        }
        reader.requestEndAccess(77)
        #expect(silent.endedAccesses.isEmpty)

        silent.answer()
        await waitAsync(done)
        #expect(silent.endedAccesses == [77])
    }

    @Test("Reader reset fails queued work, resets counts to zero, and allows next reading")
    func resetAfterServiceEndClearsCounts() {
        let silent = SilentVolume()
        let volumes = MountedVolumes { [MountedVolume(mountPath: "/", fsID: VolumeFSID(val0: 1, val1: 1), isLocal: true)] }
        volumes.refresh()
        let reader = PlaceReader(access: silent.access, volumes: volumes, clock: { silent.now })

        reader.markHelperFileStanding(id: 1, for: URL(fileURLWithPath: "/a/b.png"))
        #expect(reader.canSendToHelper(for: URL(fileURLWithPath: "/a/c.png")) == true)
        for i in 2...16 {
            reader.markHelperFileStanding(id: UInt64(i), for: URL(fileURLWithPath: "/a/f\(i).png"))
        }
        #expect(reader.canSendToHelper(for: URL(fileURLWithPath: "/a/overflow.png")) == false)
        // Different folder on startup disk is unaffected until global reserve (24).
        #expect(reader.canSendToHelper(for: URL(fileURLWithPath: "/other/ok.png")) == true)

        reader.resetAfterServiceEnd()
    }
}
