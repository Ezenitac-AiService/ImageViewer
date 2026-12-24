import Foundation
import Testing
@testable import ImageViewerCore

@Suite("SettingsStore Persistence & Security Tests")
struct SettingsStoreTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Round-trips valid AppSettings atomically")
    func roundTripSaveAndLoad() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("settings.json")
        let store = SettingsStore(fileURL: fileURL)

        let custom = AppSettings(
            schemaVersion: 1,
            locale: .ko,
            maxPixelMegapixels: 250,
            slideshowIntervalSeconds: 5.0,
            lastFolderBookmarkData: nil
        )
        try store.save(custom)

        let loaded = store.load()
        #expect(loaded.settings == custom)
        #expect(loaded.recoveredFromError == nil)
    }

    @Test("Clamps out-of-range settings values safely")
    func clampsOutOfRangeValues() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("settings.json")
        let store = SettingsStore(fileURL: fileURL)

        let json = """
        {"schemaVersion":1,"locale":"en","maxPixelMegapixels":99999,"slideshowIntervalSeconds":0.01}
        """
        try Data(json.utf8).write(to: fileURL)

        let loaded = store.load()
        #expect(loaded.settings.maxPixelMegapixels == 1000)
        #expect(loaded.settings.slideshowIntervalSeconds == 0.5)
        #expect(loaded.settings.locale == .en)
    }

    @Test("Rejects oversized settings files (> 64 KB) and recovers to defaults")
    func rejectsOversizedFile() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("settings.json")
        let store = SettingsStore(fileURL: fileURL)

        let oversized = Data(repeating: 0x20, count: 65_537)
        try oversized.write(to: fileURL)

        let loaded = store.load()
        #expect(loaded.settings == .default)
        #expect(loaded.recoveredFromError == .settingsCorruptedOrOversized)
    }

    @Test("Rejects symlinked settings.json on load and save")
    func rejectsSymlinkSettings() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appendingPathComponent("real.json")
        try Data("{}".utf8).write(to: target)
        let link = dir.appendingPathComponent("settings.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        let store = SettingsStore(fileURL: link)
        let loaded = store.load()
        #expect(loaded.settings == .default)
        #expect(loaded.recoveredFromError == .symlinkRejected)

        #expect(throws: ViewerError.symlinkRejected) {
            try store.save(.default)
        }
    }

    @Test("Recovers cleanly from unknown schemaVersion or truncated JSON")
    func recoversFromCorruptOrUnknownSchema() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("settings.json")
        let store = SettingsStore(fileURL: fileURL)

        try Data(#"{"schemaVersion":99}"#.utf8).write(to: fileURL)
        let v99 = store.load()
        #expect(v99.settings == .default)
        #expect(v99.recoveredFromError == .settingsCorruptedOrOversized)

        try Data("{broken".utf8).write(to: fileURL)
        let broken = store.load()
        #expect(broken.settings == .default)
        #expect(broken.recoveredFromError == .settingsCorruptedOrOversized)
    }

    @Test("Loads legacy 007 settings JSON cleanly with default transition fields and safe enum fallback")
    func backwardCompatibilityAndUnknownTransitionFallback() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("settings.json")
        let store = SettingsStore(fileURL: fileURL)

        let legacy007 = #"{"schemaVersion":1,"locale":"ko","maxPixelMegapixels":200,"slideshowIntervalSeconds":4.0}"#
        try Data(legacy007.utf8).write(to: fileURL)
        let loadedLegacy = store.load()
        #expect(loadedLegacy.recoveredFromError == nil)
        #expect(loadedLegacy.settings.slideshowTransitionEffect == .crossfade)
        #expect(loadedLegacy.settings.slideshowTransitionDurationSeconds == 0.6)

        let unknownEffect = #"{"schemaVersion":1,"locale":"en","maxPixelMegapixels":150,"slideshowIntervalSeconds":3.0,"slideshowTransitionEffect":"futureWarp","slideshowTransitionDurationSeconds":9.9}"#
        try Data(unknownEffect.utf8).write(to: fileURL)
        let loadedUnknown = store.load()
        #expect(loadedUnknown.recoveredFromError == nil)
        #expect(loadedUnknown.settings.slideshowTransitionEffect == .crossfade)
        #expect(loadedUnknown.settings.slideshowTransitionDurationSeconds == 2.0)
    }
}

@Suite("017 AppSettings gallery fields (T009)")
struct GallerySettingsFieldsTests {
    private func tempStore() throws -> (SettingsStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-017-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (SettingsStore(fileURL: dir.appendingPathComponent("settings.json")), dir)
    }

    @Test("A 016-era settings.json decodes every 017 field to its default")
    func legacyDefaults() throws {
        let (store, dir) = try tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let legacy = #"{"schemaVersion":1,"locale":"ko","naturalSortMode":"finderStandard","browserLayoutStyle":"waterfall"}"#
        try Data(legacy.utf8).write(to: store.fileURL)
        let s = store.load().settings
        #expect(s.thumbnailCardSize == 180)
        #expect(s.showCardMetadataLine == false)
        #expect(s.folderPreviewStyle == .collage)
        #expect(s.containerBoundaryBehavior == .confirmThenAdvance)
        #expect(s.keepFiltersAcrossFolders == false)
        #expect(s.keepRecursiveAcrossFolders == true)
        #expect(s.favoriteFolders.isEmpty)
        #expect(s.browserSortKey == .name)
        #expect(s.browserSortAscending == true)
        #expect(s.autoHideCursorInFullscreen == false)
        #expect(s.mouseSideButtonAction == .containerJump)
        // Existing saved choices are preserved (FR-011).
        #expect(s.naturalSortMode == .finderStandard)
        #expect(s.browserLayoutStyle == .waterfall)
    }

    @Test("Unknown enum raw values fall back to defaults and card size is clamped")
    func unknownValuesFallBack() throws {
        let (store, dir) = try tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let json = #"""
        {"schemaVersion":1,"browserLayoutStyle":"spiral","folderPreviewStyle":"random",
         "containerBoundaryBehavior":"teleport","browserSortKey":"color","mouseSideButtonAction":"zoom",
         "thumbnailCardSize":9999}
        """#
        try Data(json.utf8).write(to: store.fileURL)
        let s = store.load().settings
        #expect(s.browserLayoutStyle == .grid)
        #expect(s.folderPreviewStyle == .collage)
        #expect(s.containerBoundaryBehavior == .confirmThenAdvance)
        #expect(s.browserSortKey == .name)
        #expect(s.mouseSideButtonAction == .containerJump)
        #expect(s.thumbnailCardSize == AppSettings.maxThumbnailCardSize)
        #expect(AppSettings(thumbnailCardSize: 1).thumbnailCardSize == AppSettings.minThumbnailCardSize)
        #expect(AppSettings(thumbnailCardSize: .nan).thumbnailCardSize == AppSettings.defaultThumbnailCardSize)
        #expect(AppSettings.default.naturalSortMode == .windowsCompatible)
    }

    @Test("017 fields round-trip through save and load within 64 KB")
    func roundTrip() throws {
        let (store, dir) = try tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        var s = AppSettings.default
        s.thumbnailCardSize = 240
        s.showCardMetadataLine = true
        s.folderPreviewStyle = .icon
        s.containerBoundaryBehavior = .wrapWithinContainer
        s.keepFiltersAcrossFolders = true
        s.keepRecursiveAcrossFolders = false
        s.browserSortKey = .finderTag
        s.browserSortAscending = false
        s.autoHideCursorInFullscreen = true
        s.mouseSideButtonAction = .history
        s.browserLayoutStyle = .justified
        s.favoriteFolders = [FavoriteFolder(bookmark: Data(repeating: 7, count: 900), displayName: "Pictures")]
        try store.save(s)
        let loaded = store.load()
        #expect(loaded.recoveredFromError == nil)
        #expect(loaded.settings == s)
        let size = try Data(contentsOf: store.fileURL).count
        #expect(size <= ResourceLimits.defaultMaxSettingsBytes)
    }
}

@Suite("018 AppSettings input and lock fields (T016)")
struct InputLockSettingsFieldsTests {
    private func tempStore() throws -> (SettingsStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-018-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (SettingsStore(fileURL: dir.appendingPathComponent("settings.json")), dir)
    }

    @Test("A 017-era settings.json decodes all nine 018 fields to their defaults")
    func legacyDefaults() throws {
        let (store, dir) = try tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let legacy = #"{"schemaVersion":1,"mouseSideButtonAction":"history","thumbnailCardSize":240}"#
        try Data(legacy.utf8).write(to: store.fileURL)
        let s = store.load().settings
        #expect(s.rotationLockEnabled == false)
        #expect(s.zoomLockEnabled == false)
        #expect(s.lockedQuarterTurns == 0)
        #expect(s.lockedZoomScale == 1.0)
        #expect(s.lockedFitMode == .manual)
        #expect(s.rightDragGesturesEnabled == false)
        #expect(s.wheelMode == .navigate)
        #expect(s.wheelSensitivity == 3)
        #expect(s.edgeClickNavigationEnabled == false)
        #expect(s.hoverTooltipsEnabled == true)
        #expect(s.mouseSideButtonAction == .history)
        #expect(s.thumbnailCardSize == 240)
    }

    @Test("018 values: out-of-range numbers clamp to the nearest limit, unknown values become the default")
    func normalizesCorruptValues() throws {
        let (store, dir) = try tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let bad = #"{"schemaVersion":1,"lockedQuarterTurns":7,"lockedZoomScale":500.0,"lockedFitMode":"giant","wheelMode":"spin","wheelSensitivity":9}"#
        try Data(bad.utf8).write(to: store.fileURL)
        let s = store.load().settings
        #expect(s.lockedQuarterTurns == 3)  // 7 mod 4, same rule as ViewTransform.quarterTurns
        #expect(s.lockedZoomScale == ViewTransform.maxZoom)
        #expect(s.lockedFitMode == .manual)
        #expect(s.wheelMode == .navigate)
        #expect(s.wheelSensitivity == 5)

        var direct = AppSettings.default
        direct.lockedQuarterTurns = -1
        direct.lockedZoomScale = .nan
        direct.wheelSensitivity = 0
        let n = direct.normalized()
        #expect(n.lockedQuarterTurns == 3)
        #expect(n.lockedZoomScale == 1.0)
        #expect(n.wheelSensitivity == 1)
        var tiny = AppSettings.default
        tiny.lockedZoomScale = 0.001
        #expect(tiny.normalized().lockedZoomScale == ViewTransform.minZoom)
    }

    @Test("018 fields round-trip through save and load within 64 KB")
    func roundTrip() throws {
        let (store, dir) = try tempStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        var s = AppSettings.default
        s.rotationLockEnabled = true
        s.zoomLockEnabled = true
        s.lockedQuarterTurns = 1
        s.lockedZoomScale = 2.0
        s.lockedFitMode = .actualSize
        s.rightDragGesturesEnabled = true
        s.wheelMode = .zoom
        s.wheelSensitivity = 5
        s.edgeClickNavigationEnabled = true
        s.hoverTooltipsEnabled = false
        try store.save(s)
        let loaded = store.load()
        #expect(loaded.settings.lockedFitMode == .actualSize)
        #expect(loaded.recoveredFromError == nil)
        #expect(loaded.settings == s)
        let size = try FileManager.default.attributesOfItem(atPath: store.fileURL.path)[.size] as? Int ?? .max
        #expect(size <= 64 * 1024)
    }
}

@Suite("019 AppSettings window and tab fields (T039)")
struct WindowTabSettingsFieldsTests {
    private func load(_ json: String) throws -> AppSettings {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("iv-019-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SettingsStore(fileURL: dir.appendingPathComponent("settings.json"))
        try Data(json.utf8).write(to: store.fileURL)
        return store.load().settings
    }

    @Test("Older, unknown, and unreadable values keep today's behavior, and the other settings stay", arguments: [
        #"{"schemaVersion":1,"wheelSensitivity":5}"#,
        #"{"schemaVersion":1,"wheelSensitivity":5,"finderOpenTarget":"elsewhere","restoreWindowsAndTabs":"yes"}"#,
        #"{"schemaVersion":1,"wheelSensitivity":5,"finderOpenTarget":7,"restoreWindowsAndTabs":null}"#,
    ])
    func defaults(json: String) throws {
        let settings = try load(json)
        #expect(settings.finderOpenTarget == .newWindow)
        #expect(settings.restoreWindowsAndTabs == false)
        #expect(settings.wheelSensitivity == 5)
    }

    @Test("Chosen values survive saving and loading")
    func roundTrip() throws {
        var settings = AppSettings.default
        settings.finderOpenTarget = .newTab
        settings.restoreWindowsAndTabs = true
        let text = try String(decoding: JSONEncoder().encode(settings.normalized()), as: UTF8.self)
        #expect(try load(text) == settings)
    }
}
