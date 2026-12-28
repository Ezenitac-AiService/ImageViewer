import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("018 FolderSizeCalculator (T046, research R12)", .serialized)
struct FolderSizeCalculatorTests {
    @Test("Exact sum of the nested fixture; the symlink is skipped")
    func exactSum() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let reader = PlaceReader(access: .direct)
        let result = try await FolderSizeCalculator.sum([tree.nested], root: tree.folder, using: reader, bookmark: nil)
        #expect(result.bytes == tree.nestedBytes)
        #expect(!result.isPartial)
    }

    @Test("Never leaves root")
    func staysInsideRoot() throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let outside = try GalleryFixtureBuilder.makeFolder("outside", in: tree.root)
        try Data(count: 9_999).write(to: outside.appendingPathComponent("big.bin"))
        let result = try FolderSizeCalculator.sumSync([outside], root: tree.folder)
        #expect(result.bytes == 0)
        #expect(result.isPartial)
    }

    @Test("Cancellation stops within one 256-entry batch")
    func cancellation() throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let many = try GalleryFixtureBuilder.makeFolder("many", in: tree.folder)
        for i in 0..<700 { try Data(count: 1).write(to: many.appendingPathComponent("f\(i).bin")) }
        var checks = 0
        #expect(throws: CancellationError.self) {
            _ = try FolderSizeCalculator.sumSync([many], root: tree.folder, isCancelled: {
                checks += 1
                return true
            })
        }
        #expect(checks == 1)
    }

    @Test("An unreadable subfolder gives a partial result")
    func unreadable() throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let parent = try GalleryFixtureBuilder.makeFolder("mixed", in: tree.folder)
        try Data(count: 10).write(to: parent.appendingPathComponent("ok.bin"))
        let locked = try GalleryFixtureBuilder.makeFolder("locked", in: parent)
        try Data(count: 500).write(to: locked.appendingPathComponent("hidden.bin"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let result = try FolderSizeCalculator.sumSync([parent], root: tree.folder)
        #expect(result.bytes == 10)
        #expect(result.isPartial)
    }

    @Test("Show Info folder size through PlaceReader does not block unrelated tasks on a silent volume")
    func sumThroughPlaceReader() async throws {
        let tree = try SelectionFixtureBuilder.build()
        defer { tree.cleanUp() }
        let silent = SilentVolume()
        let reader = PlaceReader(access: silent.access)

        let direct = try await FolderSizeCalculator.sum([tree.nested], root: tree.folder, using: reader, bookmark: nil)
        #expect(direct.bytes == tree.nestedBytes)
        #expect(!direct.isPartial)

        silent.silence([tree.nested.lastPathComponent])
        let pending = Task {
            try await FolderSizeCalculator.sum([tree.nested], root: tree.folder, using: reader, bookmark: nil)
        }
        #expect(await waitUntil { silent.looks(at: tree.nested.lastPathComponent) >= 1 })
        let unrelated = await Task { 1 + 1 }.value
        #expect(unrelated == 2)
        silent.answer()
        let after = try await pending.value
        #expect(after.bytes == tree.nestedBytes)
    }
}
