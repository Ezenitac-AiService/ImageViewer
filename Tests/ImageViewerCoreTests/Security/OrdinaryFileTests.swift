import Foundation
import Testing
@testable import ImageViewerCore

@Suite("027 OrdinaryFile errno mapping and fileReadFailed (T057)")
struct OrdinaryFileTests {
    @Test("mapErrno separates permission, symlink, special file, and read errors")
    func mapErrnoSeparatesCategories() {
        #expect(OrdinaryFile.mapErrno(EACCES) == .sandboxAccessDenied)
        #expect(OrdinaryFile.mapErrno(EPERM) == .sandboxAccessDenied)
        #expect(OrdinaryFile.mapErrno(ELOOP) == .symlinkRejected)
        #expect(OrdinaryFile.mapErrno(EOPNOTSUPP) == .unsupportedFormat)
        #expect(OrdinaryFile.mapErrno(ENOENT) == .fileReadFailed)
        #expect(OrdinaryFile.mapErrno(ENOTDIR) == .fileReadFailed)
        #expect(OrdinaryFile.mapErrno(ENXIO) == .fileReadFailed)
        #expect(OrdinaryFile.mapErrno(EIO) == .fileReadFailed)
        #expect(OrdinaryFile.mapErrno(ESTALE) == .fileReadFailed)
    }

    @Test("open maps missing file to fileReadFailed, symlink to symlinkRejected, and non-regular files to unsupportedFormat")
    func openErrorMapping() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-ord-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let missing = dir.appendingPathComponent("missing.png")
        #expect(throws: ViewerError.fileReadFailed) { _ = try OrdinaryFile.open(missing) }

        let regular = dir.appendingPathComponent("real.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: regular)
        let handle = try OrdinaryFile.open(regular)
        try handle.close()

        let link = dir.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: regular)
        #expect(throws: ViewerError.symlinkRejected) { _ = try OrdinaryFile.open(link) }

        let pipe = dir.appendingPathComponent("pipe.png")
        try #require(mkfifo(pipe.path, 0o600) == 0)
        #expect(throws: ViewerError.unsupportedFormat) { _ = try OrdinaryFile.open(pipe) }

        #expect(throws: ViewerError.unsupportedFormat) { _ = try OrdinaryFile.open(dir) }
    }

    @Test("LocalizedStrings provides ko and en messages for fileReadFailed")
    func localizedFileReadFailedMessages() {
        #expect(LocalizedStrings.message(for: .fileReadFailed, locale: .en) == "The file could not be read. Try again later.")
        #expect(LocalizedStrings.message(for: .fileReadFailed, locale: .ko) == "파일을 읽지 못했습니다. 나중에 다시 시도해 주세요.")
    }
}
