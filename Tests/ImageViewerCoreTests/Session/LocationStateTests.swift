import Foundation
import Testing
@testable import ImageViewerCore

/// `019` T171 (contract C6): only an ordinary file is a file. A named pipe would hold whoever reads it.
@Suite("019 What a location is (T171)")
struct LocationStateTests {
    private func withFolder(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("iv-state-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    @Test("A file, a folder, a pipe, and a device")
    func kinds() throws {
        try withFolder { root in
            let (file, pipe) = (root.appendingPathComponent("a.png"), root.appendingPathComponent("b.png"))
            try Data([1]).write(to: file)
            try #require(mkfifo(pipe.path, 0o600) == 0)
            #expect(LocationState.of(file, isFolder: false) == .available && LocationState.of(file, isFolder: true) == .notFound)
            #expect(LocationState.of(root, isFolder: true) == .available && LocationState.of(root, isFolder: false) == .notFound)
            for other in [pipe, URL(fileURLWithPath: "/dev/null")] {
                #expect(LocationState.of(other, isFolder: false) == .notFound && LocationState.of(other, isFolder: true) == .notFound, "\(other.path)")
            }
        }
    }
}
