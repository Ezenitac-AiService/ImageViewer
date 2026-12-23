import Foundation
import Testing
@testable import ImageViewerCore

/// `019` T005 (data-model §1 `SessionViewOptions`, FR-001a).
@Suite("019 SessionViewOptions (T005)")
struct SessionViewOptionsTests {
    private func customized() -> AppSettings {
        var s = AppSettings.default
        s.browserSortKey = .fileSize
        s.browserSortAscending = false
        s.browserLayoutStyle = BrowserLayoutStyle.allCases.first { $0 != s.browserLayoutStyle } ?? s.browserLayoutStyle
        s.thumbnailCardSize = 240
        s.recursiveSubfoldersEnabled = true
        ViewLockState(rotation: true, zoom: true, quarterTurns: 3, zoomScale: 2.5, fitMode: .manual).write(to: &s)
        return s
    }

    @Test("Options and overlay are inverse for every per-tab field")
    func inverse() {
        let source = customized()
        let options = SessionViewOptions(defaults: source)
        #expect(options.overlay(on: .default) == source)
        #expect(SessionViewOptions(defaults: options.overlay(on: .default)) == options)
    }

    @Test("Card size and locked values are clamped as in settings")
    func clamped() {
        var options = SessionViewOptions(defaults: .default)
        options.cardSize = 10_000
        options.locks = ViewLockState(rotation: true, zoom: true, quarterTurns: 7, zoomScale: .infinity)
        let applied = options.overlay(on: .default)
        #expect(applied.thumbnailCardSize == AppSettings.maxThumbnailCardSize)
        #expect((0...3).contains(applied.lockedQuarterTurns))
        #expect(applied.lockedZoomScale.isFinite)
        #expect(applied == applied.normalized())
    }

    @Test("No app-wide field is touched")
    func appWideUntouched() {
        var app = AppSettings.default
        app.locale = .en
        app.thumbnailStripMode = ThumbnailStripMode.allCases.first { $0 != app.thumbnailStripMode } ?? app.thumbnailStripMode
        app.hdrDisplayEnabled.toggle()
        app.naturalSortMode = NaturalSortMode.allCases.first { $0 != app.naturalSortMode } ?? app.naturalSortMode
        app.wheelSensitivity = 5
        app.keepFiltersAcrossFolders.toggle()
        app.lastFolderBookmarkData = Data([1, 2])
        let applied = SessionViewOptions(defaults: customized()).overlay(on: app)
        // Taking the per-tab fields back gives exactly the app-wide settings.
        #expect(SessionViewOptions(defaults: app).overlay(on: applied) == app)
    }

    @Test("Only the fields that changed are adopted")
    func adoptsChangesOnly() {
        let old = SessionViewOptions(defaults: .default)
        var new = old
        new.cardSize = 300
        var target = SessionViewOptions(defaults: customized())
        target.adopt(changesFrom: old, to: new)
        var expected = SessionViewOptions(defaults: customized())
        expected.cardSize = 300
        #expect(target == expected)
    }
}
