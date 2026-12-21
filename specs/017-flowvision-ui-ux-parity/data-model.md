# Data Model: `017` Gallery UI/UX Parity & Virtual Archive Containers

All types live in `ImageViewerCore` unless noted. They are `Sendable` value types and pure where
marked. Requirement and clarification references point to [spec.md](./spec.md).

## 1. Containers & items

### `ContainerLocation` (enum, `Hashable`)

| Case | Payload | Rules |
|------|---------|-------|
| `.folder(URL)` | canonical (symlink-resolved, standardized) folder URL | Must be the authorized root or strictly inside it (delimiter-checked, CWE-22) |
| `.archive(URL, parentFolder: URL)` | archive file URL + its containing folder | Extension `zip`/`cbz`; `parentFolder` obeys the `.folder` rule; archives are never nested (`016` Q3) |

- `displayName`: last path component, sanitized via `LogRedactor`.
- `breadcrumb(authorizedRoot:)` → `[BreadcrumbSegment]`. Segments above the root are `isLocked = true` and never navigable.

### `BrowserItem`

| Field | Type | Notes |
|-------|------|-------|
| `id` | `String` | Relative path from the container (folder) or sanitized NFC entry path (archive) |
| `kind` | `ItemKind` | `.folder`, `.archive(format: .zip/.cbz)`, `.image`, `.video` |
| `name` | `String` | Display name (middle-truncated in UI) |
| `searchKey` | `String` | Pre-folded (`caseInsensitive`, `diacriticInsensitive`, `widthInsensitive`) once at scan (R6) |
| `fileSize` | `Int64?` | From the single listing (media and archives) |
| `modifiedAt` | `Date?` | `contentModificationDate` |
| `tags` | `Set<FinderColorTag>` | From `.tagNamesKey`; empty for archive entries |
| `aspectRatio` | `Double?` | `nil` until known; containers always `1.0` |
| `captureDate` | `Date?` | From XPC metadata (R7); filled asynchronously |
| `isEncryptedArchive` | `Bool` | From qualification or index (lock badge) |
| `entry` | `ImageEntry?` | Existing type, for media items (reuses `archiveDescriptor` inside archives) |

Recursive mode ON produces media items only, with no `.folder`/`.archive` items (Q21).

### `MediaSummary`

`folders`, `archives`, `images`, `videos` (`Int?` each; `nil` means "counting…", Q14).
`filtered: MediaSummary?` is present while a filter is active (shown as `12 / 45 images`, Q7).
Archive count is omitted while recursive mode is ON (Q21).

## 2. Ordering & filtering (pure)

### `BrowserSortKey` (enum, `String` raw, persisted)

`.name` (default) · `.dateModified` · `.exifDate` · `.fileSize` · `.finderTag`

### `BrowserSorter.sort(_ items:, key:, ascending:, naturalSortMode:) -> [BrowserItem]`

1. Containers (`.folder`, `.archive`) always come first, ordered by `NaturalFilenameComparator`
   with the user's `naturalSortMode` (default `.windowsCompatible`, FR-011) regardless of `key`.
2. Media are ordered by `key`. `.exifDate` falls back to `modifiedAt` when `captureDate == nil`.
   `.finderTag` uses the earliest color in `FinderColorTag` order, then more tags first, with
   untagged items last (Q27).
3. All ties break by natural name (same comparator).
4. Inside an archive, only `.name` applies (Q11).

### `BrowserFilter`

| Field | Type | Applies to |
|-------|------|------------|
| `text` | `String` (folded) | All items (containers match on name only, Q20) |
| `tags` | `TagFilterState` (existing, incl. untagged) | Media only |
| `kind` | `.all` / `.images` / `.videos` | Media only |

`apply(_:) -> [BrowserItem]` is pure. Its result is the single navigation set for browser, strip,
`[Files]`, and single-view `←`/`→` (Q7).

## 3. Layout (pure)

### `JustifiedRowLayout`

Input: `aspectRatios: [Double]`, `containerWidth`, `targetHeight` (= `thumbnailCardSize`), `spacing`.
Output: `[JustifiedRow]`, where each row has `range`, `height`, and `frames: [CGRect]`.

Invariants (property-tested):

- Every full row's frame widths plus spacing equal `containerWidth` within `0.5 pt`.
- `0.7 × target <= full-row height <= 1.3 × target`. The exception is a single oversize item, which
  is scaled to fit the width.
- The last incomplete row has `height == target`, sits flush left, and is never wider than the container.
- No frame has `minX < 0` or `maxX > containerWidth` (zero clipping, SC-002).
- Invalid or non-finite ratios become `1.0`. Ratios are clamped to `[0.1, 10]`, matching `MasonryColumnDistributor`.

### `ToolbarCollapsePlanner.level(forWidth:measured:) -> ToolbarCollapseLevel`

The level is one of `.full`, `.shortSummary`, `.noSummary`, `.truncatedBreadcrumbs`, or
`.overflowRightControls`, applied in that order (Q23). Back/Forward, Browser/Single, and More stay
visible at every level.

## 4. Navigation state

### `NavigationHistory` (per window, memory only)

- `entries: [HistoryEntry]` and `cursor: Int`. Back and Forward together hold at most `50` entries,
  and the oldest is evicted first (Q10).
- `HistoryEntry`: `location: ContainerLocation`, `scrollAnchorID: String?`, `selectedItemID: String?`.
- On Back/Forward, entries that are now outside the authorized root or unresolvable are skipped.
- `push` after Back truncates the Forward tail.

### `SiblingContainerNavigator`

```text
adjacent(from: ContainerLocation, root: URL, direction, naturalSortMode,
         qualifier: ArchiveQualifying) async -> ContainerLocation?
```

- Candidates are the parent folder's direct children: non-symlink directories plus `.zip`/`.cbz`
  regular files, sorted naturally.
- A folder qualifies if it directly contains `>= 1` supported image or video.
- An archive qualifies if `qualifier` reports `.hasImages` or `.encrypted`. `.corrupt` and `.empty`
  are skipped, and the verdict is cached per session (no retry).
- Returns `nil` when `from` is the root, the parent is outside the root, or nothing qualifies.

### `ArchiveQualification` (enum)

`.hasImages` · `.encrypted` · `.empty` · `.corrupt`

### `BoundaryAdvanceArbiter` (state machine, Q17)

```text
idle ──press(dir) at boundary──▶ armed(dir, deadline = now + 2 s, target)
armed ──press(same dir) ≤ deadline──▶ advance(target)          → idle
armed ──timeout / other input / modal / text focus──▶ idle
idle ──press(dir) at boundary, no target──▶ notice(.noMoreItems) → idle
```

The behavior depends on `ContainerBoundaryBehavior`:

- `.confirmThenAdvance`: the state machine above.
- `.stop`: notice only.
- `.autoAdvance`: advance immediately.
- `.wrapWithinContainer`: pre-`017` wrap.

Slideshow always wraps within the container. The `target` comes from `SiblingContainerNavigator`
and ignores any `⌘F` filter (Q20). Going forward opens the target's first image; going backward
opens its last image.

### `ShortcutGate.allows(_ command:, context:) -> Bool`

Context fields: `isTrashOverlay`, `isPasswordOverlay`, `isRenameOverlay`, `isTextInputFocused`,
`accessMode` (single-file / folder / archive), and `viewMode`. Rules:

- All navigation commands are denied while any overlay or text input is active.
- Container jump, boundary advance, tree, and Go Up are denied in single-file mode. In that case the
  gate returns `.needsFolderAccess` so the UI can show the hint (Q25).
- `⌘↑` is denied at the authorized root.

## 5. Favorites

### `FavoriteFolder`

`id: UUID`, `bookmark: Data` (`<= 4 KB`, security-scoped, folders only), `displayName: String`,
`state: .ok | .unresolvable` (runtime only, not persisted).

### `FavoritesStore` (pure over `AppSettings.favoriteFolders`)

- `add(resolvedFolder:bookmark:)` fails with `.duplicate`, `.limitReached` (20), `.bookmarkTooLarge`,
  `.notAFolder`, or `.settingsBudgetExceeded` (encoded settings would be over 64 KB).
- `remove(id:)` and `move(fromOffsets:toOffset:)` keep insertion order otherwise.
- Resolving: a stale but resolvable bookmark is re-created and saved atomically. An unresolvable
  one is marked `.unresolvable` and never auto-deleted (Q9).

## 6. New `AppSettings` fields (`schemaVersion` stays `1`; all `decodeIfPresent ?? default`)

| Field | Type | Default | Ref |
|-------|------|---------|-----|
| `thumbnailCardSize` | `Double` (clamped `100...360`) | `180` | FR-003, Q24 |
| `showCardMetadataLine` | `Bool` | `false` | FR-003 |
| `folderPreviewStyle` | `.collage` / `.singleCover` / `.icon` | `.collage` | Q2, Q12 |
| `containerBoundaryBehavior` | `.confirmThenAdvance` / `.stop` / `.autoAdvance` / `.wrapWithinContainer` | `.confirmThenAdvance` | Q17 |
| `keepFiltersAcrossFolders` | `Bool` | `false` | Q15 |
| `keepRecursiveAcrossFolders` | `Bool` | `true` | Q15 |
| `favoriteFolders` | `[FavoriteFolder]` (`<= 20`) | `[]` | Q5, Q26 |
| `browserSortKey` | `BrowserSortKey` | `.name` | Q11 |
| `browserSortAscending` | `Bool` | `true` | Q11 |
| `autoHideCursorInFullscreen` | `Bool` | `false` | FR-002 |
| `mouseSideButtonAction` | `.containerJump` / `.history` | `.containerJump` | Q18 |
| `browserLayoutStyle` (existing) | adds `.justified` | `.grid` (unchanged) | FR-003 |
| `naturalSortMode` (existing) | unchanged | `.windowsCompatible` | FR-011, Q16 |

Unknown enum raw values decode to the default. Out-of-range numbers are clamped. A file over 64 KB
or containing a symlink still fails closed to defaults (existing behavior).

## 7. XPC payload change

`DecoderImageMetadata` (`Sources/ImageViewerCore/IPC/DecoderIPCModels.swift`) gains an optional
`captureDate: Date?`, parsed in the helper from `kCGImagePropertyExifDateTimeOriginal` with the
fixed POSIX format `yyyy:MM:dd HH:mm:ss`. Values that fail to parse or fall outside
`1900-01-01...now + 1 day` become `nil`. The field is optional, so the existing `NSSecureCoding`
allowlist does not change.
