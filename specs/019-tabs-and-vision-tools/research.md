# Research: `019` Independent Windows, Tabs, Always on Top & On-Device Recognition

**Date**: 2026-12-23 | **Host**: macOS 27.3 (26C62), Apple Silicon, Swift 6.4.4, Command Line Tools SDK

Evidence marks: **[MEASURED]** = run on this host, **[CODE]** = read in this repository,
**[SDK]** = Apple header documentation in the installed SDK, **[INFERRED]** = not directly
observed. Probe programs were throwaway and are not part of the repository. All measurements come
from `macOS 27.3`; `macOS 26` was verified by CI only, until the minimum became `macOS 27` (R17). The host of R1–R15 is the MacBook Neo, the development Mac until 2026-12-24 and
the daily-use Mac since then, so its numbers stay valid for the limits. R16 was measured on 2026-12-24 on `macOS 27.3.1` (26C91)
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
- **Devices**: The development Mac shows regressions. The MacBook Neo decides about time and memory limits, because the app is used most on it and it is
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

## R17. `macOS 27` as the minimum

- **Decision**: The app and its helper require `macOS 27.0`. `Package.swift` uses tools version `6.4`, because `.v27` is available only from `PackageDescription`
  6.4 on **[SDK]**, so building needs Swift 6.4 or later. Every GitHub job runs on the image `xcode-27`.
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
  space, a quotation mark, an opening bracket, `<`, `:`, or `=`, when no space follows. A small program outside the app removed the paths of 6 messages completely, left `3 / 10`, `1/2`,
  and `사진/여름 휴가/a.png` as they are, and took `6 ms` for `100 KB`. What is removed today is still removed.
- **Evidence [MEASURED]**, same Mac, 2026-12-25: In a test process SwiftUI builds its accessibility tree only after
  `NSApplication.shared.accessibilitySetValue(true, forAttribute: "AXEnhancedUserInterface")`. Without it no button of the toolbar was found, also not in a
  key window; with it all were. Apple does not document this attribute, so it may stop working. It works on the GitHub image
  as well: the tests of T137 that need the tree passed there ([run 51765954241](https://github.com/Ezenitac-AiService/ImageViewer/actions/runs/51765954241), commit `7958f4f`).
- **Decision**: Tests of labels and of what is reachable use this attribute, only in the test target, and set it back afterwards, because it counts for the whole
  process. They first require that a known button is found, so that an empty tree fails and does not pass. They are the same tests on GitHub,
  because the constitution lets only tests of the real text recognition be left out there. GitHub builds the tree (above). If a later `macOS` does not,
  these tests are replaced everywhere, not only there, by checks of the source as in `LocalizationParityTests`, what is reachable is checked in the packaged app, and the
  reason is recorded here.
- **Not verified**: No announcement was ever heard with VoiceOver (M1).
