# Data Model: Finder Integration, File Organization & Color Tags (`015-finder-organize-and-tags`)

## Entities (`ImageViewerCore`)

### `FinderColorTag` (`String, CaseIterable, Codable, Sendable`)
Canonical 7 standard macOS Finder colors (matching `_kMDItemUserTags` indices `1...7`, `F1`):
- `red` (index `6`, aliases: `["Red", "빨간색", "빨강"]`, preferred: `"Red"` / `"빨간색"`)
- `orange` (index `7`, aliases: `["Orange", "주황색", "주황"]`, preferred: `"Orange"` / `"주황색"`)
- `yellow` (index `5`, aliases: `["Yellow", "노란색", "노랑"]`, preferred: `"Yellow"` / `"노란색"`)
- `green` (index `2`, aliases: `["Green", "녹색", "초록"]`, preferred: `"Green"` / `"녹색"`)
- `blue` (index `4`, aliases: `["Blue", "파란색", "파랑"]`, preferred: `"Blue"` / `"파란색"`)
- `purple` (index `3`, aliases: `["Purple", "보라색", "보라"]`, preferred: `"Purple"` / `"보라색"`)
- `gray` (index `1`, aliases: `["Gray", "Grey", "회색"]`, preferred: `"Gray"` / `"회색"`)

Helpers:
- `static func canonical(for rawTag: String) -> FinderColorTag?`
- `static func toggleTag(_ tag: FinderColorTag, in existingRawTags: [String], preferredName: String) -> [String]`
  - Preserves all unrelated custom tags (`Q7: A`).
  - Removes any existing ko/en alias matching `tag` if present; otherwise appends `preferredName` (defaults to `tag.englishName` or locale-appropriate Finder label).
- `static func canonicalSet(from rawTags: [String]) -> Set<FinderColorTag>`

### `TagFilterState` (`Equatable, Sendable`)
- `selectedColors: Set<FinderColorTag>` (default: empty)
- `includeUntagged: Bool` (default: `false`)
- `var isActive: Bool` (`!selectedColors.isEmpty || includeUntagged`)
- `func matches(entryTags: Set<FinderColorTag>) -> Bool`
  - If `!isActive` → `true`
  - If `includeUntagged && entryTags.isEmpty` → `true`
  - Otherwise `!selectedColors.isDisjoint(with: entryTags)` (**OR matching**, `Q5: A`)

### `RenameFilenameValidator` (`Sendable`)
- `static func buildRenamedURL(for originalURL: URL, newBaseName: String) throws -> URL`
  - Trims leading/trailing whitespace.
  - Rejects empty string, strings containing `/`, `:`, `\0`, `..`, or starting with `.`.
  - Automatically preserves the original `pathExtension` (`Q6: A`).
  - Treats case-only changes matching the original NFC-normalized filename on the same directory as non-colliding (`F4`).
  - Checks target file does not already exist otherwise (throws `.nameCollision`).

### `FileOrganizationError` (`Error, Equatable, Sendable`)
- `invalidFileName`
- `nameCollision`
- `crossVolumeMoveUnsupported`
- `outsideAuthorizedRoot`
- `symlinkRejected`
- `archiveReadOnly`
- `fileMissing`
- `permissionDenied`
- `undoCollision`
- `failed`

### `UndoableActionRecord` (`Equatable, Sendable`)
Unified single-slot Undo record (`Q4: A`):
- `.trash(entry: ImageEntry, originalIndex: Int, originalURL: URL, trashedURL: URL, isSingleFileMode: Bool)`
- `.rename(entryID: String, originalURL: URL, renamedURL: URL)`
- `.move(entry: ImageEntry, originalIndex: Int, originalURL: URL, movedURL: URL)`
