import AppKit
import ImageViewerCore
import SwiftUI
import Testing
@testable import ImageViewerMacApp

@Suite("⌘⇧T waiting notice, Cancel, closing tab, and timeout (027 T016/T021)", .serialized)
@MainActor
struct ReopenClosedTabWaitingTests {
    private func place(_ url: URL) -> ClosedTabRecord {
        ClosedTabRecord(location: .folder(ContainerLocation.canonicalize(url)), currentItemID: nil, viewMode: .browser)
    }

    private func openAndCloseTab(
        _ f: WindowFixture,
        folder: URL
    ) async throws {
        let tab = try #require(f.coordinator.openTab(place(folder)))
        #expect(await waitUntil { tab.model.madeFor == nil && tab.model.archiveOpening == nil })
        tab.window.close()
    }

    private func tabs(_ f: WindowFixture) -> [String] {
        (f.coordinator.tabGroups.first ?? []).map { $0.model.place?.url.lastPathComponent ?? "-" }
    }

    @Test("No waiting text before 1 s; after 1 s shows tab.waiting with Cancel and announces it in front tab (ko & en)",
          arguments: [AppLocale.ko, AppLocale.en])
    func noticeAppearsAfterOneSecondAndAnnounces(locale: AppLocale) async throws {
        let volume = SilentVolume()
        let f = try WindowFixture(locations: volume.access)
        defer { f.cleanUp() }
        defer { volume.answer() }

        let c = f.coordinator
        c.context.settings.update { $0.locale = locale }
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.front.model != nil })
        #expect(await f.shown())
        let front = try #require(c.front.model)

        try await openAndCloseTab(f, folder: f.files.b)
        volume.silence(["B"])

        var announcements: [String] = []
        front.gallery.announce = { text, _ in announcements.append(text) }

        c.reopenClosedTab()

        // Before 1 s: no waiting text and no waiting announcement.
        let expected = String(format: front.localized("tab.waiting"), "B")
        try await Task.sleep(for: .milliseconds(300))
        #expect(front.archiveOpeningNotice == nil)
        #expect(!announcements.contains(expected))

        // After 1 s: shows `tab.waiting` with the place name and announces it once.
        #expect(await waitUntil(timeout: .seconds(2)) { front.archiveOpeningNotice != nil })
        #expect(front.archiveOpeningNotice == expected)
        #expect(announcements.filter { $0 == expected }.count == 1)

        // Verify notice clears when lookup ends at timeout (2 s) and message + place in list are kept.
        #expect(await waitUntil(timeout: .seconds(3)) {
            front.gallery.notice?.kind == .closedTabUnavailable
        })
        #expect(front.archiveOpeningNotice == nil)
        #expect(front.gallery.notice?.text == String(format: front.localized("missing.noAnswer"), "B"))
        #expect(c.closedTabs.records.map(\.url.lastPathComponent) == ["B"])
    }

    @Test("Layout of ⌘⇧T waiting notice with Cancel in Korean and English with a long name",
          arguments: [AppLocale.ko, AppLocale.en])
    func waitingNoticeLayoutLongName(locale: AppLocale) throws {
        let longName = "VeryLongExternalVolumeFolderNameForReopenClosedTabNoticeLayoutCheck_20261228_ABCDEFGHIJKLMNOP"
        let text = String(format: AppLanguage.text("tab.waiting", in: locale), longName)
        let cancelTitle = AppLanguage.text("batch.cancel", in: locale)

        let host = NSHostingView(rootView: ArchiveOpeningNotice(text: text, cancelTitle: cancelTitle) {})
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width <= 480)
        #expect(host.fittingSize.height <= 60)
        #expect(host.fittingSize.width > 0 && host.fittingSize.height > 0)
    }

    @Test("Cancel leaves the closed tab in its place even when another tab was closed meanwhile, and ends queued presses")
    func cancelKeepsPlaceAndEndsQueue() async throws {
        let volume = SilentVolume()
        let f = try WindowFixture(locations: volume.access)
        defer { f.cleanUp() }
        defer { volume.answer() }

        let c = f.coordinator
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.front.model != nil })
        #expect(await f.shown())
        let front = try #require(c.front.model)

        // Stack order (newest first): [B, nested]
        try await openAndCloseTab(f, folder: f.files.nested)
        try await openAndCloseTab(f, folder: f.files.b)
        #expect(c.closedTabs.records.map(\.url.lastPathComponent) == ["B", "nested"])

        // Silence B and press ⌘⇧T twice so the second press waits behind B.
        // Let in-flight async lookup from opening/closing `nested` and `B` finish before snapshotting `looksBefore`.
        try await Task.sleep(for: .milliseconds(150))
        volume.silence(["B"])
        let looksBefore = volume.looks(at: "nested")
        c.reopenClosedTab()
        c.reopenClosedTab()

        // Wait until the waiting notice appears after 1 s.
        #expect(await waitUntil(timeout: .seconds(2)) { front.archiveOpeningNotice != nil })

        // Close another tab (C) while B is waiting -> stack is now [C, B, nested].
        let cFolder = f.files.root.appendingPathComponent("C", isDirectory: true)
        try FileManager.default.createDirectory(at: cFolder, withIntermediateDirectories: true)
        let cTab = try #require(c.openTab(place(cFolder)))
        #expect(await waitUntil { cTab.model.madeFor == nil && cTab.model.archiveOpening == nil })
        cTab.window.close()
        #expect(c.closedTabs.records.map(\.url.lastPathComponent) == ["C", "B", "nested"])

        // Cancel the waiting ⌘⇧T notice.
        front.cancelArchiveOpening()
        await c.reopening?.value

        // B stays in its exact place between C and nested, and the queued press behind it did not run.
        #expect(front.archiveOpeningNotice == nil)
        #expect(c.closedTabs.records.map(\.url.lastPathComponent) == ["C", "B", "nested"])
        #expect(volume.looks(at: "nested") == looksBefore)
        #expect(front.gallery.notice == nil)
    }

    @Test("Closing the tab showing the ⌘⇧T notice does not end the lookup")
    func closingTabWithNoticeDoesNotCancelLookup() async throws {
        let volume = SilentVolume()
        let f = try WindowFixture(locations: volume.access)
        defer { f.cleanUp() }
        defer { volume.answer() }

        let c = f.coordinator
        c.open([f.files.a])
        #expect(await waitUntil { !c.hasPendingExternalOpens && c.front.model != nil })
        #expect(await f.shown())

        let otherTab = try #require(c.openTab(place(f.files.nested)))
        #expect(await waitUntil { otherTab.model.madeFor == nil && otherTab.model.archiveOpening == nil })
        let otherModel = otherTab.model

        try await openAndCloseTab(f, folder: f.files.b)
        volume.silence(["B"])

        // `otherTab` is now in front and will show the notice after 1 s.
        c.reopenClosedTab()
        #expect(await waitUntil(timeout: .seconds(2)) { otherModel.archiveOpeningNotice != nil })

        // Close the tab showing the notice; the lookup must continue.
        otherTab.window.close()
        #expect(await waitUntil { tabs(f) == ["A"] })

        // Let the volume answer before the 2 s timeout expires.
        volume.answer()
        await c.reopening?.value

        #expect(await waitUntil { tabs(f) == ["A", "B"] })
        #expect(c.closedTabs.records.map(\.url.lastPathComponent) == ["nested"])
    }
}
