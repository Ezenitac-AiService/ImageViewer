import Foundation
import Testing
@testable import ImageViewerCore

@Suite("018 SelectionInfoSummary (T043, contract C9)")
struct SelectionInfoSummaryTests {
    private func descriptor(_ name: String, compressed: UInt64, uncompressed: UInt64) -> ArchiveEntryDescriptor {
        ArchiveEntryDescriptor(id: name, displayName: name, localHeaderOffset: 0, compressedSize: compressed,
                               uncompressedSize: uncompressed, compressionMethod: 8, generalPurposeFlags: 0, crc32: 0)
    }

    private func snapshot() -> ImageInfoSnapshot {
        ImageInfoSnapshot(url: URL(fileURLWithPath: "/tmp/a.png"),
                          metadata: ImageMetadata(format: .png, pixelWidth: 4, pixelHeight: 3, frameCount: 1,
                                                  fileSizeBytes: 10, exifOrientation: .up), zoomScale: 1)
    }

    @Test("Kind counts and immediate bytes; folders wait for the background sum")
    func countsAndTotals() {
        var summary = SelectionInfoSummary(items: [
            .init(name: "a.png", kind: .image, fileSize: 100),
            .init(name: "b.mp4", kind: .video, fileSize: 200),
            .init(name: "c.cbz", kind: .archive(.cbz), fileSize: 300),
            .init(name: "sub", kind: .folder, fileSize: nil),
        ], isInsideArchive: false)
        #expect(summary.count == 4)
        #expect(summary.kindCounts == [.image: 1, .video: 1, .archive: 1, .folder: 1])
        #expect(summary.immediateBytes == 600)
        #expect(summary.isCalculating)
        #expect(summary.totalBytes == 600)
        summary.updateFolderBytes(.calculating(partial: 50))
        #expect(summary.isCalculating)
        summary.updateFolderBytes(.complete(1_000))
        #expect(summary.totalBytes == 1_600)
        #expect(!summary.isCalculating)
        // A final state never changes again.
        summary.updateFolderBytes(.cancelled)
        #expect(summary.folderBytes == .complete(1_000))
        #expect(summary.archiveCompressedBytes == nil)
    }

    @Test("Folder states: cancelled and failed are final; no folders means not needed")
    func folderStates() {
        var withFolder = SelectionInfoSummary(items: [.init(name: "sub", kind: .folder, fileSize: nil)], isInsideArchive: false)
        withFolder.updateFolderBytes(.cancelled)
        withFolder.updateFolderBytes(.complete(5))
        #expect(withFolder.folderBytes == .cancelled)
        var failed = SelectionInfoSummary(items: [.init(name: "sub", kind: .folder, fileSize: nil)], isInsideArchive: false)
        failed.updateFolderBytes(.failed)
        #expect(failed.totalBytes == 0)
        let none = SelectionInfoSummary(items: [.init(name: "a.png", kind: .image, fileSize: 1)], isInsideArchive: false)
        #expect(none.folderBytes == .notNeeded)
    }

    @Test("Single-image details only for exactly one image")
    func single() {
        var one = SelectionInfoSummary(items: [.init(name: "a.png", kind: .image, fileSize: 1)], isInsideArchive: false)
        one.attachSingle(snapshot(), captureDate: Date(timeIntervalSince1970: 0))
        #expect(one.single?.pixelWidth == 4)
        #expect(one.singleCaptureDate != nil)
        var two = SelectionInfoSummary(items: [
            .init(name: "a.png", kind: .image, fileSize: 1), .init(name: "b.png", kind: .image, fileSize: 1),
        ], isInsideArchive: false)
        two.attachSingle(snapshot())
        #expect(two.single == nil)
        var video = SelectionInfoSummary(items: [.init(name: "v.mp4", kind: .video, fileSize: 1)], isInsideArchive: false)
        video.attachSingle(snapshot())
        #expect(video.single == nil)
    }

    @Test("Inside an archive: uncompressed total plus compressed secondary")
    func archive() {
        let summary = SelectionInfoSummary(items: [
            .init(name: "p1.png", kind: .image, fileSize: 1, archiveEntry: descriptor("p1.png", compressed: 40, uncompressed: 100)),
            .init(name: "p2.png", kind: .image, fileSize: 1, archiveEntry: descriptor("p2.png", compressed: 60, uncompressed: 250)),
        ], isInsideArchive: true)
        #expect(summary.immediateBytes == 350)
        #expect(summary.archiveCompressedBytes == 100)
        #expect(summary.folderBytes == .notNeeded)
    }

    @Test("Sample names are redacted basenames")
    func names() {
        let summary = SelectionInfoSummary(items: [.init(name: "a.png", kind: .image, fileSize: 1)], isInsideArchive: false)
        #expect(summary.sampleNames == [LogRedactor.sanitize("a.png")])
    }
}
