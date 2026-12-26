# Research: `019` Independent Windows, Tabs, Always on Top & On-Device Recognition

**Date**: 2026-12-23 | **Host**: macOS 27.3 (26C62), Apple Silicon, Swift 6.4.4, Command Line Tools SDK

Evidence marks: **[MEASURED]** = run on this host, **[CODE]** = read in this repository,
**[SDK]** = Apple header documentation in the installed SDK, **[INFERRED]** = not directly
observed. Probe programs were throwaway and are not part of the repository. All measurements come
from `macOS 27.3`; `macOS 26` was verified by CI only, until the minimum became `macOS 27` (R17). The host of R1–R15 is the MacBook Neo, the development Mac until 2026-12-24 and
the daily-use Mac since then. Its numbers show that the limits hold there; since 2026-12-26 the Mac mini decides about them (R20). R16 was measured on 2026-12-24 on `macOS 27.3.1` (26C91)
with Xcode 27.3, on the MacBook Pro named there, the development Mac since then. T119 repeats on the MacBook Neo what the last changes affect.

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
- **Checking the locations** (T114). **Evidence [MEASURED]**, development Mac, 2026-12-24, small test programs:
  - 40 checks that never answer, started as Swift tasks, kept an unrelated task from running for the whole `3 s` that were watched, because they hold all
    threads of the shared pool (10 cores). With 9 of them, or with 40 on threads of their own, it ran at once. So the checks get threads of their own.
  - A bookmark of a folder on a disk image was resolved without connecting volumes. A deleted folder and a volume that is not connected gave the same
    error (`NSCocoaErrorDomain` 4) within `7 ms`. The bookmark still named the path and the volume, so the app can tell the two apart.
  - Not checked: a real network volume, and the MacBook Neo.
- The start resolves with [`withoutMounting`](https://developer.apple.com/documentation/foundation/nsurl/bookmarkresolutionoptions/withoutmounting) and
  `withoutUI`. Today it passes neither. Other developers report that resolving waits while a network volume is connected
  ([forum](https://developer.apple.com/forums/thread/831384)).
- **Quitting** (T173). **Evidence [MEASURED]**, development Mac, 2026-12-26: with a stand-in for a location that answers after `4 s`, saving the windows took more than `3 s`, because it made the
  bookmark and the path without symlinks on the main actor, one tab after the other. **Decision**: the app asks each folder on a thread of its own, all side by side, and waits at most `2 s` for all of
  them together. The bookmark of the last run is the fallback. Making the bookmark already when access is given was rejected: it costs time at every opening and only helps a tab that was opened in
  this run on a volume that is gone at its end; such a tab is counted. Not checked: a real network volume.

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
| Memory of the helper with 12 MP | `190 MB` at most (before tiles; see below) |

  These times are from before large pictures were also read in tiles (R10). With tiles, a page of 12 MP with 60 full lines takes
  `1.1 s`, and `1.9–2.1 s` while other tests run (T072). In the virtual machine of CI it takes
  `10–14 s`, because macOS recognizes with the CPU only there **[MEASURED]**: the log of the CI run
  [51583049704](https://github.com/Ezenitac-AiService/ImageViewer/actions/runs/51583049704) holds the message of the system "On-device compilation
  within a VM only supports CPU currently." right before the measurement.

  The memory of the helper was not measured again with tiles. On the development Mac the whole test process, with its test pictures, had at most
  `432 MB` resident during the 12 MP page **[MEASURED]**. That is no value of the helper. T119 measures the helper on the MacBook Neo.

  The helper could neither read a file of the user nor open a connection ("Operation not permitted"), and neither process had a
  socket.
- **`macOS 27` [REPORTED by other developers, not by Apple]**: With the older `VNRecognizeTextRequest`, later requests fail or never return, and then all
  following ones wait in the same process ([macshot #439](https://github.com/sw33tLie/macshot/issues/439), [TRex
  #95](https://github.com/amebalabs/TRex/pull/95)). This app uses `RecognizeTextRequest`, which these reports call unaffected. A cancelled request of it ended
  within about `0.2 s` on the development Mac [MEASURED]. The helper is one process for all connections, so closing a connection would not free a stuck
  recognition. **Decision** (changed on 2026-12-24, T126 withdrawn): this stays a known limit, and the helper does not end itself. Reasons:
  - It was never seen with the interface in use. Also during the one-time preparation of a new program, a cancel returned at once, and the next recognition
    succeeded after `13.7 s` [MEASURED].
  - Ending the helper does harm. `launchd` starts a job at most once every 10 seconds by default (`man launchd.plist`). In a small test app a helper that
    ended itself 3 s or 7 s after its start came back only after `7.0 s` or `3.0 s`; after 12 s it came back at once [MEASURED]. Thumbnails give up
    after `10 s`.
  - A request that met the end of the helper failed in 6 of 6 tries aimed at that moment [MEASURED]. The app would then remember a healthy image as failed and
    not decode it again right away [CODE].
  - If it is seen one day, a separate helper only for recognition is the first design to examine, because its end would not touch decoding.
- **Rejected**: Recognition in the main process. It is simpler, but puts the parsing of untrusted
  content in the process that can write user files.

## R13. Opening an address (FR-017)

- **Decision** (changed on 2026-12-24, T117): After the confirmation, look up the application that opens a neutral `https` address, and open the address
  with `NSWorkspace.open(_:withApplicationAt:configuration:completionHandler:)`, behind the existing kind of narrow protocol so tests record the call. Accept only `http`/`https` with a non-empty host and without user name or
  password. Show the host in its encoded (Punycode) form.
- **Rejected**: `NSWorkspace.open(_:)`, the first decision and the code until T117. It names no application. Apple describes `NSWorkspace` as a way to open the
  app that belongs to a universal link ([Allowing apps and websites to link to your
  content](https://developer.apple.com/documentation/xcode/allowing-apps-and-websites-to-link-to-your-content)), and `NSWorkspace.h` has
  `requiresUniversalLinks`, off by default, to allow only that. The plain call does so too (T125, below).
- **Evidence [MEASURED]** (T125, 2026-12-24, development Mac, `macOS 27.3.1`): packaged copy of the app with its own bundle ID, unchanged entitlements, and
  a launch argument that made the call. Default browser: Google Chrome. The site apps were not running before.

  | Address | Naming the browser | `NSWorkspace.open(_:)`, the code until T117 |
  |---------|--------------------|------------------------------|
  | `https://example.com/` | Chrome, no error | not tried |
  | `https://numbers.apple.com/…` (Numbers installed) | Chrome, no error, Numbers not started | Numbers started |
  | `https://chatgpt.com/g/g-p-…/project` (ChatGPT installed) | Chrome, no error, ChatGPT not started | ChatGPT started |

  The sandbox allows the call, and naming the browser is enough, although the article of Apple names this call for universal links as well. In all
  cases `urlForApplication(toOpen:)` gave Chrome also for the address of the site itself. The fallback, offering only Copy, is not needed.
  Not checked: another default browser, such as Safari, and the content of the opened pages.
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
- **Evidence [MEASURED]**, 2026-12-25, MacBook Pro 14-inch (`Mac17,2`, M5), `macOS 27.3.1`, Swift 6.4.4, with small programs outside the
  app that have a menu item and a focused SwiftUI view with `onKeyPress`, and send key events through `NSApplication.sendEvent`:

  | Key | Focus | Menu item | Who gets it |
  |-----|-------|-----------|-------------|
  | `Space` | in the view, also after a click beside it | enabled | the view |
  | `Space` | lost (first responder is the window) | enabled | **the menu item** |
  | `Space` | lost | disabled | nobody |
  | `⌘G` | in the view | enabled | the menu item |
  | `⌘G` | in the view | disabled | nobody |

  This agrees with Apple's order of key events, key equivalents before the first responder ([Cocoa Event
  Architecture](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/EventOverview/EventArchitecture/EventArchitecture.html)).
  Whether the question before an address opens can lose the focus in the app is not known.
- **Evidence [MEASURED]**, 2026-12-25, same Mac, tests in a disposable copy of `7c04597` that press the controls through the accessibility interface: the
  prompts cover the toolbar only for the pointer. During each of the six prompts the toolbar buttons were still exposed. Pressing
  them during Rename and New Folder from Selection opened the sidebar and changed the view and the thumbnail strip; during the Trash confirmation the
  sidebar opened. The marks of the codes on the picture were exposed as well, and pressing one chose another code, except during the question itself. For Rename:

  | Change | Buttons behind the prompt exposed | Pressed |
  |--------|-----------------------------------|---------|
  | none | yes | the view changes |
  | prompt marked as modal (`isModal`) | no | cannot be pressed |
  | view behind the prompt disabled | yes | nothing happens |
  | both | no, and again after the prompt has closed | cannot be pressed |

  With both changes, made once around all six prompts, only the controls of the prompt itself were found in each of the six, and no code on the picture.
- **Evidence [MEASURED]**, same day, Mac, and kind of copy: When the window has taken the focus from the prompt, `Esc` does nothing during the question before an address opens and
  during the Trash confirmation of one item; the other four prompts close, because their Cancel button has the shortcut for cancelling. With such a
  shortcut (tried with an additional hidden button) both close as well. `Esc` still cancelled all six after their window had been hidden and shown again.
  The fields of Rename and of the archive password have only a placeholder and no label; the field of New Folder from Selection has one.

- **Evidence [APPLE]**: Elements beside a visible modal element are ignored by assistive technologies ([`isModal`](https://developer.apple.com/documentation/swiftui/accessibilitytraits/ismodal)).
- **Evidence [APPLE]**: `Esc` is one of the ways to cancel an alert on `macOS` ([Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/alerts)).
- **Evidence [W3C]**: Mark a dialog as modal only when the content outside is blocked for every user ([ARIA Authoring
  Practices](https://www.w3.org/WAI/ARIA/apg/patterns/dialog-modal/)). It is written for web content and used here only as guidance.
- **Decision**: The focus of a prompt is no protection, and neither is its area. While a prompt is open, the menu items and the whole view behind it are
  disabled, and the prompt is marked as modal. The Cancel button of every prompt has the shortcut for cancelling (T137). Dropping something stays possible, because the drop belongs to the view around both.
- **Not verified**: Whether `Tab` reaches a control behind a prompt today, and how VoiceOver itself behaves (M1).

## R16. Where the checks of a pull request run

**Replaced in part by R19**: from PR ⑧ on, a merge needs no macOS job of GitHub, and the restart (T150) and the comparison of the content on `main` (T156) are dropped. The measurements stay valid.

- **Development Mac**: MacBook Pro 14-inch (Mac17,2), M5 with 10 cores, 32 GB, `macOS 27.3.1`, Xcode 27.3, Swift 6.4.4.
- **Evidence [MEASURED], GitHub, 2026-12-21 to 2026-12-24**, from the 83 runs that are still listed:
  - 15 jobs never received a runner and ended after about 15 minutes without one step. GitHub's message names "capacity constraints".
    Both runs of `aea562a`, the last commit of pull request #35, ended this way.
  - Successful runs took mostly 3–14 minutes on 2026-12-21 and 22–39 minutes on 2026-12-24, waiting included. In recent runs the build
    took 37–64 s, the normal tests 223–523 s, TSan 392–820 s, ASan 283–516 s, and packaging 72–104 s.
  - 25 of 58 commits were checked twice, by the push and by the pull request.
  - CI also found what the development Mac had not: a slow file change with hidden tabs, the timer of T122, and a compile error with Swift 6.3.
    So it is shortened and not removed.
- **Evidence [MEASURED], development Mac, tree of `aea562a`**:

| Part | Time | Result |
|------|------|--------|
| Three builds side by side (part of the files were already built) | 64 s | pass |
| `ImageRecognizerTests`: normal, TSan, ASan one after another | 58 s | pass |
| Timing suites and the three suites with a time limit: 92 s, 179 s, 128 s one after another | 399 s | pass |
| All other tests, three variants side by side | 138 s | pass, except the restore time limit, which passes alone |
| Sum of the parts, without governance and packaging | about 11 min | as one command: see below (T123) |

  One after another without this order, the tests alone took 881 s in the last recorded run (T083 log), builds not included. That run was on the MacBook Neo, so the
  difference comes from both the faster Mac and the order.
- **Limits of running side by side [MEASURED]**: With three processes, `ImageRecognizerTests` failed in all of them with `e5rtError`, and took more
  than 420 s instead of 10 s. The cause is the one-time preparation (R10) of several new programs at once, and every new build is a new program: three new
  programs side by side failed in 4 of 45 recognitions and needed `13–25 s` for the first one, while three prepared ones had no failure in 45. One new
  program alone had none either, also with two requests at once or after a cancel. The time limit for restoring windows failed as well. Alone, both pass. Recognition and time limits therefore run alone.
- **Decision**: The full run is local and is the gate for a merge. GitHub checks each commit of a pull request once, on `macOS 26` with Swift 6.3 (since R17 on `macOS 27`), without
  sanitizers and timing tests, which should take 6–12 minutes [INFERRED from the steps above]. TSan and ASan run there after the merge and before a release.
- **Devices**: The development Mac shows regressions. The MacBook Neo decides about time and memory limits (until 2026-12-26; since then the Mac mini, R20), because the app is used most on it and it is
  slower. After pull request ③, `macOS 27` becomes the minimum, and CI moves to the image `xcode-27`, which runs on `macOS 27` ([GitHub
  changelog](https://github.blog/changelog/2026-10-16-xcode-27-runner-image-generally-available/)). Then the versions of CI and of both Macs agree.
  **Risk [REPORTED]**, followed up in R17: On that image accurate recognition fails with `e5rtError`, because the model cannot be prepared without a Neural Engine ([clipsody
  #13](https://github.com/tillackt/clipsody/pull/13)). Not checked in pull request ④. The pull request for `macOS 27` has to try `ImageRecognizerTests` there first.
- **Widened limits [CODE]**: Two existed only for CI: `PerfBudget.scaled` allowed three times every limit when `CI` is set (since `017`), and
  `RecognitionPerfTests` allowed `30 s` in a virtual machine (`440dffa`). The limits on a Mac were never changed. T124 took the timing tests out of
  CI and removed the first, T128 removed the second. The factor `10` for TSan and ASan stays, because these tools slow the app down themselves.
- **Original limits on the development Mac [MEASURED]** (2026-12-24, tree of `aea562a`, timing suites alone): all pass at the first attempt.
  12 MP recognition `0.93 s` (limit `3 s`), longest block with 10,000 items `60 ms` (limit `100 ms`), and restoring 20 tabs delays the first image
  by `410–489 ms` in four runs (limit `500 ms`). The last one has almost no reserve, and the value of the MacBook Neo was not recorded.
- **Gaps in the workflows [CODE]**: `ci.yml` cancels a running check when the next push comes, also on `main`. That happened there twice on 2026-12-23.
  GitHub also keeps only one waiting run in a group ([concurrency](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency)),
  so each commit on `main` needs its own group. `release.yml` checks out no tag, so a start by hand builds the chosen branch and not the tag that was typed in. T124 closed both.
- **Missing values [CODE]**, before T123: every test file with a time limit reported in its own way or not at all. `FilterPerfTests`, `ViewerPerformanceTests`, and the
  limits in `FileOrganizationFlowTests` and `ViewLockFlowTests` printed no value, `SelectionPerfTests` printed some, and the others printed theirs without the limit. An
  earlier version of this note named 6 files without a value; three of them did print one. Since T123 all of them print one form, `RecognitionPerfTests` since T128.
- **The local full run as one command [MEASURED]** (T123, commit `7a8ba4f` of pull request ④, development Mac, already built files, 2026-12-25): pass in `9.0 min`,
  635 tests in each variant. Timing tests `88 s`, `164 s`, and `123 s`, all other tests side by side `126 s`, packaging and launch about `20 s`. Every limit was met at the first
  attempt. The highest share of its limit had restoring 20 tabs, with `459 ms` of `500 ms`; the run before gave `370 ms`. Text recognition was not in it, because its tests
  come with pull request ③. With them the run takes `9.9 min` for 710 tests in each variant (T128, `480534b`).
- **Restoring 20 tabs has no reserve [MEASURED]**: The run of T124 (`47bd392`) needed a second attempt: `593 ms`, then `498 ms`, with a limit of `500 ms`. With the runs before
  (`410–489 ms` in four, then `370 ms` and `459 ms`) and the one after it (T128, `383 ms`), one of eight went over it at the first attempt, on the faster of the two Macs and without a change of the app.
- **Size of the pull requests**: Pull request ③ has 56 files and 3,880 added lines. Google recommends one self-contained change and calls 1,000 lines usually too large
  ([Small CLs](https://google.github.io/eng-practices/review/developer/small-cls.html)), and DORA recommends [small
  batches](https://dora.dev/capabilities/working-in-small-batches/). So the checks (④) and the correction to US2 (⑤) get their own.
- **Rejected**: No CI at all: nothing else covers a clean machine, and until that change `macOS 26` and Swift 6.3. A self-hosted runner on the development Mac: the repository is public, and GitHub
  advises against it, because a pull request from a fork can run its code there ([Secure
  use](https://docs.github.com/en/actions/reference/security/secure-use)). iOS simulators: the app has no iOS target.
- **Evidence [MEASURED]**: The Python 3.9 of Xcode has a module named `packaging`, so `python3 -m unittest packaging/verify/…` finds no test on the
  development Mac. `python3 -m unittest discover -s packaging/verify -p 'test_*.py'` runs all of them, and CI uses it since T124.
- **Remaining risk**: A missing runner can still delay a merge. GitHub limits macOS jobs that run at the same time ([Actions
  limits](https://docs.github.com/en/actions/reference/limits)), so fewer jobs may help but give no guarantee.

**Addition of 2026-12-25: GitHub has too few Macs (Constitution `v6.2.0`)**

- **Share of jobs without a runner [MEASURED]** (API of GitHub, last 200 runs, 2026-12-21 to 2026-12-25 10:27 UTC; a job that ended after about 15 minutes without a
  runner, jobs cancelled for another reason left out): `32 %` on 2026-12-23 and `35 %` on 2026-12-24 (both `macos-26`), and `20 %` on 2026-12-25 (`xcode-27`). It is not
  a fault of one image. Of the 47 jobs, 25 were the governance audit, which runs for about 10 seconds and needs no Mac. Jobs that got a runner waited mostly 0, 5, or 10 minutes.
- **Cause [REPORTED by GitHub]**: Use has grown faster than the number of Macs. More come in January, and service should be "roughly" normal again over January and
  February 2027, which GitHub calls a plan and no promise ([answer of
  2026-12-13](https://github.com/orgs/community/discussions/211885#discussioncomment-20363545)). A maintainer of the images calls it a capacity issue too, and says that a
  restart may need several attempts ([runner-images 15291](https://github.com/actions/runner-images/issues/15291)).
- **Decision**: One macOS job for a merge, and Linux for what needs no Mac. With one job, four attempts succeed in `98.5 %` of the cases at `35 %` lost jobs, and with two
  jobs a first attempt succeeds in only `42 %` **[INFERRED]**, if the attempts are independent of each other. After 24 hours and four attempts the maintainer may decide on a merge.
- **How to tell a missing runner [MEASURED]**: The jobs of runs `51770471217` (no runner) and `51768627197` (replaced by a newer commit) both have the conclusion `cancelled`,
  the `runner_id` 0, and no step. Only the message of the job differs. Reading it needs the permission `checks: read`, and a restart needs `actions: write`, which also
  allows cancelling a run ([permissions](https://docs.github.com/en/rest/authentication/permissions-required-for-github-apps),
  [syntax](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax)).
- **Open**: Whether the end of a run that `GITHUB_TOKEN` restarted starts another workflow. GitHub says that most events of this token start none
  ([GITHUB_TOKEN](https://docs.github.com/en/actions/concepts/security/github_token)), and that `workflow_run` chains at most three levels
  ([workflow_run](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#workflow_run)). No source answers it for a restarted run
  (searched on 2026-12-25). T150 finds out.
- **Restarting several jobs [REPORTED by a user]**: After the restart of one job, the old number of another one is refused with `403`, "Only jobs from the current attempt can be re-run"
  ([discussion 176756](https://github.com/orgs/community/discussions/176756), without an answer of GitHub). The call for all failed jobs has no such limit, but would restart a job that really failed too.
- **Restarting an older commit [INFERRED]**: A new run cancels the running one of the same concurrency group ([GitHub](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency)).
  Runs of one pull request share a group. No source says whether a restarted run counts as new, so only the run of the newest commit is restarted (T150).
- **Held runs [REPORTED by GitHub]**: Since 2026-07-28 GitHub holds runs in public repositories that look harmful until somebody with write access approves them
  ([changelog](https://github.blog/changelog/2026-07-28-github-actions-holds-unproven-workflows-for-approval)). Such a run is waiting and has not lost a runner.
- **Checks for documents only [MEASURED]** (API of GitHub, 2026-12-25): The 8 pull requests from 33 to 42 started 22 runs of `CI` with 30 attempts. 7 runs with 11 attempts were for a commit that
  changed only `*.md` files since the run before. **Decision**: The record of the full run goes into the pull request (T153, T141).
- **The same content on `main` [MEASURED]** (same day): For all 8 pull requests the tree of the commit on `main` is the tree of the last checked commit. `Build, Test & Package` therefore repeats
  a result there, and only the sanitizers are new. **Decision** (user, 2026-12-25): The passed job of the pull request counts on `main` for exactly the same tree (constitution `v6.2.0`, T156).
- **An unreliable test on `main` [MEASURED]**, 2026-12-25: TSan failed for `c7962d9` (run 51774945455; its log was read, and the run was removed from GitHub later that day) in `saysOpenedOnlyWhenShown`,
  2 of 10 cases, without a report of a data race; ASan passed. In a disposable copy the test passed with the usual order. When the error of the picture came while the archive was read, one of the two cases failed with
  the same message. When the test waited for that error first, all cases passed, also with an answer `200 ms` late. So the test is at fault and not the app (T154).
- **Lint [MEASURED]**, 2026-12-25, `swift format lint` 6.4.4 of the installed toolchain on `Sources`, `Tests`, and `Package.swift`: With 4 spaces and 200 columns it reports about 2,070 places. About 1,690 are
  layout, which no rule can turn off, 235 are semicolons, and the rest belongs to 9 other rules, with 2 to 79 places each: 64 in the app and 84 in the tests, 148 in all. **Decision**: The step fails for the rules that are turned on and only counts the layout (T157).
- **Exchanged files [GITHUB]**: Published files and their tag can be changed as long as "immutable releases" is off, as it is here. GitHub recommends a draft with all files that is then published
  ([concept](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases)), which `release.yml` and the user do already (T148).
- **Linux image**: `ubuntu-24.04` has Python 3.12, Bash 5.2, Git, and Perl, which `shasum` needs
  ([image](https://github.com/actions/runner-images/blob/main/images/ubuntu/Ubuntu2404-Readme.md), read on 2026-12-25). The checks ran only on `macOS` so far (T146).
- **Rejected**: A self-hosted runner (see above). Larger runners: GitHub says they have room, but they cost money and need a Team or Enterprise plan
  ([limits](https://docs.github.com/en/actions/reference/limits)), and the repository belongs to a personal account. Leaving out the check by path or commit message: GitHub counts a skipped job
  as passed ([status checks](https://docs.github.com/en/pull-requests/reference/status-checks)). Code scanning of Swift as a required check: it needs a Mac as well
  ([code scanning](https://docs.github.com/en/code-security/reference/code-scanning/workflow-configuration-options)).

## R17. `macOS 27` as the minimum

**Replaced in part by R19**: the minimum is `macOS 27.3` from PR ⑧ on, and GitHub no longer runs tests.

- **Decision**: The app and its helper require `macOS 27.0`. `Package.swift` uses tools version `6.4`, because `.v27` is available only from `PackageDescription`
  6.4 on **[SDK]**, so building needs Swift 6.4 or later. Every GitHub job that needs `macOS` runs on the image `xcode-27`; until PR ⑧ that is every job (R16, T146).
- **Conditions of the constitution**: `macOS 27` is generally available, both Macs run `27.3.1` (R16), and the image is generally available ([GitHub
  changelog](https://github.blog/changelog/2026-10-16-xcode-27-runner-image-generally-available/)). It has `macOS 27.0.1`, and Xcode 27.1 is its default
  ([image](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md), read on 2026-12-25). No label `macos-27` exists, and
  `macos-latest` is `macOS 26` ([runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)). So the governance check accepts `xcode-27` only.
- **Names of the required checks**: "Build, Test & Package" and "Governance Audit". The old names said `macos-26` and "Sanitizers", which both would be wrong. The new ones
  name no version, so the next change of the runner needs no change of the ruleset. The ruleset of `main` still requires the old names, and only the owner changes
  it, when this pull request merges. Rejected: keeping the old names, because a check would then name a system on which it does not run.
- **Users on older versions**: They keep the last release that supported them. This native app was never released for them. The last published release is the
  pre-release `v1.1.0-alpha.1` of the former Rust app **[MEASURED]** (`gh release list`, 2026-12-25). The release notes say so.
- **New warnings [MEASURED]**: With `macOS 27` as the minimum the compiler reports four parts of `AVAssetWriter` as deprecated. All are in the test helper
  `Tests/ImageViewerMacAppTests/Support/GalleryFixtureBuilder.swift`, and none is in the app. They still work, so the helper stays.
- **Recognition on the image (risk of R16)**: **It fails there [MEASURED]** (2026-12-25, commit `9cc20b1`, [run
  51715510541](https://github.com/Ezenitac-AiService/ImageViewer/actions/runs/51715510541), Swift 6.4). All 8 tests of `ImageRecognizerTests` that need an answer of the
  accurate recognition fail, with 14 issues: `.unknownError` of Vision, and `.decodeFailed` where the test goes through the call of the helper. The other 681 of 689
  tests pass, also those that read QR codes. Packaging and the launch check did not run, because they come after the tests. The same tests pass on the development Mac with `macOS 27.3.1`,
  and passed on the image `macos-26`. The first trial (`620996c`) got no runner within 15 minutes and says nothing.
  - **Cause [MEASURED]**: `macOS` cannot prepare the model of the accurate level on the image. Its log says `E5RT Error: e5rt_e5_compiler_compile call failed (Code: 11)`,
    and Vision reports `TextRecognition.CRImageReaderError.unknownError`. That is the failure clipsody reported. Neither the issues of
    [runner-images](https://github.com/actions/runner-images/issues) nor the forum of Apple had an answer for it (searched on 2026-12-25).
  - **The fast level is no way out [MEASURED]**: it does not support Korean and read "전환 확인" as "A42F" on the development Mac. The fallback of clipsody would break FR-013.
  - **Another compute device is no way out either [MEASURED]**: a small program chose the device with `setComputeDevice(_:for:)` ([run
    51717516322](https://github.com/Ezenitac-AiService/ImageViewer/actions/runs/51717516322), temporary commit `36c80f0`, reverted). The image offers no Neural Engine, only a virtual
    GPU and the CPU. CPU, GPU, and the default failed with the same error in both attempts. On the development Mac all three read the same picture.
  - **Decision** (2026-12-25, by the owner): GitHub leaves out the 8 tests that need an answer of the accurate recognition, on pull requests, on `main`, and before a release
    (T135, Constitution `v6.1.0` "Tests of the real text recognition"). They are the suite `AccurateImageRecognizerTests`, unchanged except that the two checks of
    `sizeForReading` moved into a test of their own, which GitHub runs. The local full run needs all of them in all three variants. The governance check refuses
    a step that leaves out anything else, and another test in that suite.
  - **What is lost**: GitHub no longer shows that text recognition works on a clean machine. The test of a cancelled recognition still runs there, but any error
    satisfies it, so on that image it proves only that nothing hangs or crashes.
  - **Return**: when GitHub changes `macOS` in the image, or Apple corrects the error, try the suite there again and end the exception.
  - **Rejected**: waiting for a corrected image, because nobody has announced one and every later change would wait for it.

## R18. Messages, waiting, and their announcement (Phase 18)

- **Evidence [MEASURED]**, 2026-12-25, MacBook Pro 14-inch (M5), `macOS 27.3.1`, Swift 6.4.4, tests in a disposable copy of `7c04597`: a refused
  file command changes the picture of the window, but in fullscreen with the toolbar hidden not one pixel changes, because the
  message bar is drawn only together with the toolbar. After a jump into an archive that was cancelled, or that had been damaged since the
  app looked at it, the notice says "Opened". A damaged archive that the app sees for the first time is skipped, as before.
- **Evidence [APPLE]**: `NSAccessibility.Notification.announcementRequested` is posted to `NSApp` in Apple's own example, as
  `AccessibilityAnnouncer` does ([documentation](https://developer.apple.com/documentation/appkit/nsaccessibility-swift.struct/notification/announcementrequested)).
  An announcement with high priority can interrupt other speech and cannot be interrupted itself ([WWDC23
  10036](https://developer.apple.com/videos/play/wwdc2023/10036/), shown there for iOS). The app always uses high priority, so of two
  announcements at once one may be lost. Two that contradict each other must not be made. The documentation of the newer
  `AccessibilityNotification.Announcement`, which `macOS` has as well, says the same about high priority ([Apple](https://developer.apple.com/documentation/accessibility/accessibilitynotification/announcement)).
  That `NSAccessibilityPriorityLevel` behaves alike is an assumption; its documentation does not say it. Apple's example for AppKit uses medium.
- **Evidence [MEASURED]**, same Mac, 2026-12-25: The waiting text takes about `4.0 s` in Korean and `3.4 s` in English (`say`, not VoiceOver). It starts
  at `1 s`, and the result comes at `2 s` at the latest. With high priority the text would hold back the result.
- **Evidence [MEASURED]**, same Mac and copy: The red text of the message bar on its background has a contrast of `3.2:1` in the light and `4.48:1` in the
  dark appearance; over a white picture it would be `3.1:1` to `3.2:1`. Apple asks for `4.5:1` for text of this size ([Human Interface
  Guidelines](https://developer.apple.com/design/human-interface-guidelines/accessibility)). A refusal was still shown after `10 s`; only another picture or
  a later command takes it away. A jump that is refused because a file operation is ending also says "Opened".
- **Evidence [APPLE]**: Fullscreen puts the content first ([Human Interface
  Guidelines](https://developer.apple.com/design/human-interface-guidelines/going-full-screen)), and an explicit action is better than an element that goes away after a time
  ([Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/accessibility)).
- **Evidence [APPLE]**: "Avoid labeling a spinning progress indicator", because people usually started the process themselves; where a description helps, it
  should be accurate and not a vague term like "loading" ([Human Interface
  Guidelines](https://developer.apple.com/design/human-interface-guidelines/progress-indicators)). A restored tab waits without an
  action of the user, and Constitution II asks for a text for VoiceOver.
- **Evidence [W3C]**: A status message is one about the result of an action, the waiting state, the progress, or an error ([WCAG 2.2,
  4.1.3](https://www.w3.org/WAI/WCAG22/Understanding/status-messages.html)). It is written for web content and used here only as guidance.
- **Decision**: The waiting text names the location, as "Opening “%@”…" does for an archive, and is announced after `1 s` like that notice, because most waits
  end earlier. Announcements of work that is still running have low priority, results keep high priority. Every refusal is announced, also with the same text, because each is the result of a new action. The message bar is also drawn in
  fullscreen while the toolbar is hidden, and gets a button that closes it instead of a time limit. A picture that the slideshow shows by itself announces nothing,
  because nobody asked for it and one could follow every few seconds.
- **Evidence [MEASURED]**, same Mac, 2026-12-25: `LogRedactor.sanitize` removes U+0000–U+001F and U+007F, but keeps U+0085, U+009B, U+2028, U+2029, U+202E, and U+2067.
- **Evidence [UNICODE]**: U+202E forces the characters after it to be shown from right to left ([UAX #9](https://www.unicode.org/reports/tr9/), 2.2). The same
  document separates the explicit formatting characters (2.1–2.5) from the implicit marks (2.6), which work like an ordinary letter. Text that is shown
  differently from what it is counts as a weakness of its own ([CWE-451](https://cwe.mitre.org/data/definitions/451.html)).
- **Decision**: `sanitize` also removes U+0080–U+009F, U+2028, U+2029, and the explicit formatting characters U+202A–U+202E and U+2066–U+2069 (T144). The marks
  and the joiners stay, because names in some scripts and emoji need them. Letters that only look alike stay as well; that is not solved here.
- **Evidence [MEASURED]**, same Mac, 2026-12-25: `sanitize` recognizes only paths of the letters `A`–`Z`, digits, `.`, `_`, and `-`. Of `/Users/alice/내 사진/a.png`
  it leaves `<redacted>/alice/내 사진/a.png`, and `/Users/홍길동/a.png` stays whole. No message with a full path was found in the code, so this is a gap in the
  protection and no known leak. An error message with a full path is an example of a known weakness ([CWE-209](https://cwe.mitre.org/data/definitions/209.html)), and Constitution VII asks for its removal.
- **Decision**: `sanitize` also replaces everything from a `/` that begins a path to the last `/` after it (T144). A `/` begins a path at the start of the text or after a
  space, a line break, a tab or another control or invisible formatting character, a quotation mark, an opening bracket, a dash other than `-`, or one of `, ; : = < > |`, when no space and no end of the text follows. This happens before control characters
  are removed. An ANSI code counts as such a character as well (tried on 2026-12-26: when the codes are removed first, a path directly after a letter and a code stays whole). A small program outside the app removed the paths of 8 messages completely, left `3 / 10`, `1/2`, `사진/여름 휴가/a.png`, a relative path with an emoji, and the message about forbidden characters
  in a name as they are, and took less than `10 ms` for `100 KB`. What is removed today is still removed.
- **Corrected on 2026-12-25 [MEASURED]**: the first form of this rule knew only the space, quotation marks, opening brackets, `<`, `:`, and `=`. It left `/Users/홍길동/사진/a.png` whole after a line break, a tab, a comma, and a dash (`—`).
- **Evidence [MEASURED]**, same Mac, 2026-12-25: In a test process SwiftUI builds its accessibility tree only after
  `NSApplication.shared.accessibilitySetValue(true, forAttribute: "AXEnhancedUserInterface")`. Without it no button of the toolbar was found, also not in a
  key window; with it all were. Apple does not document this attribute, so it may stop working. It works on the GitHub image
  as well: the tests of T137 that need the tree passed there ([run 51765954241](https://github.com/Ezenitac-AiService/ImageViewer/actions/runs/51765954241), commit `7958f4f`).
- **Decision**: Tests of labels and of what is reachable use this attribute, only in the test target, and set it back afterwards, because it counts for the whole
  process. They first require that a known button is found, so that an empty tree fails and does not pass. They are the same tests on GitHub,
  because the constitution lets only tests of the real text recognition be left out there. GitHub builds the tree (above). If a later `macOS` does not,
  these tests are replaced everywhere, not only there, by checks of the source as in `LocalizationParityTests`, what is reachable is checked in the packaged app, and the
  reason is recorded here.
- **A message is lost when a picture appears [MEASURED] [CODE]**, same Mac, 2026-12-25, disposable copy of `653828a`: the real decoder had read the picture and its answer was held back, a copy of two files failed, and undoing it failed as well, so that one file
  stayed at the destination. The message that named it was there before the answer and gone after it, in 3 of 3 runs. The message of a failed tag was lost in the same way. When the picture was there before the operation, both messages stayed. The cause
  is `keepsMessage` in `scheduleDecode`, which is fixed when the decoding starts. Found by the review of T154. **Decision**: a decoding clears or replaces only a message that was there when it started (T169). The error of a picture that cannot be shown would then appear
  nowhere, because nothing else in the window gives the reason, so it waits until the message is gone. A failed tag is the way to see this by hand: the call that the app uses fails at once on a locked file (measured, error `-5000`), while copying first asks for a folder.
- **Two more cases of the same kind [MEASURED]**, same Mac, 2026-12-25, disposable copy of `653828a` with the real decoder: (1) A tab showed the error of a picture that cannot be decoded and was hidden, the picture was moved to the Trash in another tab, and the first tab was shown again. The next
  picture appeared with the error of the deleted one above it, in 3 of 3 runs, although the constitution says that a result of the earlier item must not stay visible (VII). The cause is `keepsMessage: true`, which keeps every message and does not know whose it is. (2) During a slideshow the
  message of a failed tag was gone after the next picture, in 2 of 2 runs; by default that is `3 s`. **Decision**: the app knows for each message whether it is the error of a picture. Such an error goes with its picture, and every other message goes only with a picture that the user opens, a later command, or its button (T169). This rule was tried in the same copy: its new tests passed (a picture deleted in another window, in
  another tab while hidden, and as the last one; the slideshow; a late answer with a good and a damaged picture), and so did the 429 other tests of the app, without those of time limits and of the real text recognition. Not tried: a failed copy during a slideshow, and the packaged app.
- **Evidence [MEASURED]**, same copy: a PNG file cut to `1000` bytes is still shown in part, one cut to `100` bytes cannot be decoded. A check by hand of a damaged picture uses the shorter one.
- **The button and the keyboard focus [MEASURED]**, development Mac, 2026-12-26, a small program and the tests of the app: `Tab` reaches a button with `.focusable()` also when the system setting for keyboard navigation is off, and not
  one without it. A window that opens with such a button gives it the focus at once, so `Space` would have closed the message instead of starting the slideshow. **Decision**: the button takes the focus only after it has appeared (T142).
  AppKit moves the focus by `Tab` only in the key window, which a test process never has; the tests call `selectNextKeyView` instead.
- **Paths directly after a sign** (review T149, 2026-12-26) **[MEASURED]**: `/Users/홍길동/비밀/a.png` stayed whole after `.`, `!`, `)`, `→`, a letter of another script, and some others. Taking each of these as the
  beginning of a path was rejected: folders are called `여행 (2024)` and `부산!`, and `여행 (2024)/a.png` would lose its name. **Decision**: there `/Users/`, `/Volumes/`, `/var/`, `/tmp/`, and `/Network/`
  decide. `/Home/`, `/Library/`, and others were tried and left out: they are also names of folders of pictures, and the names of the user do not stand directly below them.
- **A test process and text fields** (review T149) **[MEASURED]**, development Mac, 2026-12-26: a text field that gets the focus makes password AutoFill of `macOS` ask for a view of another process. Twice on that day a reply of
  such a view ended a whole test run with an exception on a background thread (`NSRemoteView`); that AutoFill caused both is likely and not proven, because the exception could not be repeated. **Decision**: the test target
  turns this one step off, which Apple does not document; then no view is asked for, and typing still works. A test fails when `macOS` renames the method. The app keeps AutoFill. The key
  `NSAutoFillHeuristicControllerEnabled` did not help.
- **`Esc` with two windows on screen in a test process** (review T149) **[MEASURED]**: `NSApplication.sendEvent` did not bring the key to the window that the event names, because no window of a test is the key window. Given to
  the window itself in the same state, it closed the prompt. So this was a fault of the test and not of the app.
- **Not verified**: No announcement was ever heard with VoiceOver (M1).

## R19. The development Mac checks, GitHub keeps the least, `macOS 27.3`, and three target Macs

- **Decision** (user, 2026-12-25): The local full run on the development Mac is the only condition of a merge besides the governance checks, which run on Linux. GitHub uses no Mac at all: the development Mac
  also builds the file of a release. The minimum is `macOS 27.3`. The app is made for the MacBook Pro 14-inch (M5), the MacBook Air (M5), and the MacBook Neo, and is developed and checked on the first and the last (since 2026-12-26 the Mac mini is a target too and takes the place of the last in the checks, R20).
- **What GitHub could never check [MEASURED]**: Its Macs are virtual machines. On `macos-26` the log of the system said "On-device compilation within a VM only supports CPU currently.", and a page of 12 MP took `10–14 s` (R12), against `1.1 s` on the
  development Mac. On `xcode-27` there is no Neural Engine, only a virtual GPU and the CPU, and the accurate recognition fails on each of them (R17). So **text recognition was never checked on GitHub with `macOS 27`**. One test there draws with
  Metal (`CanvasWindowReuseTests`) and passed, but it also passes when Metal is not used, so it proves little about a GPU. This is the strongest reason for the development Mac, which has all three.
- **Waiting [MEASURED]** (API of GitHub, 17 passed runs of pull requests since 2026-12-24): from the start of the run to the result `8` to `145 min`, median `23 min`. The local full run takes `11.3 min`. The 8 pull requests
  from 33 to 42 had 22 runs; with today's workflows that is about 10 macOS jobs for each one, the push to `main` included.
- **What GitHub found [MEASURED] [CODE]**: Of the jobs since 2026-12-21 that are still listed, 5 ran and failed: 4 did not compile on `macos-15`, which is no longer supported, and one was the unreliable test of T154. This count
  is not complete, because it does not see faults in runs that were cancelled or removed. R16 names three more from the time before: a slow file change with hidden tabs, a compile error with Swift 6.3, and
  the progress timer of a cancelled recognition, **a real fault of the app** (T122, found by TSan). The development Mac did not show the faults of order and time. The MacBook Neo, which is slower, now runs all tests before a release and takes this place (T158; since 2026-12-26 the Mac mini, R20).
- **Others [REPORTED]**: 37signals moved its checks to the computers of its developers ([2024](https://world.hey.com/dhh/we-re-moving-continuous-integration-back-to-developer-machines-3ac6c611)) and publishes a tool that
  signs off a commit with a status ([gh-signoff](https://github.com/basecamp/gh-signoff)). It is not used here, because the command of T123 can set the status itself and the project adds no foreign code.
- **Sign-off [GITHUB]**: A required check can be a check or a status. Everybody with write access can set a status, and only a GitHub App can be named as its source
  ([rules](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/available-rules-for-rulesets)). So it prevents a mistake and no fraud.
- **Clean build [MEASURED]**, development Mac, new clone of `c7962d9`, nothing built before: the three builds side by side take `61 s` (`21 s` in the record of PR ⑥, where the normal one took `2 s` from earlier results); the
  normal one alone takes `25 s`. All three pass.
- **Full run from a new copy [MEASURED]**, same Mac, 2026-12-25, new clone of `c7962d9`, the command of T123 unchanged: every part passed in `12.2 min`, 740 tests in each of the three variants, none left out, every limit met at the first attempt. So
  the way of T159 works for the present code. The unreliable test of T154 passed here too, which does not prove it reliable.
- **Why the release is built on the development Mac** (user, 2026-12-25): GitHub did not assign a Mac to many jobs (R16), and a release waits for its Mac without a known end. Not all jobs were
  affected: from 2026-12-23 to 25 `CI` passed 31 times and was cancelled 10 times (looked up on 2026-12-26). The first version of this decision kept that build on GitHub.
  **What is lost [SLSA]**: Signed provenance from a hosted build platform is what [SLSA](https://slsa.dev/spec/v1.1/levels) asks for from its second build level on. The build on GitHub did not reach that level either, because nothing signed
  its provenance, but the file came from a machine on which nobody works. Now it does not, and the release notes say so. An [immutable release](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases) has an
  attestation with the tag, the commit, and the files. It proves which file was published, not how it was built.
- **Local paths in the app [MEASURED]**, development Mac, 2026-12-25, the app in `dist/`: the path of the project with the name of the user account is in 253 places of the app and 131 of the helper, all from the linker (debug information).
  After `strip -S` on a copy none is left, all function names stay (14,333 and 4,990), the identifier of the build stays the same, the programs are `1.16 MB` and `0.41 MB` smaller, and a new signature is valid. Whether the stripped app starts was
  not tried (T165). The two published releases were looked at only for who made them: `github-actions[bot]`.
- **Self-hosted runner [GITHUB]**: Still rejected, because it should almost [never be used for public repositories](https://docs.github.com/en/actions/reference/security/secure-use). Building a foreign pull request by hand has the
  same danger, so the maintainer reads it first.
- **Why `27.3` [APPLE]**: The app opens images from strangers with `ImageIO`. Apple names 27 vulnerabilities (CVE numbers) of `ImageIO` as corrected in [27.2](https://support.apple.com/en-us/149521) and 4 in
  [27.3](https://support.apple.com/en-us/150143), counted on 2026-12-25. Both Macs run `27.3.1`, and every record since 2026-12-24 is from there. A Mac with `27.0`–`27.2` can be updated.
- **Why not `27.3.1` [APPLE]**: It corrects [two vulnerabilities](https://support.apple.com/en-us/150285), none of them in a part that reads images. A minimum that follows every small update would change about 27 files each time.
- **What an older system does [MEASURED]**, development Mac, a small program and app outside the project that need `27.9`: `open` refuses the app with error `-10825`, both when only `LSMinimumSystemVersion` and when only the program
  names the higher version. Started in a terminal, the program runs, and so do its tests. GitHub's image has `macOS 27.0.1` since October 2026 ([image](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md)), so the launch
  check would fail there **[INFERRED]**; it was not tried on GitHub.
- **Xcode [MEASURED]**: The build system refuses a minimum above the range of its Xcode ("the range of supported deployment target versions is 12.0 to 27.3.x"). The default of the image is Xcode 27.1, which should refuse `27.3`
  **[INFERRED]**. The image also has Xcode 27.3, build `27C47`, the same as the development Mac, so the jobs could have named it. Since no job is left there, only the development Mac counts. Until now the release was built with Swift 6.4 and tested with 6.4.4.
- **`Package.swift` [MEASURED]**: `.macOS("27.3")` is accepted with tools version 6.4. A temporary copy of `c7962d9` with `27.3` in `Package.swift`, both templates, and the check of the bundle built with its tests, was packaged, and passed that check. Its tests were not run.
- **Rejected**: One macOS job on `main` after each merge. It would test on `27.0.1`, which is no longer supported, and with Xcode 27.3 it would no longer show another Swift. Keeping `27.0` as the minimum: nobody tests it, and it
  lets the app run without the corrections above.
- **Target devices [APPLE]**: `macOS 27` also runs on Macs back to the [M1](https://support.apple.com/en-us/127255), so the app can be installed there. The code has no branch for a chip, for the number of cores, or for the memory **[CODE]**, and
  whether everything works there is unknown. The MacBook Air has the [M5 and 16 GB or more](https://support.apple.com/en-us/126320) and [no fan](https://www.apple.com/macbook-air/); the MacBook Neo has an [A18 Pro, 8 GB, and `60 GB/s`](https://support.apple.com/en-us/126322)
  against the `153 GB/s` of the Air. That the functions of the Air are those of the development Mac, and its limits no worse than those of the MacBook Neo, is **[INFERRED]**.
- **Reports from other Macs**: Handled when the fault also appears on a checked Mac. A report about security is judged by the code, because the target devices run the same one. Other projects also divide what they support by what they test, for example [etcd](https://etcd.io/docs/v3.8/op-guide/supported-platform/) and
  [ROS 2](https://docs.ros.org/en/jazzy/The-ROS2-Project/Platform-Support-Tiers.html); none was found that closes such reports in these words.
- **Against this way**: [Codacy](https://blog.codacy.com/pre-commit-vs-ci-quality-gates-when-fast-shipping-moves-the-checks-upstream) wants no release to depend on the computer of one developer. Here every run and every release starts from a new copy of the commit, but both
  happen on the computer of the one maintainer. That is accepted and said in the release notes. A [developer who works alone](https://codenote.net/en/posts/gh-signoff-local-ci-ai-solo-development/) describes the same way with `gh-signoff`.
- **Launch check [CODE]**: `launch-check.sh` writes `pass` when a window is on screen and does not look for a picture or at the end of the app. The app writes nothing to the log of the system today.
- **A way without a permission [MEASURED]**, development Mac, 2026-12-25, a small signed app without sandbox: a script ended it with `NSRunningApplication.terminate()`, and its `applicationWillTerminate` ran; `log show` returned its two entries. No prompt
  appeared. Not tried with this app and its sandbox, nor on the MacBook Neo. Reading the log needs an administrator ([Eclectic Light](https://eclecticlight.co/2017/04/14/sierras-log-is-now-locked-away-from-normal-users/), not Apple).
- **Side effect [CODE]**: When restoring is on, the start of the app reads the list of saved windows and empties it at once, and only a normal end writes it again. The launch check ends the app with `SIGTERM`, and the app under test has the container of the app in
  daily use. So every local full run until now could lose the saved tabs of the user on the development Mac. Whether it did is not known. `neo-check.py` does not start the app. A normal end instead would save the windows of the check (T164). From T159 on the local full run starts a copy with an identifier of its own.
- **Configuration of the lint [MEASURED]**, `swift format` 6.4.4: `dump-configuration` names 43 rules, 31 of them on. A configuration whose `rules` names only `DoNotUseSemicolons` turned off all others: 0 instead of 148 findings, without a message. The command
  ends with `0` when it has findings, and with `1` only with `--strict`, which counts the layout as well. So the step reads the output (T157).
- **Corrected on 2026-12-25**: this decision first said that the checks and the minimum belong into one pull request. They only need an order (PR ⑧, then PR ⑨).
- **When an analysis ends** (user, 2026-12-25): Only the changed parts are looked at again, and the loop ends when nothing is left that violates the constitution or blocks the implementation. Google asks reviewers to approve a change that clearly
  improves the code [even if it is not perfect](https://google.github.io/eng-practices/review/reviewer/standard.html).
- **Tests of the checks without `macOS` [MEASURED]**, development Mac, 2026-12-25: all 79 passed with only Python 3.9.6, Git, a shell, and basic text tools in `PATH`. That is no run on Linux. New tests of the signature, the lint, and the launch need tools of `macOS`, so they
  get files of their own (T146).
- **Records in a draft [GITHUB]**: Only users with push access [see drafts](https://docs.github.com/en/rest/releases/releases), and an immutable release accepts no further file after its publication. So the records of both Macs go into the draft before (T148).
- **Size of PR ⑧**: Google calls about 100 lines a reasonable size and 1,000 usually too large, and counts the number of files as well ([small changes](https://google.github.io/eng-practices/review/developer/small-cls.html)). So the release command became PR ⑩.
- **Checks on the MacBook Neo over SSH [MEASURED]**, 2026-12-25, `c7962d9` in the repository of the MacBook Neo, a user logged in, screen unlocked: A small program that was started over SSH saw the screen and put a window on it. 36 tests in 6 suites passed in
  `16 s`, among them windows, focus, layout, and the accurate text recognition. So a run over SSH reaches the window server and the recognition. The folder for downloads can be read. The log of the system can be read as well, but only as `/usr/bin/log`, because `log` alone is a command of `zsh` itself.
  A command goes on after its connection was cut, and a program that asks a question without a terminal gets an error instead of an answer. The screen goes off after 10 minutes on the power adapter and locks at once, and
  restoring windows and tabs is on there, so a launch check with the identifier of the app would empty them. Not tried: `neo-check.py` as a whole, the start of the packaged app with `open`, and a locked screen. **Decision** (user, 2026-12-25): the checks there start over SSH, and a measurement needs no branch of its own.
- **Why nothing is copied into its repository [REPORTED by the user]**: a synchronization with `rsync` on 2026-12-25 deleted files in three worktrees there. Two copies that it left were compared with the development Mac, held nothing of their own, and were removed.
- **Picture and end with the real app [MEASURED]**, development Mac, 2026-12-26, packaged app with its sandbox: the entry was readable within a second after the picture, `NSRunningApplication.terminate()` ended the app, and nothing waited for a permission. A file that is no picture gave
  no entry (T164). A disk image with the mark of a download is mounted with `quarantine`, and every copy of its app carries the mark, also with `cp -X` or `shutil.copyfile` of Python; only a file written from the content alone does not.
- **Not verified**: Whether the tests of the governance checks pass on Linux (T146), the draft made by the release command (T148), and a status as a required check in this repository (T153).

## R20. The Mac mini (M1) decides about the limits

- **Why [REPORTED by the user]**, 2026-12-26: the MacBook Neo is a laptop that is often taken along, so it may not be there when a check is due. It could not be reached for the check of PR ⑩ either (T167). The user decided that the Mac mini takes its place in the checks and becomes a target.
- **The Mac [MEASURED]**, read over SSH on 2026-12-26: `Macmini9,1`, Apple M1, 8 cores, 8 GB, `macOS 27.3.1`, Swift 6.4.4, Xcode installed. Apple names an 8-core CPU, an 8-core GPU, and a 16-core Neural Engine ([specifications](https://support.apple.com/en-us/111894)).
- **System**: Apple lists the Mac mini (M1, 2020) for `macOS 27` ([Apple](https://support.apple.com/en-us/127255)). Whether the next major still runs on it is not known. If it does not, an amendment names another Mac first (constitution, "New major").
- **Compared with the MacBook Neo**: Geekbench 6 gives the MacBook Neo about `3,490` for one core and `8,690` for all ([EveryMac](https://everymac.com/mac-benchmarks/all-macbook-neo-benchmarks.html)), and single runs of the Mac mini show about `2,380–2,420` and `8,470–8,920` ([example](https://browser.geekbench.com/v6/cpu/18708844)). So it is slower with one core, about equal with all, and has as much memory.
- **What follows [INFERRED]**: Where the time depends on one core or on memory, a limit that holds on the Mac mini should hold on the MacBook Neo too. That is not measured. The GPU and the Neural Engine were not compared, and the MacBook Neo has no fan. So a release that was not checked there says so.
- **What does not follow**: The limits held on the MacBook Neo (T119, T127), but restoring 20 tabs left little reserve there (`412 ms` of `500 ms`), and the Mac mini is slower with one core. It can miss a limit. Nothing was measured there as a record yet (T177).
- **Alternatives**: Waiting for the MacBook Neo stops releases for an unknown time. Judging the limits on the development Mac proves nothing about 8 GB of memory. Wider limits contradict Principle IV.
