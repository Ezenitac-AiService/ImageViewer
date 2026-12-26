# Data Model: `019`

Types are `Sendable` value types in `ImageViewerCore` unless noted. References: spec FRs and
[research.md](./research.md) items (R#).

## 1. App-wide state (PR ①)

### `AppSettings` additions

`schemaVersion` stays `1`. Missing, unreadable, or unknown values become the default.

| Field | Type | Default | PR |
|-------|------|---------|----|
| `finderOpenTarget` | `newWindow`, `newTab` | `newWindow` | ② (FR-003) |
| `restoreWindowsAndTabs` | `Bool` | `false` | ② (FR-008a) |

### `AppSettingsHub` (`@MainActor`, app target, R3)

- Owns the stored `AppSettings` and is its only writer.
- `update(_:from:)` compares old and new. Changed app-wide fields reach every session. Changed per-tab
  fields are saved as defaults and stay with the calling session.
- Everything outside `SessionViewOptions` is app-wide, including `thumbnailStripMode`, `hdrDisplayEnabled`, and
  `naturalSortMode`, also when changed from a toolbar or menu.
- `lastFolderBookmarkData` is the folder the user opened most recently in any tab. Restoring or switching
  tabs does not change it.
- A failed save keeps the values in memory and shows the existing localized message.

### `SessionViewOptions` (FR-001, FR-001a)

| Field | Source in `AppSettings` |
|-------|--------------------------|
| `sortKey`, `sortAscending` | `browserSortKey`, `browserSortAscending` |
| `layoutStyle` | `browserLayoutStyle` |
| `cardSize` | `thumbnailCardSize` (same clamp) |
| `locks` | `ViewLockState` from the five `018` lock fields |
| `isRecursive` | `recursiveSubfoldersEnabled`; an automatic "off" on a folder change stays in the tab |

- `init(defaults: AppSettings)` and `overlay(on: AppSettings) -> AppSettings` are inverse for these
  fields. A change of the subfolder option in Settings reaches every tab;
  a hidden tab lists its folder again when it returns.

### `FileOperationLock` (`@MainActor`, app target, FR-005, R4)

- `owner: SessionID?`. `acquire(by:) -> Bool` succeeds only when free. `release(by:)` ignores
  anyone but the owner.
- States: `free → held(owner) → free`. Taken before the first file is touched and released on every
  end: success, failure, cancel, and failed rollback.

### `FolderChange` (FR-004, R5)

- `directories: Set<path>`, `removed: Set<path>`, `renamed: [old: new]`, `added: Set<path>`,
  `tags: [path: colors]`, `changesContainers: Bool`, `origin: SessionID`,
  `operation: OperationID` (new for every operation, kept in its Undo step), `undoes: OperationID?` (the operation that
  this Undo reverses; `nil` for everything else).
  All paths are canonical.
- `touchedFolders: Set<path>`: every folder whose own items came, left, or got another name, made once with the change. A
  session that shows the folder above reads the first images of such a folder again for its card, and nothing else.
- Applied to a list by the pure function `FolderChange.apply(to:currentIndex:gone:)`. `gone` holds the removed
  items as IDs of that list and is made once per session. The current item stays when
  it still exists, follows its rename, and otherwise moves to its neighbor (`011` rule).
- `removed` and `renamed` are applied to the selection and to the highlighted card directly, for files, folders, and archives, not
  through a new listing. This holds for the changes of the session itself as well.
- The details that a session keeps for a file (tags, size, dates, video duration) follow `removed` and `renamed` in the same way, and end when the
  session has opened another location. An opening that fails or is cancelled keeps them.
- A hidden session applies a `FolderChange` at once only to its own location, its current item, its
  selection and highlighted card, its file details, the files of every open prompt, the files of its Undo step, and the archive that it was opening, without reading the disk or loading anything. It rescans its list when
  it returns, and its file commands stay disabled until the list is current.
- A session whose own folder, archive, or single file goes away enters the missing-folder state
  (`MissingLocation`). It opens again when the item itself returns, as `FileWatch` decides.

### `FileWatch` (FR-004, FR-005)

- `path: String` (canonical), `state`: `present` or `gone(by: OperationID)`. A pure type that follows one file or folder through
  `FolderChange`s, so that another item with the same location is never taken for it.
- `present → gone(by: operation)` when the item or a folder above it is removed or renamed. While it is gone, other changes
  do not matter. `gone(by: x) → present` only for a change with `undoes == x` whose `added` or new names in `renamed`
  hold the item or a folder above it, so an item that Undo could not put back stays gone.
- A session applies its own changes to its watches as well, and its own removals and renames to its selection and its highlighted card, also when it is the only session and nothing is published.
- Used for the items of a Trash confirmation and a New Folder prompt, for the present locations of the files of an Undo
  step and of the folder that it created, for a missing location, and for an archive while it is being read. A file already in the Trash needs none, because no other tab can change it.

### `MissingLocation` (app target, FR-004)

- `name: String` (cleaned for display), `path: String` (canonical), `nearestParent: URL?` (`nil` when no
  parent folder exists below `/`, and for `noAnswer`, whose folders are not looked at and whose view offers no parent folder), `currentItemID: String?` (the item shown before; `nil` when there was none, also for an archive that
  went away while it was read for the first time).
- `reason`: `changedInApp` (moved, renamed, or trashed by an operation of the app), `notFound` (does not exist, cause unknown), `unreadable`
  (exists but cannot be opened for reading), or `noAnswer` (did not answer in time, or its volume is not connected, so the app does not know whether it exists). Each has its own
  localized text, and none claims more than the app knows.

### `FolderAccessGrant` (`Sendable` class, handed out by the `@MainActor` `FolderAccessRegistry`, R6)

- One per authorized root. Starts access at creation and stops it when the last holder is gone.

## 2. Session (PR ①)

### `ViewerTab` / window controller (`@MainActor`, app target, R2)

- One `NSWindow`, one `MacViewerModel`, one `SessionID`.
- Visibility: `visible ↔ hidden`.
  - `hidden` (FR-011): stop video, slideshow, scan, thumbnails, and recognition; release the image,
    surface, canvas, and thumbnail caches; keep one preview `<= 1,280 px`.
  - `visible`: show the preview, decode again, reload thumbnails, and resume video or slideshow only
    if they were running.
- Closing: `open → ending operation → closed`. Closing waits for the tab's own operation as in `018`.

### `FrontSession` (`@MainActor`, app target, FR-002)

- The session of the key viewer window. When a non-viewer window (Settings, a panel) is key, it keeps
  the last viewer window. `nil` when no viewer window is open.

## 3. Tabs and restoring (PR ②)

### `ClosedTabRecord` and `ClosedTabStack` (FR-008)

- `location: ContainerLocation`, `currentItemID: String?`, `viewMode`, `grant`, `openedAsSingleFile`.
- Newest first, at most `10`; adding an eleventh drops the oldest and its grant. Memory only.
- `takeNewest` takes one record off the list, and its location is then checked. No record is skipped silently: an unavailable one is reported. One without an answer is reported and given back with `keepAsOldest` (see below).
  Several `⌘⇧T` are answered one after another, so the tabs return in closing order.
- A location is available when it exists with the right kind and can be opened for reading, with the access of the record held. The check opens and
  closes it once and neither lists nor reads its content, so that many tabs do not delay the start (SC-004a). It holds for `SavedWindowList` as well.
- The check, together with resolving the bookmark, can take any time on a network volume or a file provider. It therefore runs on threads of its own,
  neither on the main actor nor in Swift's shared thread pool, where checks that do not answer stop all other tasks of the app (R9). At most one
  check runs for each location, also when it is asked for again.
- At the start all saved locations are checked side by side with one common limit of `200 ms`, and no volume is connected for it. A location that has not
  answered by then, or that lies on a volume that is not connected, is unknown and not unavailable: its tab stays, is not counted, keeps its stored
  bookmark, and is saved again at the next quit. Resolving fails with the same error for a deleted folder and for a volume that is not connected, so
  the volume named in the bookmark decides which it is (R9).
- No front tab waits for the check of another location, so the limit does not add to the time until the first image (SC-004a). The one exception is a first step of `30 ms`: where all
  locations answer within it, as on a local disk, all windows open together and in their usual order. A window that comes later lies behind those before it and behind what the user has opened.
  Items from Finder wait for this first step as well, and for nothing else.
- A quit before the end of these checks saves the tabs that are still unknown as they were.
- A quit makes the bookmarks of the other tabs on threads of their own, side by side, with one common limit of `2 s`. A location that has not answered by then, or that gives no new bookmark, keeps the
  bookmark that it had at the start of the app, unless the user has opened it anew since. Without one its tab is not saved and counts in `omittedCount`.
- A tab that is shown, also the front tab of a window at the start, checks an unknown location again with a limit of `2 s`, and the volume may then
  be connected. Without an answer, or when the volume is still not connected, it shows `noAnswer`, and checks again whenever it is shown
  again. A check that has not answered goes on, and when it answers later, the tab opens the location or shows the real reason, unless the user has opened something else in it.
- Only a tab with a stored bookmark can connect its volume. A tab closed in this run has none: when its volume is gone from `/Volumes`, the result is `noAnswer`.
- `⌘⇧T` has the limit of `2 s` as well. A record with the result `noAnswer` opens no tab and is not removed: it becomes the oldest one, so that the next
  `⌘⇧T` tries the one before it and a later one tries it again.

### `SavedWindowList` (`windows.json`, FR-008a, R9)

| Field | Rule |
|-------|------|
| `version: Int` | must be `1`, otherwise ignored |
| `omittedCount: Int` | `0…1,000,000`, otherwise `0`; tabs not saved because of a limit, or because their location gave no bookmark at the end. A sum with it stops at `1,000,000`, also when it is written |
| `grants: [Data]` | each `<= 4 KB` |
| `windows[].frontTab: Int` | clamped to a valid tab |
| `windows[].tabs[]` | `grantIndex`, `relativePath`, `kind` (`folder`, `archive`, `file`), `currentItemID?`, `viewMode` |

- Whole file `<= 256 KB`, at most `40` tabs. The writer keeps the front tab of every window first, then the
  others in order, and counts the rest in `omittedCount`. If more than `40` windows are open, the front `40`
  windows keep their front tab. If the file would exceed its size, the writer drops tabs from the end of the
  same order and counts them too. Larger or malformed files are ignored as a whole.
- `relativePath` has at most `1,024` bytes of UTF-8 (`PATH_MAX`), which is looked at before its parts are joined, and passes the existing root-boundary and symlink checks. An entry that fails is skipped
  and counted.

## 4. Recognition (PR ③)

### `RecognizedTextLine`

- `text: String`, `box: normalized quad`, `characterBoxes: [quad]`. Lines are kept in reading order: top
  to bottom, then left to right within a line band.
- Limits from the helper: at most `2,000` lines, `1,000` characters per line, `256 KB` in total. Anything
  beyond is cut and reported as shortened.

### `TextSelection`

- `anchor`, `focus` as `(line, character)`. `text(in:)` joins lines with line breaks. An empty
  selection copies everything (US3/AC2).

### `RecognizedCode` and `CodeAction`

- `content: String` (complete), `displayContent: String` (cleaned, at most `4,096` characters),
  `box: quad`. At most `100` codes with `16 KB` each; the app refuses a reply beyond that as a whole.
- `RecognizedCodesReply.unreadableCount: Int`: codes that were found but whose content is not text. `0…100`, and at most `100` together
  with the readable ones; otherwise the reply is refused as a whole. It carries no content and no guess.
- `CodeAction.classify(content)` returns `.web(url, host)` only for `http`/`https` with a non-empty
  host that is not a number in disguise (contract C9) and no user name or password. Everything else is `.textOnly`.

### `RecognitionState`

`idle → running (quiet → visible after 500 ms → preparing after 3 s) → text | codes | empty | failed → idle`

- Tied to one displayed image by its generation number. A result for another generation is dropped
  (FR-015).
- `Esc`, an item change, a mode change, hiding the tab, closing the tab, and opening another location return to `idle`, also
  when the new location shows no image yet or has none.
