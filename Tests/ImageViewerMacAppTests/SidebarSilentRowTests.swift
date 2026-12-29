import AppKit
import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("027 Sidebar silent row reading (T020)", .serialized)
@MainActor
struct SidebarSilentRowTests {
    private final class VirtualClock: @unchecked Sendable {
        private struct Waiter {
            let deadline: Duration
            let continuation: CheckedContinuation<Void, any Error>
        }
        private let lock = NSLock()
        private var elapsed: Duration = .zero
        private let origin = ContinuousClock.now
        private var waiters: [Waiter] = []

        var clock: PlaceOpeningClock {
            PlaceOpeningClock(
                now: { [self] in
                    lock.lock()
                    defer { lock.unlock() }
                    return origin.advanced(by: elapsed)
                },
                sleep: { [self] duration in
                    if duration <= .zero { return }
                    try await withCheckedThrowingContinuation { continuation in
                        lock.lock()
                        let deadline = elapsed + duration
                        waiters.append(Waiter(deadline: deadline, continuation: continuation))
                        lock.unlock()
                    }
                }
            )
        }

        func advance(by duration: Duration) async {
            let ready: [CheckedContinuation<Void, any Error>] = lock.withLock {
                elapsed += duration
                var fire: [CheckedContinuation<Void, any Error>] = []
                waiters.removeAll { waiter in
                    if waiter.deadline <= elapsed {
                        fire.append(waiter.continuation)
                        return true
                    }
                    return false
                }
                return fire
            }
            for cont in ready { cont.resume() }
            for _ in 0..<5 { await Task.yield() }
        }

        func waitForWaiters(_ count: Int) async -> Bool {
            await waitUntil { [self] in
                lock.withLock { waiters.count >= count }
            }
        }
    }

    private func makePlaceReader(_ volume: SilentVolume) -> PlaceReader {
        PlaceReader(access: volume.access, volumes: MountedVolumes(), clock: { volume.now })
    }

    private func localizedStrings(for locale: AppLocale) throws -> [String: String] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/ImageViewerMacApp/Resources/\(locale.rawValue).lproj/Localizable.strings")
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }

    @Test("A waiting row stays closed and shows its sign only after 1 s")
    func waitingRowStaysClosedAndShowsSignAfterOneSecond() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        _ = try GalleryFixtureBuilder.makeFolder("inner", in: tree.folderA)

        let volume = SilentVolume()
        let vClock = VirtualClock()
        let treeModel = FolderTreeModel(placeReader: makePlaceReader(volume), clock: vClock.clock)
        treeModel.setRoot(tree.parent, sortMode: .windowsCompatible)
        #expect(await waitUntil { treeModel.isExpanded(tree.parent) })

        let keyA = ContainerLocation.canonicalize(tree.folderA).path
        volume.silence(["A"])
        treeModel.expand(tree.folderA, sortMode: .windowsCompatible)

        // Immediately: waiting, closed, sign hidden.
        #expect(!treeModel.isExpanded(tree.folderA))
        #expect(treeModel.children[keyA] == nil)
        let started = try #require(treeModel.rowReadings[keyA])
        #expect(!started.isSignVisible)

        // Repeated expand while waiting keeps the single reading.
        treeModel.expand(tree.folderA, sortMode: .windowsCompatible)
        #expect(treeModel.rowReadings[keyA]?.startedAt == started.startedAt)

        #expect(await vClock.waitForWaiters(2))

        // Before 1 s: sign is still hidden and row stays closed.
        await vClock.advance(by: .milliseconds(900))
        #expect(treeModel.rowReadings[keyA]?.isSignVisible == false)
        #expect(!treeModel.isExpanded(tree.folderA))

        // After 1 s: sign appears and row stays closed.
        await vClock.advance(by: .milliseconds(100))
        #expect(treeModel.rowReadings[keyA]?.isSignVisible == true)
        #expect(!treeModel.isExpanded(tree.folderA))

        // When the volume answers: row opens and sign disappears.
        volume.answer()
        #expect(await waitUntil { treeModel.isExpanded(tree.folderA) })
        #expect(treeModel.rowReadings[keyA] == nil)
        #expect(treeModel.children[keyA]?.map(\.name) == ["inner"])
    }

    @Test("Closing a waiting row ends its reading and ignores the late answer")
    func closingWaitingRowEndsReading() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        _ = try GalleryFixtureBuilder.makeFolder("inner", in: tree.folderA)

        let volume = SilentVolume()
        let vClock = VirtualClock()
        var messages: [LocalizedMessage] = []
        let treeModel = FolderTreeModel(
            placeReader: makePlaceReader(volume),
            clock: vClock.clock,
            onMessage: { messages.append($0) }
        )
        treeModel.setRoot(tree.parent, sortMode: .windowsCompatible)
        #expect(await waitUntil { treeModel.isExpanded(tree.parent) })

        let keyA = ContainerLocation.canonicalize(tree.folderA).path
        volume.silence(["A"])
        treeModel.expand(tree.folderA, sortMode: .windowsCompatible)
        #expect(await waitUntil { volume.looks(at: "A") >= 1 })
        #expect(treeModel.rowReadings[keyA] != nil)
        #expect(!treeModel.isExpanded(tree.folderA))

        // Toggling a waiting row closes / cancels it without error or empty cache.
        treeModel.toggle(tree.folderA, sortMode: .windowsCompatible)
        #expect(treeModel.rowReadings[keyA] == nil)
        #expect(!treeModel.isExpanded(tree.folderA))
        #expect(treeModel.children[keyA] == nil)
        #expect(messages.isEmpty)

        // Late answer must not open or populate the cancelled row.
        volume.answer()
        for _ in 0..<20 { await Task.yield() }
        #expect(!treeModel.isExpanded(tree.folderA))
        #expect(treeModel.children[keyA] == nil)
    }

    @Test("A waiting row times out after 30 s with missing.noAnswer and can be retried")
    func timeoutAfterThirtySecondsAndRetry() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        _ = try GalleryFixtureBuilder.makeFolder("inner", in: tree.folderA)

        let volume = SilentVolume()
        let vClock = VirtualClock()
        var messages: [LocalizedMessage] = []
        let treeModel = FolderTreeModel(
            placeReader: makePlaceReader(volume),
            clock: vClock.clock,
            onMessage: { messages.append($0) }
        )
        treeModel.setRoot(tree.parent, sortMode: .windowsCompatible)
        #expect(await waitUntil { treeModel.isExpanded(tree.parent) })

        let keyA = ContainerLocation.canonicalize(tree.folderA).path
        volume.silence(["A"])
        treeModel.expand(tree.folderA, sortMode: .windowsCompatible)
        #expect(await vClock.waitForWaiters(2))

        await vClock.advance(by: .seconds(1))
        #expect(treeModel.rowReadings[keyA]?.isSignVisible == true)
        #expect(messages.isEmpty)

        await vClock.advance(by: .seconds(29))
        #expect(await waitUntil { treeModel.rowReadings[keyA] == nil })
        #expect(!treeModel.isExpanded(tree.folderA))
        #expect(treeModel.children[keyA] == nil)
        #expect(messages == [.key("missing.noAnswer", name: "A")])

        // Retry once the volume answers.
        volume.answer()
        treeModel.expand(tree.folderA, sortMode: .windowsCompatible)
        #expect(await waitUntil { treeModel.isExpanded(tree.folderA) })
        #expect(treeModel.children[keyA]?.map(\.name) == ["inner"])
    }

    @Test("A row that cannot be read closes with error.placeUnread and is not remembered as empty")
    func unreadableRowClosesAndIsNotRememberedAsEmpty() async throws {
        let tree = try GalleryFixtureBuilder.buildSiblingTree()
        defer { try? FileManager.default.removeItem(at: tree.root) }
        _ = try GalleryFixtureBuilder.makeFolder("inner", in: tree.folderA)

        let failNext = Mutex<Bool>(true)
        var access = LocationAccess.direct
        let baseListFolder = access.listFolder
        access.listFolder = { bookmark, path, recursive, sortMode, completion in
            if path.hasSuffix("/A"), failNext.withLock({ $0 }) {
                completion(.failure(.readFailed))
                return
            }
            baseListFolder(bookmark, path, recursive, sortMode, completion)
        }
        let reader = PlaceReader(access: access, volumes: MountedVolumes())
        var messages: [LocalizedMessage] = []
        let treeModel = FolderTreeModel(placeReader: reader, onMessage: { messages.append($0) })
        treeModel.setRoot(tree.parent, sortMode: .windowsCompatible)
        #expect(await waitUntil { treeModel.isExpanded(tree.parent) })

        let keyA = ContainerLocation.canonicalize(tree.folderA).path
        treeModel.expand(tree.folderA, sortMode: .windowsCompatible)
        #expect(await waitUntil { !messages.isEmpty })
        #expect(!treeModel.isExpanded(tree.folderA))
        #expect(treeModel.rowReadings[keyA] == nil)
        #expect(treeModel.children[keyA] == nil)
        #expect(messages == [.key("error.placeUnread", name: "A")])

        // Once readable again, retrying loads the children.
        failNext.withLock { $0 = false }
        treeModel.expand(tree.folderA, sortMode: .windowsCompatible)
        #expect(await waitUntil { treeModel.isExpanded(tree.folderA) })
        #expect(treeModel.children[keyA]?.map(\.name) == ["inner"])
    }

    @Test("Waiting sign VoiceOver label works in both Korean and English", arguments: [AppLocale.ko, .en])
    func waitingSignVoiceOverLabelAndLayout(locale: AppLocale) throws {
        let table = try localizedStrings(for: locale)
        let localized: (String) -> String = { key in table[key] ?? key }
        let label = FolderTreeModel.arrowAccessibilityLabel(
            name: "Photos",
            isExpanded: false,
            isSignVisible: true,
            localized: localized
        )
        let expected = String(format: localized("tab.waiting"), "Photos")
        #expect(label == expected)
        #expect(label.contains("Photos"))

        let expandLabel = FolderTreeModel.arrowAccessibilityLabel(
            name: "Photos",
            isExpanded: false,
            isSignVisible: false,
            localized: localized
        )
        #expect(expandLabel == localized("sidebar.expand"))

        let collapseLabel = FolderTreeModel.arrowAccessibilityLabel(
            name: "Photos",
            isExpanded: true,
            isSignVisible: false,
            localized: localized
        )
        #expect(collapseLabel == localized("sidebar.collapse"))
    }
}
