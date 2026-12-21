# Data Model: Reversible Trash Deletion (`011-trash-deletion`)

## 1. `TrashConfirmationButton` (`ImageViewerCore/Domain/TrashDeletion.swift`)

```swift
public enum TrashConfirmationButton: String, Codable, Equatable, Sendable {
    case cancel
    case moveToTrash
}
```
- Safe default focus: `.cancel` (`Q2: A`).
- `←`/`→` strictly toggles between `.cancel` and `.moveToTrash` (`Q4: A`).

## 2. `TrashConfirmationState` (`ImageViewerCore/Domain/TrashDeletion.swift`)

```swift
public struct TrashConfirmationState: Equatable, Sendable {
    public let entryID: String
    public let url: URL
    public let sanitizedDisplayName: String
    public var focusedButton: TrashConfirmationButton = .cancel
    public var rememberChoice: Bool = false
}
```
- Captures immutable `entryID` + `url` when opened so slideshow/navigation races (`E1`) can never delete the wrong file.
- `sanitizedDisplayName` uses `LogRedactor.sanitize(entry.id)` (basename only; zero host path leakage).

## 3. `LastTrashedRecord` (`ImageViewerCore/Domain/TrashDeletion.swift`)

```swift
public struct LastTrashedRecord: Equatable, Sendable {
    public let entry: ImageEntry
    public let originalURL: URL
    public let trashedURL: URL
    public let isSingleFileMode: Bool
}
```
- Retains **at most 1** record per active folder session (`Q3: A`); cleared on folder switch / new session.

## 4. `TrashDeletionError` (`ImageViewerCore/Domain/TrashDeletion.swift`)

Cases mapped cleanly to localized `ko`/`en` strings:
- `.outsideAuthorizedRoot` (symlink or path escape rejected by `PathGuard`)
- `.trashUnsupportedOnVolume` (SMB/NAS or `NSFeatureUnsupportedError`; no permanent delete fallback)
- `.permissionDenied` (read-only volume or missing scope)
- `.fileMissing` (already removed)
- `.undoCollision` (file already exists at original URL — `Cocoa error 516`)
- `.undoRequiresFinder` (`.Trashes` access denied or `singleFile` mode)

## 5. `AppSettings` Extension (`ImageViewerCore/Persistence/SettingsStore.swift`)

- Add `public var confirmBeforeTrash: Bool` (default `true`, `schemaVersion = 1`).
- `init(from:)` decodes via `decodeIfPresent(Bool.self, forKey: .confirmBeforeTrash) ?? true`.
