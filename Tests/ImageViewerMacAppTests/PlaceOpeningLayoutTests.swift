import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

@Suite("027 PlaceOpening layout bounds and classification (T012, T015)", .serialized)
@MainActor
struct PlaceOpeningLayoutTests {
    private static let sourceRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/ImageViewerMacApp")

    private func localized(_ key: String, language: String) throws -> String {
        let url = Self.sourceRoot.appendingPathComponent("Resources/\(language).lproj/Localizable.strings")
        let table = try #require(NSDictionary(contentsOf: url) as? [String: String])
        return try #require(table[key], "Missing key \(key) in \(language)")
    }

    @Test("Waiting notice for a folder with a long name fits bounds in ko and en", arguments: ["ko", "en"])
    func folderWaitingNoticeFitsBounds(language: String) throws {
        let noticeFormat = try localized("archive.opening.notice", language: language)
        let cancelTitle = try localized("batch.cancel", language: language)
        let longFolderName = language == "ko"
            ? String(repeating: "아주 긴 폴더 이름_테스트_", count: 12) + "최종"
            : String(repeating: "very_long_folder_name_sample_", count: 10) + "final"
        let text = String(format: noticeFormat, longFolderName)

        let host = NSHostingView(rootView: ArchiveOpeningNotice(text: text, cancelTitle: cancelTitle) {})
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize

        #expect(size.width > 0 && size.width <= 480, "width=\(size.width) out of bounds for \(language)")
        #expect(size.height > 0 && size.height <= 60, "height=\(size.height) out of bounds for \(language)")
    }

    @Test("Notice transitions hidden -> visible -> hidden keep container layout within bounds", arguments: ["ko", "en"])
    func noticeVisibilityTransitions(language: String) throws {
        struct Container: View {
            let noticeText: String?
            let cancelTitle: String

            var body: some View {
                ZStack(alignment: .bottom) {
                    Color.clear
                        .frame(width: 640, height: 200)
                    if let noticeText {
                        ArchiveOpeningNotice(text: noticeText, cancelTitle: cancelTitle) {}
                            .padding(.bottom, 16)
                    }
                }
            }
        }

        let noticeFormat = try localized("archive.opening.notice", language: language)
        let cancelTitle = try localized("batch.cancel", language: language)
        let longFolderName = String(repeating: "FolderLongSegment_", count: 14) + "End"
        let text = String(format: noticeFormat, longFolderName)

        let host = NSHostingView(rootView: Container(noticeText: nil, cancelTitle: cancelTitle))
        host.layoutSubtreeIfNeeded()
        let hiddenSize = host.fittingSize
        #expect(hiddenSize.width <= 640 && hiddenSize.height <= 200)

        host.rootView = Container(noticeText: text, cancelTitle: cancelTitle)
        host.layoutSubtreeIfNeeded()
        let visibleSize = host.fittingSize
        #expect(visibleSize.width <= 640 && visibleSize.height <= 200)

        host.rootView = Container(noticeText: nil, cancelTitle: cancelTitle)
        host.layoutSubtreeIfNeeded()
        let hiddenAgainSize = host.fittingSize
        #expect(hiddenAgainSize == hiddenSize)
    }

    @Test("Localization keys for place opening are present and neutral in ko and en", arguments: ["ko", "en"])
    func localizationKeysAreNeutral(language: String) throws {
        let unread = try localized("error.placeUnread", language: language)
        let wait = try localized("archive.opening.wait", language: language)

        #expect(unread.contains("%@"))
        if language == "en" {
            #expect(wait == "Try again when the folder or archive has opened.")
            #expect(unread == "“%@” could not be read. Try again later.")
        } else {
            #expect(wait == "폴더나 압축 파일이 열린 뒤 다시 시도하세요.")
            #expect(unread == "“%@” 항목을 읽지 못했습니다. 나중에 다시 시도해 주세요.")
        }
    }

    @Test("PlaceOpening supports folder, archive, and search kinds and ArchiveOpening alias")
    func placeOpeningKindsAndAlias() {
        let folderURL = URL(fileURLWithPath: "/tmp/example-folder")
        let folderOpening = PlaceOpening(url: folderURL, kind: .folder, tornDownVideoID: nil)
        #expect(folderOpening.kind == .folder)
        #expect(folderOpening.name == "example-folder")
        #expect(!folderOpening.isNoticeVisible)
        #expect(folderOpening.tornDownVideoID == nil)

        let archiveOpening: ArchiveOpening = PlaceOpening(url: URL(fileURLWithPath: "/tmp/book.cbz"), tornDownVideoID: "vid-1")
        #expect(archiveOpening.kind == .archive)
        #expect(archiveOpening.name == "book.cbz")
        #expect(archiveOpening.tornDownVideoID == "vid-1")

        let searchOpening = PlaceOpening(
            name: "sunset",
            kind: .search,
            watch: FileWatch(path: "/tmp"),
            tornDownVideoID: nil
        )
        #expect(searchOpening.kind == .search)
        #expect(searchOpening.name == "sunset")
    }

    @Test("archiveErrorMessageKey distinguishes unreadable place errors from corrupt archives")
    func errorClassification() {
        let unreadableErrors: [Error] = [
            ViewerError.fileReadFailed,
            ViewerError.helperTimedOut,
            ViewerError.helperCrashed,
            ViewerError.sandboxAccessDenied
        ]
        for error in unreadableErrors {
            #expect(archiveErrorMessageKey(for: error) == "error.placeUnread", "Expected error.placeUnread for \(error)")
        }

        let corruptErrors: [Error] = [
            ViewerError.unsupportedFormat,
            ViewerError.spoofedOrScriptablePayload,
            ViewerError.symlinkRejected,
            ViewerError.pathEscapeRejected,
            ViewerError.decodeFailed,
            ArchiveError.corruptArchive,
            ArchiveError.unsupportedCompression
        ]
        for error in corruptErrors {
            #expect(archiveErrorMessageKey(for: error) == "error.archiveCorrupt", "Expected error.archiveCorrupt for \(error)")
        }
    }

    @Test("Injected delay clock controls notice visibility transition without real sleeping")
    func injectedDelayClock() async throws {
        final class Gate: @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<Void, Never>?
            private var opened = false

            func wait() async {
                await withCheckedContinuation { cont in
                    lock.lock()
                    if opened {
                        lock.unlock()
                        cont.resume()
                    } else {
                        continuation = cont
                        lock.unlock()
                    }
                }
            }

            func open() {
                lock.lock()
                opened = true
                let cont = continuation
                continuation = nil
                lock.unlock()
                cont?.resume()
            }
        }

        let gate = Gate()
        let timeoutGate = Gate()
        let timeoutDelay = MacViewerModel.folderTimeoutDelay
        let previousClock = MacViewerModel.openingNoticeClock
        MacViewerModel.openingNoticeClock = PlaceOpeningClock(
            now: { .now },
            sleep: { duration in
                if duration >= timeoutDelay {
                    await timeoutGate.wait()
                } else {
                    await gate.wait()
                }
            }
        )
        defer {
            timeoutGate.open()
            MacViewerModel.openingNoticeClock = previousClock
        }

        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("place-opening-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let context = ViewerAppContext(settingsStore: SettingsStore(fileURL: tempRoot.appendingPathComponent("settings.json")))
        let model = MacViewerModel(context: context)
        let id = try #require(model.beginPlaceOpening(url: tempRoot, kind: .folder))
        #expect(model.archiveOpening?.id == id)
        #expect(model.archiveOpening?.kind == .folder)
        #expect(model.archiveOpeningNotice == nil)

        gate.open()
        let deadline = ContinuousClock.now + .seconds(2)
        while model.archiveOpeningNotice == nil && ContinuousClock.now < deadline {
            await Task.yield()
        }
        #expect(model.archiveOpeningNotice != nil)

        model.cancelArchiveOpening()
        #expect(model.archiveOpening == nil)
        #expect(model.archiveOpeningNotice == nil)
    }
}
