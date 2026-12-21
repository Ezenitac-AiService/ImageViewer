# Interface Contracts: Finder Integration & File Organization (`015-finder-organize-and-tags`)

## Narrow Domain Protocols (`ImageViewerCore` / `ImageViewerMacApp`)

### `FileOrganizing` (`Sendable`)
- `func renameItem(at sourceURL: URL, to destinationURL: URL) throws`
- `func moveItem(at sourceURL: URL, to destinationURL: URL) throws`
- `func copyItem(at sourceURL: URL, to destinationURL: URL) throws`
- All methods verify regular-file status (`PathGuard.rejectSymlink`), reject existing destinations (`nameCollision`), and never overwrite silently.
- `renameItem` performs a two-step intermediate UUID rename (`src → tmpUUID → dst`) for case-only renames on case-insensitive volumes (`volumeSupportsCaseSensitiveNamesKey == false`, `R2`), rolling back `tmpUUID → src` if step 2 fails (`A1`).
- `moveItem` MUST verify matching `volumeIdentifierKey` between source and destination directories before moving, failing closed with `crossVolumeMoveUnsupported` across volumes to prevent non-atomic `copy` + `remove` (`F2`).
- Callers (`MacViewerModel`) MUST cancel in-flight decode tasks and purge stale thumbnail cache entries before `renameItem`/`moveItem` (`A2`), and retain the destination folder's security scope while `.move` remains in the single-slot Undo buffer (`A3`).

### `FinderTagging` (`Sendable`)
- `func readTagNames(at url: URL) throws -> [String]`
- `func writeTagNames(_ tagNames: [String], at url: URL) throws`
- Backed in production by `SystemFinderTagOperator` using Foundation/CoreServices `.tagNamesKey` inside active security scope (`F3`), passing `[String]()` (never `nil`) to remove the last tag (`R3`).

### `ClipboardAndFinderPresenting` (`@MainActor`)
- `func revealInFinder(url: URL)` (wraps security-scoped access with `startAccessingSecurityScopedResource()` / `defer { stopAccessingSecurityScopedResource() }`, `F3`)
- `func copyFileReference(url: URL) -> Bool` (calls `clearContents()` first, `R1`)
- `func copyImage(_ image: CGImage) -> Bool` (calls `clearContents()` first, writes `NSPasteboardItem` with `.png` data via `NSBitmapImageRep(cgImage:)`, `R1`)
- `func chooseDestinationFolder(suggestedURL: URL?) -> URL?`

## Archive Mode Contract (`Q3: A`)
- **Allowed**: `Reveal in Finder` (reveals parent `.zip`/`.cbz` file), `Copy Image` (copies rendered `CGImage`).
- **Disabled / Rejected**: `Rename`, `Move to Folder`, `Copy to Folder`, `Color Tag Toggle` (menu disabled + guard returning localized `error.archiveReadOnly`).
