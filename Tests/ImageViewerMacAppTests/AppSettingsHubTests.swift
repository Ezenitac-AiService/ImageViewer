import Foundation
import Testing
@testable import ImageViewerCore
@testable import ImageViewerMacApp

private final class FailingStore: SettingsPersisting, @unchecked Sendable {
    func load() -> SettingsLoadResult { SettingsLoadResult(settings: .default) }
    func save(_ settings: AppSettings) throws { throw ViewerError.settingsCorruptedOrOversized }
}

/// `019` T006 (contract C1, FR-001a, R3).
@Suite("019 AppSettingsHub (T006)", .serialized)
@MainActor
struct AppSettingsHubTests {
    // MARK: Hub

    @Test("A Settings-window change reaches every session, per-tab options included")
    func settingsWindowReachesAll() throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let (one, two) = (f.session(), f.session())
        two.updateGallerySettings { $0.thumbnailCardSize = 300 }
        let grid = BrowserLayoutStyle.allCases.first { $0 != one.settings.browserLayoutStyle }!
        f.context.settings.update {
            $0.wheelSensitivity = 5
            $0.locale = .en
            $0.slideshowIntervalSeconds = 7
            $0.browserLayoutStyle = grid
        }
        for model in [one, two] {
            #expect(model.settings.wheelSensitivity == 5)
            #expect(model.session.localePreference == .en)
            #expect(model.session.slideshowIntervalSeconds == 7)
            #expect(model.settings.browserLayoutStyle == grid)
        }
        #expect(two.settings.thumbnailCardSize == 300)
        #expect(one.settings.thumbnailCardSize == AppSettings.defaultThumbnailCardSize)
        #expect(f.store.load().settings.wheelSensitivity == 5)
    }

    @Test("A failed save keeps the value in memory and reports the error")
    func failedSave() {
        let context = ViewerAppContext(settingsStore: FailingStore(), locationAccess: .direct)
        let model = MacViewerModel(context: context)
        context.settings.messageTarget = model
        context.settings.update { $0.wheelSensitivity = 4 }
        #expect(model.settings.wheelSensitivity == 4)
        #expect(model.diagnosticMessage != nil)
    }

    // MARK: Sessions

    @Test("A per-tab change stays in its session and becomes the default of a new one")
    func perTabChange() throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let (one, two) = (f.session(), f.session())
        let before = two.settings
        one.setBrowserSort(key: .fileSize, ascending: false)
        one.updateGallerySettings { $0.thumbnailCardSize = 260 }
        one.toggleZoomLock()
        #expect(two.settings == before)
        let three = f.session()
        #expect(three.settings.browserSortKey == .fileSize)
        #expect(!three.settings.browserSortAscending)
        #expect(three.settings.thumbnailCardSize == 260)
        #expect(three.settings.zoomLockEnabled)
        #expect(f.store.load().settings.thumbnailCardSize == 260)
    }

    @Test("Strip mode, HDR, and name order changed from one session reach every session")
    func toolbarOptionsAreAppWide() throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let (one, two) = (f.session(), f.session())
        let hdr = two.settings.hdrDisplayEnabled
        let strip = two.settings.thumbnailStripMode
        let order = NaturalSortMode.allCases.first { $0 != two.settings.naturalSortMode }!
        one.cycleThumbnailStripMode()
        one.toggleHDRDisplay()
        one.setNameSortMode(order)
        #expect(two.settings.thumbnailStripMode == strip.nextMode())
        #expect(two.settings.hdrDisplayEnabled == !hdr)
        #expect(two.settings.naturalSortMode == order)
    }

    @Test("Interleaved changes from two sessions lose nothing")
    func interleaved() throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let (one, two) = (f.session(), f.session())
        one.updateGallerySettings { $0.thumbnailCardSize = 200 }
        two.updateGallerySettings { $0.wheelSensitivity = 5 }
        two.setBrowserSort(key: .fileSize, ascending: true)
        one.updateGallerySettings { $0.edgeClickNavigationEnabled = true }
        let saved = f.store.load().settings
        #expect(saved.thumbnailCardSize == 200)
        #expect(saved.wheelSensitivity == 5)
        #expect(saved.browserSortKey == .fileSize)
        #expect(saved.edgeClickNavigationEnabled)
        #expect(one.settings.browserSortKey == .name)
    }

    @Test("Subfolder listing turned off by a folder change stays in that tab")
    func automaticRecursiveOff() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let one = await f.session(showing: f.a)
        let two = await f.session(showing: f.a)
        f.context.settings.update { $0.recursiveSubfoldersEnabled = true; $0.keepRecursiveAcrossFolders = false }
        #expect(one.isRecursiveEffective && two.isRecursiveEffective)
        #expect(await waitUntil { one.session.entries.count == 7 && two.session.entries.count == 7 })
        let location = try #require(ContainerLocation.folder(f.nested, authorizedRoot: f.a))
        await one.openContainer(location, origin: .user)
        #expect(!one.isRecursiveEffective)
        #expect(two.isRecursiveEffective)
        #expect(f.context.settings.settings.recursiveSubfoldersEnabled)
    }

    @Test("The last folder is the one opened most recently in any tab")
    func lastFolder() async throws {
        let f = try SessionFixture.build()
        defer { f.cleanUp() }
        let (one, two) = (f.session(), f.session())
        await one.openFolderAndWait(url: f.a, persistBookmark: true)
        let first = f.store.load().settings.lastFolderBookmarkData
        await two.openFolderAndWait(url: f.b, persistBookmark: true)
        let second = f.store.load().settings.lastFolderBookmarkData
        #expect(first != nil && second != nil && first != second)
        one.updateGallerySettings { $0.wheelSensitivity = 2 }
        #expect(f.store.load().settings.lastFolderBookmarkData == second)
    }
}
