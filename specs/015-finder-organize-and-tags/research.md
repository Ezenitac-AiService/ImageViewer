# Phase 0 Research: Finder Integration, File Organization & Color Tags (`015-finder-organize-and-tags`)

## Decisions

### 1. Reveal in Finder & Clipboard Operations
- **Decision**: Use `NSWorkspace.shared.activateFileViewerSelecting([url])` for Reveal in Finder (wrapped in `startAccessingSecurityScopedResource()` / `defer { stopAccessingSecurityScopedResource() }` when URL is security-scoped, `F3`). For clipboard writes, ALWAYS call `NSPasteboard.general.clearContents()` first (`R1`). Use `writeObjects([url as NSURL])` for Copy File, and for Copy Image write an `NSPasteboardItem` populated with **PNG data** from `NSBitmapImageRep(cgImage:)` (`.png` type, avoiding uncompressed `NSImage` TIFF bloat and ensuring modern browser/app compatibility, `R1`).
- **Rationale**: Standard AppKit system APIs requiring zero external dependencies and zero disk mutations. In `.zip`/`.cbz` archive mode (`Q3: A`), Reveal targets the parent archive URL and Copy Image copies the currently rendered image.
- **Alternatives considered**: Running `open -R` subprocess via `Process` (rejected: unnecessary process spawn and sandbox friction).

### 2. Finder Color Tag Storage & Custom Tag Preservation (`Q7: A`)
- **Decision**: Read/write macOS Finder tags via `URL.resourceValues(forKeys: [.tagNamesKey])` and `NSURL.setResourceValue(_:forKey: .tagNamesKey)` (inside active security scope, `F3`). Always pass an empty array `[String]()` (never `nil`) when clearing all tags (`R3`). Map exact macOS Finder standard names (`Red`, `Orange`, `Yellow`, `Green`, `Blue`, `Purple`, `Gray`, `Grey`; Korean `빨간색`, `주황색`, `노란색`, `녹색`, `파란색`, `보라색`, `회색`, matching `_kMDItemUserTags` color indices `6, 7, 5, 2, 4, 3, 1`; plus short Korean read-only aliases) to canonical `FinderColorTag` cases, while preserving every unrelated custom user tag when toggling a color tag (`F1`, `Q7: A`).
- **Rationale**: Native Finder interoperability (`com.apple.metadata:_kMDItemUserTags` managed by Foundation/CoreServices) without fragile manual plist xattr serialization. Preserving unrelated custom tags prevents silent data loss (`Q7: A`).
- **Alternatives considered**: Direct `setxattr` with manual binary plist encoding (rejected: error-prone, unnecessary); app-local JSON-only tags (rejected by `Q2: A`).

### 3. Safe File Rename / Move / Copy & Extension Preservation (`Q6: A`)
- **Decision**: Validate every base-name rename strictly in pure `ImageViewerCore`: reject empty/whitespace-only names, `/`, `:`, `\0`, `..`, and leading `.` (hidden file); append the original extension automatically (`Q6: A`). Support case-only renames on case-insensitive APFS by comparing NFC-normalized file identities (`F4`), and execute case-only renames on volumes where `volumeSupportsCaseSensitiveNamesKey == false` via a **two-step intermediate UUID rename** (`src → tmpUUID → dst`, `R2`) **with mandatory rollback** (`try? moveItem(at: tmpUUID, to: src)` if step 2 fails, `A1`). Before `moveItem`, verify same-volume identity via `volumeIdentifierKey` so cross-volume moves fail closed (`crossVolumeMoveUnsupported`, avoiding Apple's non-atomic `copy` + `remove` fallback, `F2`). Before `moveItem` or `copyItem`, check regular-file status (`PathGuard.rejectSymlink`), confirm destination does not already exist (fail closed, never silent overwrite), cancel in-flight decode & purge stale thumbnail cache (`A2`), retain destination folder security scope while `.move` occupies `lastUndoableAction` (releasing on slot replacement/undo/terminate, `A3`), and execute strictly on explicit user intent in the main app.
- **Rationale**: Eliminates CWE-22 path traversal, accidental format breakage, and silent overwrites. For Move/Copy to another folder inside App Sandbox, destination selection goes through `NSOpenPanel` so macOS grants scoped access.
- **Alternatives considered**: Allowing arbitrary full-filename edits (rejected by `Q6: A`); allowing silent overwrite via `replaceItemAt` (rejected: data-loss risk).

### 4. Unified Single-Slot Undo (`Q4: A`)
- **Decision**: Replace `lastTrashedRecord: LastTrashedRecord?` with a single `lastUndoableAction: UndoableActionRecord?` enum (`.trash(...)`, `.rename(...)`, `.move(...)`). `⌘Z` reverses whichever of those three operations occurred most recently, clearing the slot on success and failing closed on collisions or missing files.
- **Rationale**: Matches standard macOS single-level Undo expectations and avoids conflicting keyboard shortcuts.
- **Alternatives considered**: Separate Undo slots and shortcuts (rejected by `Q4: A`).

### 5. Multi-Tag OR Filter (`Q5: A`) & CLT `SwiftUIMacros` Constraint
- **Decision**: Store `activeTagFilter: Set<FinderColorTag>` and `filterUntaggedOnly: Bool` on `MacViewerModel` (`@Published`, avoiding `@State` in SwiftUI views so Command Line Tools-only `macOS` builds succeed without `SwiftUIMacros`). When filtering is active, entries matching **any** selected color tag (OR semantics, `Q5: A`) remain visible across sidebar, thumbnail strip, and browser views.
- **Rationale**: Fast in-memory filtering (`< 1 ms` for 1,000+ entries, well under the `100 ms` floor) and full compatibility with CLT-only hosts.
- **Alternatives considered**: AND matching (rejected by `Q5: A`); `@State` inside SwiftUI overlay views (rejected: fails to compile on CLT-only macOS hosts).
