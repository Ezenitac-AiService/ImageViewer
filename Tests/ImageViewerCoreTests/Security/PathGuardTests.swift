import Foundation
import Testing
@testable import ImageViewerCore

@Suite("PathGuard Security Tests")
struct PathGuardTests {
    @Test("Accepts regular child file strictly inside root directory")
    func acceptsValidChild() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("iv-pathguard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let child = root.appendingPathComponent("photo.png")
        try Data([1, 2, 3]).write(to: child)

        let validated = try PathGuard.validateContainedRegularFile(child, inside: root)
        #expect(validated.lastPathComponent == "photo.png")
    }

    @Test("Rejects prefix-collision sibling directory escape")
    func rejectsPrefixCollision() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("iv-prefix-\(UUID().uuidString)")
        let root = base.appendingPathComponent("root")
        let sibling = base.appendingPathComponent("root2")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let escapedFile = sibling.appendingPathComponent("secret.png")
        try Data([1]).write(to: escapedFile)

        #expect(throws: ViewerError.pathEscapeRejected) {
            _ = try PathGuard.validateContainedRegularFile(escapedFile, inside: root)
        }
    }

    @Test("Rejects symbolic links inside root")
    func rejectsSymlink() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("iv-sym-\(UUID().uuidString)")
        let root = base.appendingPathComponent("root")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }

        let target = base.appendingPathComponent("outside.png")
        try Data([1]).write(to: target)
        let link = root.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        #expect(throws: ViewerError.symlinkRejected) {
            _ = try PathGuard.validateContainedRegularFile(link, inside: root)
        }
    }
}
