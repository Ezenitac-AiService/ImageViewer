import Combine
import Foundation
import ImageViewerCore

/// The session that menus and shortcuts act on (`019` FR-002, data-model §2): the one of the last
/// key viewer window. Settings and panels never change it.
@MainActor
final class FrontSession: ObservableObject {
    private(set) var model: MacViewerModel?
    private var forwarder: AnyCancellable?

    var hasWindow: Bool { model != nil }
    /// Whether `⌘⇧T` has something to reopen.
    @Published var hasClosedTabs = false
    /// The check mark of "Always on Top" (FR-022).
    @Published var isAlwaysOnTop = false
    /// A prompt in the front tab holds the tab commands back (`019` FR-023, C2).
    var allowsTabCommands: Bool { model?.hasOpenPrompt != true }

    func change(to model: MacViewerModel?) {
        guard model !== self.model else { return }
        objectWillChange.send()
        self.model = model
        forwarder = model?.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    /// Gives the disabled menu items something to describe while no window is open. It has its own
    /// settings, is never shown, and no file operation reaches it.
    private(set) lazy var placeholder = MacViewerModel(context: ViewerAppContext(settingsStore: NoStore()))

    private struct NoStore: SettingsPersisting {
        func load() -> SettingsLoadResult { SettingsLoadResult(settings: .default) }
        func save(_ settings: AppSettings) throws {}
    }
}
