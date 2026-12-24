import Foundation
import ImageViewerCore

/// The app's settings and their only writer (`019` R3, FR-001a, data-model §1). A window or tab reads
/// them through `MacViewerModel.settings`, which lays its own `SessionViewOptions` over them.
@MainActor
public final class AppSettingsHub: ObservableObject {
    @Published public private(set) var settings: AppSettings
    let store: SettingsPersisting
    let loadError: ViewerError?
    /// The window that shows a save error of a change made in the Settings window.
    weak var messageTarget: MacViewerModel?
    private var didClampLockedZoom: Bool
    private let sessions = NSHashTable<MacViewerModel>.weakObjects()

    public init(store: SettingsPersisting) {
        self.store = store
        let result = store.load()
        settings = result.settings
        loadError = result.recoveredFromError
        didClampLockedZoom = result.didClampLockedZoom
    }

    func register(_ session: MacViewerModel) { sessions.add(session) }
    func unregister(_ session: MacViewerModel) { sessions.remove(session) }
    var allSessions: [MacViewerModel] { sessions.allObjects }

    /// `true` once: the first session tells the user about a clamped zoom (`018` T076).
    func takeZoomClampNotice() -> Bool {
        defer { didClampLockedZoom = false }
        return didClampLockedZoom
    }

    /// A change made in the Settings window: it applies to every window and tab.
    public func update(_ change: (inout AppSettings) -> Void) {
        var updated = settings
        change(&updated)
        assign(updated.normalized(), from: nil)
        do {
            try save()
        } catch {
            (messageTarget ?? allSessions.first)?.diagnosticMessage = Self.message(for: error, locale: settings.locale)
        }
    }

    func save() throws { try store.save(settings) }

    static func message(for error: Error, locale: AppLocale) -> String {
        LocalizedStrings.message(for: error as? ViewerError ?? .settingsCorruptedOrOversized, locale: locale)
    }

    /// Takes over `new` in memory. App-wide fields reach every session. A session's own fields stay
    /// with it, and the ones it changed become the defaults of new windows and tabs. The subfolder
    /// option is app-wide when the user changes it.
    func assign(_ new: AppSettings, from session: MacViewerModel?) {
        let oldOptions = session?.viewOptions ?? SessionViewOptions(defaults: settings)
        let newOptions = SessionViewOptions(defaults: new)
        var defaults = SessionViewOptions(defaults: settings)
        defaults.adopt(changesFrom: oldOptions, to: newOptions)
        let stored = defaults.overlay(on: new)
        let recursiveChanged = oldOptions.isRecursive != newOptions.isRecursive
        let others = allSessions.filter { $0 !== session }
        let reachesOthers = session == nil || recursiveChanged || !Self.sameAppWideFields(settings, stored)

        guard reachesOthers else {
            settings = stored
            session?.viewOptions = newOptions
            return
        }
        let before = others.map(\.settings)
        allSessions.forEach { $0.objectWillChange.send() }
        settings = stored
        session?.viewOptions = newOptions
        for other in others {
            if session == nil {
                other.viewOptions.adopt(changesFrom: oldOptions, to: newOptions)
            } else if recursiveChanged {
                other.viewOptions.isRecursive = newOptions.isRecursive
            }
        }
        // A filename sort order changed in one window's toolbar clears only that window's selection.
        for (other, old) in zip(others, before) { other.settingsDidChange(from: old, clearsSelection: session == nil) }
    }

    private static func sameAppWideFields(_ a: AppSettings, _ b: AppSettings) -> Bool {
        SessionViewOptions(defaults: a).overlay(on: b) == a
    }
}

/// What all windows and tabs of the app share (`019`): settings, folder access, and the right to
/// change files.
@MainActor
public final class ViewerAppContext {
    public let settings: AppSettingsHub
    let access: FolderAccessRegistry
    let fileLock = FileOperationLock()
    /// `windows.json` beside the settings file (FR-008a).
    let savedWindows: SavedWindowListStore?

    init(settingsStore: SettingsPersisting = SettingsStore(fileURL: SettingsStore.defaultContainerURL()),
         access: FolderAccessRegistry = FolderAccessRegistry()) {
        settings = AppSettingsHub(store: settingsStore)
        self.access = access
        savedWindows = (settingsStore as? SettingsStore).map {
            SavedWindowListStore(fileURL: $0.fileURL.deletingLastPathComponent().appendingPathComponent("windows.json"))
        }
    }

    /// Tells every other window and tab what a file operation did (FR-004).
    func publish(_ change: FolderChange) {
        for session in settings.allSessions { session.receive(change) }
    }
}

/// A user-visible text in the app's language.
func localizedText(_ key: String) -> String {
    let bundle: Bundle
    if Bundle.main.bundleURL.pathExtension == "app",
       Bundle.main.path(forResource: "Localizable", ofType: "strings") != nil {
        bundle = .main
    } else {
        bundle = .module
    }
    return NSLocalizedString(key, bundle: bundle, comment: "")
}
