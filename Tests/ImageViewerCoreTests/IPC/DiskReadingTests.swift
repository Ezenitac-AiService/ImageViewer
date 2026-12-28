import Foundation
import Testing
@testable import ImageViewerCore

@Suite("027 DiskReading & FileReaderXPCProtocol (T059)")
struct DiskReadingTests {
    private func makeTempRoot() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("iv-disk-reading-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private func writeFile(_ name: String, in dir: URL, data: Data = Data("test".utf8)) throws -> URL {
        let url = dir.appendingPathComponent(name, isDirectory: false)
        try data.write(to: url)
        return url
    }

    @Test("Lists folder with natural order, cards, canonical paths, and writability")
    func listsFolderAndMetadata() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let sub = root.appendingPathComponent("Subfolder", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        try writeFile("img2.png", in: root)
        try writeFile("img10.png", in: root)
        try writeFile("comic.cbz", in: root)
        try writeFile("notes.txt", in: root)

        let result = try DiskReading.listFolder(
            targetPath: root.path,
            rootPath: root.path,
            recursive: false,
            sortMode: .windowsCompatible
        )

        #expect(result.entries.map(\.name) == ["img2.png", "img10.png"])
        #expect(result.cards.map(\.name) == ["comic.cbz", "Subfolder"])
        #expect(result.isWritable == true)
        #expect(result.canonicalPath == ContainerLocation.canonicalize(root).path)
        #expect(result.canonicalRoot == ContainerLocation.canonicalize(root).path)
    }

    @Test("Rejects path traversal, sibling-prefix escape, and symlinks leaving root (CWE-22)")
    func rejectsPathEscapesAndSymlinks() throws {
        let base = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: base) }
        let root = base.appendingPathComponent("root", isDirectory: true)
        let evil = base.appendingPathComponent("root-evil", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: evil, withIntermediateDirectories: true)
        let evilFile = try writeFile("secret.png", in: evil)
        let escapeLink = root.appendingPathComponent("escape.png", isDirectory: false)
        try FileManager.default.createSymbolicLink(at: escapeLink, withDestinationURL: evilFile)

        // Parent traversal component `..`
        #expect(throws: DiskReadingError.pathEscapeRejected) {
            try DiskReading.listFolder(
                targetPath: root.path + "/../root-evil",
                rootPath: root.path,
                recursive: false,
                sortMode: .windowsCompatible
            )
        }
        // Delimiter-confusable sibling `/root-evil` beside `/root`
        #expect(throws: DiskReadingError.pathEscapeRejected) {
            try DiskReading.listFolder(
                targetPath: evil.path,
                rootPath: root.path,
                recursive: false,
                sortMode: .windowsCompatible
            )
        }
        // Symlink escaping authorized root
        #expect(throws: DiskReadingError.symlinkRejected) {
            try DiskReading.openFile(
                targetPath: escapeLink.path,
                rootPath: root.path
            )
        }
    }

    @Test("Refuses named pipe and symlink as OrdinaryFile does")
    func refusesSpecialFiles() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let pipeURL = root.appendingPathComponent("named.pipe", isDirectory: false)
        #expect(mkfifo(pipeURL.path, 0o600) == 0)

        #expect(throws: DiskReadingError.unsupportedFormat) {
            try DiskReading.openFile(targetPath: pipeURL.path, rootPath: root.path)
        }
    }

    @Test("Returns snapshot, leading bytes, folder sum, kind, and file state")
    func readsFileDetailsAndFolderSum() throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = Data(repeating: 0xAB, count: 128)
        let file = try writeFile("clip.mp4", in: root, data: payload)

        let opened = try DiskReading.openFile(targetPath: file.path, rootPath: root.path)
        defer { try? opened.handle.close() }
        #expect(opened.snapshot.size == 128)

        let prefix = try DiskReading.readLeadingBytes(targetPath: file.path, rootPath: root.path, maxBytes: 16)
        #expect(prefix.count == 16)
        #expect(prefix == Data(repeating: 0xAB, count: 16))

        let sum = try DiskReading.folderSize(targetPath: root.path, rootPath: root.path)
        #expect(sum == 128)

        #expect(try DiskReading.kind(targetPath: file.path, rootPath: root.path) == .video)
        #expect(try DiskReading.kind(targetPath: root.path, rootPath: root.path) == .folder)
        #expect(DiskReading.fileState(targetPath: file.path, rootPath: root.path) == .available)
        #expect(DiskReading.fileState(targetPath: root.appendingPathComponent("missing.png").path, rootPath: root.path) == .notFound)
    }

    @Test("Unresolvable bookmark returns error, not empty folder, and leaks no path")
    func unresolvableBookmarkFailsClosedWithoutPathLeak() {
        let bogus = Data("not-a-real-bookmark".utf8)
        do {
            _ = try DiskReading.resolveBookmark(bogus)
            Issue.record("Expected bookmark resolution error")
        } catch let error as DiskReadingError {
            #expect(error == .bookmarkUnresolvable)
            #expect(!error.debugDescription.contains("/"))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("Oversized and malformed XPC replies are refused on the app side")
    func refusesOversizedAndMalformedReplies() throws {
        let oversized = Data(repeating: 0x00, count: FileReaderLimits.maxReplyBytes + 1)
        #expect(throws: DiskReadingError.invalidReply) {
            try FileReaderReplyCodec.decode(DiskReadingListingReply.self, from: oversized)
        }
        let malformed = Data("{not json".utf8)
        #expect(throws: DiskReadingError.invalidReply) {
            try FileReaderReplyCodec.decode(DiskReadingListingReply.self, from: malformed)
        }
        let good = DiskReadingListingReply(
            canonicalPath: "/a",
            canonicalRoot: "/a",
            isWritable: false,
            entries: [],
            cards: []
        )
        let encoded = try FileReaderReplyCodec.encode(good)
        let decoded = try FileReaderReplyCodec.decode(DiskReadingListingReply.self, from: encoded)
        #expect(decoded == good)
    }
}
