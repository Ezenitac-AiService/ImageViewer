import Foundation
import ImageViewerCore

/// User-visible texts, sizes, and dates in the language setting (`AppSettings.locale`).
///
/// macOS chooses the language of `Bundle.main` once, at launch. A fixed language is therefore read
/// from its own `.lproj`, so a change shows at once. `system` keeps the choice of macOS.
enum AppLanguage {
    static func text(_ key: String, in locale: AppLocale) -> String {
        bundle(for: locale).localizedString(forKey: key, value: nil, table: nil)
    }

    static func byteCount(_ bytes: Int64, in locale: AppLocale) -> String {
        // `ByteCountFormatter` always uses the language macOS chose for the app.
        guard locale != .system else { return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
        return bytes.formatted(.byteCount(style: .file).locale(formatLocale(for: locale)))
    }

    /// The setting changes the language only; region, calendar, and clock stay the user's own.
    static func formatLocale(for locale: AppLocale, current: Locale = .current) -> Locale {
        guard locale != .system else { return current }
        var components = Locale.Components(locale: current)
        components.languageComponents = Locale.Language.Components(identifier: locale.rawValue)
        components.languageComponents.region = current.region
        return Locale(components: components)
    }

    private static let base: Bundle = {
        if Bundle.main.bundleURL.pathExtension == "app",
           Bundle.main.path(forResource: "Localizable", ofType: "strings") != nil {
            return .main
        }
        return .module
    }()
    private static let korean = languageBundle("ko")
    private static let english = languageBundle("en")

    private static func bundle(for locale: AppLocale) -> Bundle {
        switch locale {
        case .system: base
        case .ko: korean
        case .en: english
        }
    }

    private static func languageBundle(_ language: String) -> Bundle {
        base.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? base
    }
}

/// A message that stays on screen. It keeps what it says instead of a finished text, so it follows a
/// change of the language setting.
public struct LocalizedMessage: Equatable, Sendable {
    private let render: @Sendable (AppLocale) -> String
    /// What VoiceOver says when that is shorter than the text.
    private let renderSpoken: (@Sendable (AppLocale) -> String)?

    init(spoken: (@Sendable (AppLocale) -> String)? = nil, _ render: @escaping @Sendable (AppLocale) -> String) {
        self.render = render
        renderSpoken = spoken
    }

    func text(in locale: AppLocale) -> String { render(locale) }

    func spokenText(in locale: AppLocale) -> String { (renderSpoken ?? render)(locale) }

    /// Two messages are equal when they read the same in every language.
    public static func == (a: LocalizedMessage, b: LocalizedMessage) -> Bool {
        AppLocale.allCases.allSatisfy { a.render($0) == b.render($0) }
    }

    /// A text without a translation.
    static func verbatim(_ text: String) -> LocalizedMessage { LocalizedMessage { _ in text } }

    static func key(_ key: String) -> LocalizedMessage {
        LocalizedMessage { AppLanguage.text(key, in: $0) }
    }

    /// `key` is a format whose only placeholder is a name.
    static func key(_ key: String, name: String) -> LocalizedMessage {
        LocalizedMessage { String(format: AppLanguage.text(key, in: $0), name) }
    }

    static func error(_ error: ViewerError) -> LocalizedMessage {
        LocalizedMessage { LocalizedStrings.message(for: error, locale: $0) }
    }

    /// A settings file that could not be saved.
    static func settingsError(_ error: any Error) -> LocalizedMessage {
        .error(error as? ViewerError ?? .settingsCorruptedOrOversized)
    }

    static func organize(_ error: FileOrganizationError) -> LocalizedMessage {
        switch error {
        case .invalidFileName: .key("error.organizeInvalidName")
        case .nameCollision: .key("error.organizeCollision")
        case .crossVolumeMoveUnsupported: .key("error.organizeCrossVolume")
        case .outsideAuthorizedRoot, .symlinkRejected: .key("error.trashOutsideRoot")
        case .archiveReadOnly: .key("error.archiveReadOnly")
        case .fileMissing: .key("error.trashMissing")
        case .permissionDenied: .key("error.trashPermissionDenied")
        case .undoCollision: .key("error.trashUndoCollision")
        case .destinationInsideSource: .key("error.organizeIntoItself")
        case .failed: .key("error.organizeFailed")
        }
    }

    static func trash(_ error: TrashDeletionError) -> LocalizedMessage {
        switch error {
        case .outsideAuthorizedRoot: .key("error.trashOutsideRoot")
        case .trashUnsupportedOnVolume: .key("error.trashUnsupported")
        case .permissionDenied: .key("error.trashPermissionDenied")
        case .fileMissing: .key("error.trashMissing")
        case .undoCollision: .key("error.trashUndoCollision")
        case .undoRequiresFinder: .key("error.trashUndoFinder")
        case .failed: .key("error.trashFailed")
        }
    }

    /// Any error of a file action.
    static func fileAction(_ error: (any Error)?) -> LocalizedMessage {
        switch error {
        case let error as FileOrganizationError: .organize(error)
        case let error as TrashDeletionError: .trash(error)
        default: .key("error.organizeFailed")
        }
    }

    static let spokenNames = 5

    /// A batch that stopped at `name` and was put back.
    static func stopped(at name: String, reason: LocalizedMessage) -> LocalizedMessage {
        LocalizedMessage { String(format: AppLanguage.text("group.failedAt", in: $0), name, reason.text(in: $0)) }
    }

    /// The items a rollback could not deal with (`018` T102, FR-021).
    static func failures(_ failures: [BatchFailure]) -> LocalizedMessage {
        let items = failures.map { failure in
            let reason: LocalizedMessage = switch failure.reason {
            case .organize(let error): .organize(error)
            case .trash(let error): .trash(error)
            case .other: .key("error.organizeFailed")
            }
            return (name: failure.itemName, reason: reason)
        }
        // The bar names every item. An announcement of many names could take minutes.
        let render: @Sendable (AppLocale, Int) -> String = { locale, limit in
            var parts = items.prefix(limit).map { "\($0.name) – \($0.reason.text(in: locale).trimmingCharacters(in: CharacterSet(charactersIn: ".")))" }
            if items.count > limit { parts.append(String(format: AppLanguage.text("message.andOthers", in: locale), items.count - limit)) }
            return String(format: AppLanguage.text("batch.rollbackFailed", in: locale), parts.joined(separator: "; "))
        }
        return LocalizedMessage(spoken: { render($0, Self.spokenNames) }, { render($0, .max) })
    }

    /// Tabs of the last run that did not come back (`019` FR-008a).
    static func tabsNotRestored(_ count: Int) -> LocalizedMessage {
        LocalizedMessage { String(format: AppLanguage.text("tabs.notRestored", in: $0), count) }
    }

    /// More items were opened at once than the app takes (`019`).
    static func openLimit(_ limit: Int, left: Int) -> LocalizedMessage {
        LocalizedMessage { String(format: AppLanguage.text("open.limit", in: $0), limit, left) }
    }

    static func undoPartial(_ failedNames: [String]) -> LocalizedMessage {
        let names = failedNames.prefix(3).joined(separator: ", ")
        return LocalizedMessage { String(format: AppLanguage.text("batch.undoPartial", in: $0), failedNames.count, names) }
    }
}
