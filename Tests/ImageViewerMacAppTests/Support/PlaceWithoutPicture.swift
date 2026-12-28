import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

/// Locations that open without an image to show at once (`019` T115).
enum PlaceWithoutPicture: CaseIterable, Sendable { case emptyFolder, encryptedArchive, video }

extension SessionFixture {
    /// Opens the place in this window and waits until the window is there.
    @MainActor
    func openWithoutPicture(_ place: PlaceWithoutPicture, in model: MacViewerModel) async throws {
        switch place {
        case .emptyFolder:
            let empty = root.appendingPathComponent("empty", isDirectory: true)
            try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
            #expect(await model.openFolderAndWait(url: empty, persistBookmark: false, acquireSecurityScope: false))
        case .encryptedArchive:
            model.openArchive(url: try zip(["img001.png"], password: "pass 1"))
            #expect(await waitUntil { model.isArchivePasswordPresented })
        case .video:
            let video = b.appendingPathComponent("film.mp4")
            try Data("not a film".utf8).write(to: video)
            model.openSingleVideo(url: video)
        }
    }
}
