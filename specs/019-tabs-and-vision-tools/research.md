# Research: `019` Independent Windows, Tabs, Always on Top & On-Device Recognition

**Date**: 2026-12-23 | **Host**: macOS 27.3 (26C62), Apple Silicon, Swift 6.4.4, Command Line Tools SDK

Evidence marks: **[MEASURED]** = run on this host, **[CODE]** = read in this repository,
**[SDK]** = Apple header documentation in the installed SDK, **[INFERRED]** = not directly
observed. Probe programs were throwaway and are not part of the repository. All measurements come
from `macOS 27.3`; `macOS 26` is verified by CI only.

## R1. Why every window shows the same content

- **Finding [CODE]**: `ImageViewerApp` owns one `@StateObject MacViewerModel` and passes it to every
  `MainViewerView` in its `WindowGroup`. The app delegate, three event monitors, the menu commands,
  and `Settings` use the same object. Seen in the packaged app: opening folder B changed the window
  that showed folder A.
- **Decision**: One `MacViewerModel` per tab. `MacViewerModel` is already close to a session object
  (navigation, scan, thumbnails, video, selection, and Undo are its members), so it stays the session
  type. State that belongs to the app moves out of it (R3, R4, R5).
- **Rejected**: A new session type beside the model. It would rewrite 2,269 lines and 12 test files
  with no user benefit.

## R2. Who creates windows and tabs

- **Decision**: App-owned `NSWindowController`s that host the existing SwiftUI view
  (`NSHostingView`), with `Settings` as the only SwiftUI scene and the menus attached to it.
- **Evidence [MEASURED]** (signed probe app):
  - An app whose only scene is `Settings` launches without an extra window, and its `.commands` menus
    appear.
  - Opening two folders with `open -a` delivers both URLs in one `application(_:open:)` call *before*
    `applicationDidFinishLaunching`, and exactly two windows appear.
  - `addTabbedWindow(_:ordered: .above)` places a new tab directly after the current one and leaves
    the current tab selected. This is the background tab of FR-007.
  - `moveTabToNewWindow` and `mergeAllWindows` keep the same `NSWindow`, so a tab keeps its state.
  - `windowShouldClose` and `windowWillClose` reach the app's own delegate for each tab.
- **Evidence [SDK]** (`NSWindow.h`): `addTabbedWindow` covers `tabGroup.addWindow`; automatic tabbing
  follows `userTabbingPreference` and `tabbingIdentifier`.
- **Evidence [MEASURED]** (T036, packaged app as the active app, window tabbing on in a disposable copy): selecting a tab
  with the mouse or with `⌃⇥` makes its window key, and `FrontSession` follows; `→` changed only that tab. `⌘W` closed only
  the front tab, and the tab beside it came to the front. While a tab closes, the next one becomes key *before*
  `windowWillClose` arrives, so the record of a closed tab (FR-008) must come from the closing window, never from `FrontSession`.
- **Benefit**: `LastWindowGuard` and its delegate proxy (`018` T099, T112) exist only because SwiftUI
  owns the window delegate. The window controller replaces them with a normal `windowShouldClose`.
- **Rejected**: `WindowGroup(for:)` with `openWindow`. It has no way to open a window without
  bringing it forward, gives no control over tab order or restoring, and keeps the delegate problem.

## R3. Settings versus per-tab options (FR-001, FR-001a)

- **Finding [CODE]**: Sort, layout, card size, and the five lock fields live in `AppSettings`
  (`Sources/ImageViewerCore/Persistence/SettingsStore.swift`), read in 25 places of the app target.
  `GalleryFilterModel` also turns `recursiveSubfoldersEnabled` off in settings on a folder change.
- **Decision**: An app-wide `AppSettingsHub` owns the stored `AppSettings` and is the only writer.
  Each session keeps `SessionViewOptions`. `model.settings` stays readable as before: it returns the
  hub's settings with the session's own options laid over them, so the 25 readers do not change.
  Writing splits the change: app-wide fields go to every session, per-tab fields stay in the session
  and are saved as defaults for new tabs.
- **Rejected**: Each session loads and saves its own copy. The last writer would silently undo
  changes made in another window.

## R4. One file operation at a time (FR-005)

- **Decision**: An app-wide `FileOperationLock`, taken by every file-changing command (Trash, Undo,
  Rename, Move, Copy, group, tags) before it starts and released when it ends. Each session keeps its
  own `BatchOperationRunner` and Undo step. `canPerform` reads the lock, so menus show the state.
- **Rationale**: The runner already handles progress, cancel, and rollback per session [CODE]. Only
  exclusion between sessions is missing.

## R5. Showing file changes in other tabs (FR-004)

- **Decision**: After an operation, the owning session publishes a `FolderChange` (removed, renamed,
  and added paths, and color tags). Other sessions apply removals and renames directly to their list, and rescan off
  the main actor only for additions. A hidden tab (R7) updates only its
  location, current item, selection, highlighted card, file details, the files of its open prompts and its Undo step, and the archive
  that it was opening, and rescans when it returns.
  Every change carries the number of its operation, and an Undo names the operation that it reverses. A file
  that went away counts as back only when that operation is undone, because its path alone does not tell it
  from another file.
- **Evidence [MEASURED]** (pull request ②): applying the removal of 10,000 selected items takes about `30 ms` per session. Told all
  at once, five hidden tabs held the main actor for `170 ms`. Told one after the other, the longest block is `50 ms`.
- **Evidence**: `017` measured the first screen of a 10,000-item folder at `0.7 s` (roadmap), and the
  budget test passes at `<= 1 s`. A direct change needs no scan, so it leaves room inside `1 s`.
- **Rejected**: Telling files apart by their file number. It survives a rename but not the safe save of an
  editor [MEASURED], so `⌘Z` would refuse a file that the user only edited.
- **Rejected**: Watching the file system. It would also react to changes by other apps, which is new
  behavior outside this scope.

## R6. Folder access shared by tabs

- **Evidence [SDK]** (`NSURL.h`): each `startAccessingSecurityScopedResource` must be balanced, and
  after the last balanced stop the app immediately loses access.
- **Decision**: `FolderAccessGrant`, a reference-counted object per authorized root. It starts access
  when created and stops it when the last holder releases it. Sessions, closed tab records, and Undo
  steps hold grants. Closing one tab therefore never removes access another tab still needs.

## R7. Memory with many tabs (FR-011, SC-002, SC-003)

- **Finding [CODE]**: Each `ThumbnailCoordinator` may keep `16 MB` (strip) and `96 MB` (browser). Ten
  unchanged sessions could hold over `1 GB`.
- **Decision**: A hidden tab drops its full-size image, surface, and both thumbnail caches, and stops
  its work. It keeps one still preview of at most `1,280 px` on the long side (about `4–5 MB`). A
  returning tab shows the preview at once and then the full image. Thumbnails reload through the
  existing `sessionEpoch` mechanism (PR #26).
- **Rejected**: One shared thumbnail cache. Its keys are relative file names, so equal names in two
  folders would show each other's pictures. PR #26 fixed that same kind of mix-up.
- **Evidence [MEASURED]** (T057, packaged app, ten tabs with photos of 6,000 × 4,000 pixels): 347 MB more than one tab, because
  each hidden canvas kept about 15 MB of screen buffers and the preview went through a full copy of 92 MB. A hidden tab therefore
  also takes its canvas out of the window, and the preview is drawn straight from the surface. After that: 112 MB more.

## R8. Decoder connection per tab

- **Decision**: Each session keeps its own `IsolatedDecoderClient`, as today.
- **Residual risk [CODE]**: The helper is one process for the whole app (`ServiceType` =
  `Application`). If a file in one tab crashes it, a decode running in another tab fails too, and the
  zero-retry rule shows that file as failed until the user selects another one. This already exists
  between a tab's own thumbnails and images. A test records the behavior, and the pull request
  discloses it.

## R9. Restoring windows and tabs (FR-008a)

- **Decision**: A separate file `windows.json` beside the settings file, with the same guards as
  `SettingsStore` (atomic write, symlink rejection, size cap, fail closed to "nothing to restore").
  Cap: `256 KB`, `40` tabs; further tabs are not saved, and the next start says how many. Tabs of the same authorized root share one bookmark entry, each at most
  `4 KB` as for favorites.
- The list is written only in `applicationWillTerminate`. At start it is read once and at once
  replaced by an empty list, so a crash leaves nothing to restore.
- Turning the setting off overwrites the file with an empty list. The repository forbids permanent
  deletion calls in `Sources`, and an empty list contains no folder information.
- **Rejected**: System window restoration. It saves without the user's choice and gives no control
  over what is stored. Storing in `settings.json` was rejected because of its `64 KB` cap.

## R10. Text recognition (FR-012–FR-015, SC-005, SC-006)

- **Decision**: Apple `Vision` (`RecognizeTextRequest`, accurate level), languages in the order
  Korean, English, with language correction.
- **Evidence [MEASURED]**, run with exactly the entitlements of the app and, separately, of the decoder
  helper:

| Check | Result |
|-------|--------|
| Works without the network entitlement | Yes, with both entitlement sets |
| Korean + English page, 1.4 MP, warm | `0.20–0.24 s`, 100% of characters |
| 38 lines, 12 MP, warm | `0.46–0.50 s`, 99.8% of characters |
| 17-point text (about 20 px) | 100% of characters |
| Language order English, Korean | 50% of characters: every Korean line was missing |
| Cancelling a running request | returned in under `1 ms` with an error |
| `30,000 × 40` and `1 × 1` images | no crash, no text |
| Memory with a 12 MP image | about `170 MB` in the process that runs it |

- **Finding that changes the specification**: The first recognition by a newly installed app took
  `15–16 s` in four separate cases. It did not repeat in later processes (`0.15–0.34 s`) or after
  signing the same bundle again. The system prepares its language model once per app. SC-005 now covers
  prepared recognition, and a new edge case requires a "Preparing…" message with Cancel. That it may
  repeat after a system update is [INFERRED].
- **Finding while writing T072 [MEASURED]**: Vision returns no line at all, or only some, when all text is lower than
  about one percent of the picture. That includes ordinary screenshots. No option or other size of the whole
  picture solved it reliably:

| Page | Whole picture | Overlapping tiles, `1,200–2,000 px` a side |
|------|---------------|--------------------------------------------|
| `1,920 × 1,080`, 50 lines of 13 px | nothing | all |
| `4,000 × 3,000`, 60 lines of 34 px | nothing | all |
| `5,120 × 2,880`, 90 lines of 24 px | nothing | all |
| `3,000 × 4,000`, 80 lines of 34 px | 45 lines | all |

  **Decision**: A picture with a side above `1,200 px` is read as a whole and in overlapping tiles, two at a time. Lines
  that cross tiles are joined between words, and a line found twice is kept once. Large and tilted text
  comes from the whole picture.
- The Korean-first order is fixed in one place and covered by a test, because the wrong order loses
  Korean without any error.
- **Limit of the evidence**: test pages were drawn with the system font. Photos and scans are less
  clean. SC-006 already limits itself to clean images.

## R11. QR codes (FR-016–FR-018, SC-007)

- **Decision**: `DetectBarcodesRequest` limited to QR. When nothing is found, try once more on an
  enlarged copy (×3, long side at most `4,096 px`).
- **Evidence [MEASURED]**: 23 of 25 small codes (`40–90 px`, five angles) were read as they were, and
  25 of 25 after enlarging. No wrong content in 45 codes. Four codes in one image were all found.
  About `15 ms` per image. Payloads with `javascript:` and `file:` addresses, line breaks, and
  text-direction marks came back unchanged, so the app must clean them itself.
- **Finding while writing T074 [MEASURED]**: As with text (R10), small codes in a large picture are missed, also only some of
  several. In `4,000 × 3,000`, `2` of `4` turned codes of `100 px` were found in the whole picture and `4` in tiles, in about
  `60 ms`. Codes of `50 px` needed enlarged parts, which took about `1 s`. **Decision**: read the whole picture and its
  tiles; when there is no code at all, read about twenty enlarged parts (×3, long side at most `4,096 px`).

## R12. Where recognition runs (FR-019–FR-021, Constitution VII)

- **Decision**: In `DecoderService.xpc`, on its own connection. The helper gets the same read-only file
  handle (and archive entry) as for a normal decode, decodes the frame again under the same limits, and
  returns only text and boxes.
- **Constitution VII** allows decoder helpers to receive *only* per-request read-only file handles.
  Passing the decoded picture back to the helper was the first design and was rejected for this reason.
- The second decode could see a changed file. The app compares size and modification time with those of
  the displayed image before showing a result, and drops the result when they differ.
- **Rationale**: QR content and image pixels are untrusted, and the helper has no file, bookmark, or
  network rights. A fault there cannot reach the user's files. R10 measured the same speed with the
  helper's entitlements.
- The connection has its own time limit of `60 s`, because the existing `15 s` limit is shorter than
  the first preparation. A cancel or timeout closes only this connection.
- **Evidence [MEASURED]** (T059, packaged app, recognition inside the real `DecoderService.xpc`, unchanged entitlements, new bundle
  IDs for the app and the helper, in a disposable copy of the code):

| Run | Result |
|-----|--------|
| First recognition after installing | `16.7 s`, 5 of 5 lines correct |
| Later ones, Korean and English page, 1.4 MP | `0.20–0.24 s`, 5 of 5 lines |
| 38 lines, 12 MP | `0.43–0.48 s`, 38 of 38 lines |
| First recognition after starting the app again | `0.28 s` |
| Memory of the helper with 12 MP | `190 MB` at most |

  These times are from before large pictures were also read in tiles (R10). With tiles, a page of 12 MP with 60 full lines takes
  `1.1 s`, and `1.9–2.1 s` while other tests run (T072). In the virtual machine of CI, where macOS recognizes with the CPU only, it takes
  `10–14 s`.

  The helper could neither read a file of the user nor open a connection ("Operation not permitted"), and neither process had a
  socket.
- **Rejected**: Recognition in the main process. It is simpler, but puts the parsing of untrusted
  content in the process that can write user files.

## R13. Opening an address (FR-017)

- **Decision**: `NSWorkspace.open` after the confirmation, behind the existing kind of narrow protocol
  so tests record the call. Accept only `http`/`https` with a non-empty host and without user name or
  password. Show the host in its encoded (Punycode) form.
- **Constitution VII**: The app ships no network client and requests no network entitlement. The
  system passes the address to the browser, only after an explicit user action.

## R14. Always on Top (FR-022)

- **Evidence [MEASURED]**: The window level belongs to each `NSWindow`, and in a tab group each tab
  is its own `NSWindow`. Setting one tab left the others at the normal level.
- **Decision**: Apply `.floating` to every window of the tab group, and again when a tab joins, leaves,
  or the window leaves fullscreen. A tab dragged out keeps the option of the window it came from. A tab that joins
  another window takes the option of that window.

## R15. Input and shortcuts

- **Evidence [CODE]**: Mouse buttons 3 and 4 are used (`018`), and button 2 (wheel click) is free. The
  app uses `⌥⌘T`; `⌘T`, `⌘⇧T`, `⇧⌘E`, and `⇧⌘K` are free.
- **Decision**: `⌘T` New Tab, `⌘⇧T` Reopen Closed Tab, `⇧⌘E` Recognize Text, `⇧⌘K` Read QR Code. Not
  `⇧⌘Q`, which logs the user out. `MenuShortcutUniquenessTests` covers them.
- Event monitors and fullscreen notifications act on the session of the event's own window instead of
  a single global model.
