# Changelog

**Language / 언어**: [한국어](CHANGELOG.md) | **[English](CHANGELOG.en.md)**

All notable changes to this project are documented in this file.

## [Unreleased]

### Added
- **WebM Hardware-Accelerated Playback (`022`)**:
  - **Isolated parsing & hardware decoding (`US1`, `US2`)**: Runs EBML/WebM parsing and cluster demuxing inside `DecoderService.xpc` (`inspectWebM`, compact-binary `readWebMClusterPackets`) with zero external dependencies and zero `DecoderService.entitlements` changes. Decodes **VP9 (M1+)** and **AV1 (M3+/M5)** exclusively via hardware `VideoToolbox` (`RequireHardwareAcceleratedVideoDecoder: true`, `0` software fallbacks, `0` retries).
  - **Security & hard caps (`US2`)**: Fails closed on scriptable prefixes (`SVG`/`XML`/`HTML`/`PDF`/`PS`/`MVG`), `matroska` DocType, `ContentEncodings`, and symlinks; enforces `4 GB` file, `8 B` VINT, depth `8`, `32 MB` cluster, `16 MB` frame, `7680×4320`, `1,000,000` elements/call, `65,536` `CuePoint`s, and `15 s` XPC timeout.
  - **Alpha compositing, overlay transport & shortcuts (`US1`)**: Supports `AlphaMode = 1` (`BlockAdditions`) via dual hardware sessions and Metal compositing, honors `DisplayWidth`/`DisplayHeight`, keeps the hover/focus transport bar mounted with `opacity` during active playback for `Tab` focusability, handles missing `Cues`/`Duration` and `hasAudioTrack` muted indicators, and gates `Shift+Left`/`Shift+Right` (±5 s directional seek) through `ShortcutGate` while suppressing canvas `Left`/`Right` when the scrubber is focused.
  - **Unsupported-codec fallback & live HDR/SDR for existing videos (`US3`)**: Fails closed with localized `ko`/`en` notices and VoiceOver announcements for AV1 on M1/M2, VP8, and unknown codecs. Updates `VideoCanvasView` to dynamically clamp HDR/SDR range via `hdrDisplayEnabled` and `DisplayCapabilityMonitor` without recreating `AVPlayerItem` (`FR-011`).
  - **Registration, thumbnails, duration & archive exclusion (`US4`)**: Declares `org.webmproject.webm` (`LSHandlerRank = Alternate`), adds `"webm"` to `DirectoryEnumerator.videoExtensions`, extracts bounded first-keyframe SDR P3 thumbnails (guarding `scheduleIdlePrefetch` from `.video`) and `MM:SS` durations, and keeps `.webm` excluded from `.zip`/`.cbz` archives.
- **Wide Color Gamut & HDR Pipeline Advancement (`029`)**:
  - **Eliminate wide-gamut SDR washout & preserve unnamed custom ICC (`US1`)**: Standardized `.rgba16Half` full-frame surfaces on canonical `CGColorSpace.extendedLinearDisplayP3` (`iccProfileData = nil`) and gated EDR strictly on `dynamicRange.isHDR`. Updated `ImageIODecoder.ensureColorManaged` to preserve valid unnamed custom ICC profiles and `applyOrientation` to preserve 16-bit float and non-RGB precision.
  - **Gain-map & linear HDR decoding with SDR tone-mapping (`US2`)**: Added `decodeToHDR: Bool` to XPC `decodeFrame`/`decodeArchiveEntry` so gain-map HDR (`ISOGainMap`/`HDRGainMap`) re-decodes to its embedded SDR base rendition in SDR mode, while linear/PQ/HLG HDR applies a GPU SDR shoulder tone-mapping pass (`sdrToneMapFragment`, Display P3 luminance weights with `NaN`/`+Inf` guards).
  - **Live multi-display adaptation, SDR P3 thumbnails/clipboard & `512 MB` fallback (`US3`)**: Added reusable `DisplayCapabilityMonitor` for instant single-image and two-page spread updates across displays; kept thumbnails and hidden-tab previews in wide-gamut SDR (`Display P3`/`sRGB`); routed gain-map HDR clipboard copies through XPC `decodeToHDR: false` with linear HDR tone-mapping and `CGImageDestination` PNG ICC preservation; enforced stride-aware `.rgba16Half` → `.bgra8` (`Display P3`) → `pixelLimitExceeded` fallback.
  - **Color profile, bit depth & dynamic-range info UI (`US4`)**: Added a compact single-line summary to `InfoHUDView` (`⌘I`) and dedicated per-field rows (including `sRGB (Fallback)`) to `SelectionInfoPopover` with `ko`/`en` parity and VoiceOver labels.

### Fixed
- **Two-page view mouse wheel navigation & zoom (`028` US1, `H5`)**: Added a window-scoped local scroll monitor in `ScrollCaptureNSView` so wheel navigation, zoom, `Option` inversion, LTR/RTL reading direction, and horizontal scrolling work in two-page mode just like single-page mode.
- **Standalone page indicator in active two-page layout (`028` US1, `020` FR-014)**: Display the page indicator (`1 / 7`) and matching VoiceOver label for standalone pages (cover, wide, animated, video, or unpaired final page) while two-page layout is active. Hide it when `Auto When Wide` narrows to single-page layout.
- **English Settings `Filename Sort Order` picker width (`028` US1)**: Widened the `Filename Sort Order` picker (`180 pt` → `240 pt`) so English option values such as `Windows-Compatible (Default)` display completely without truncation at the default Settings window width. (Verified the adjacent language picker fits within `180 pt` in both Korean and English.)

### Changed
- **Reconcile `024` & `025` milestones (`028` US3)**: Updated `docs/ROADMAP.md` and `docs/ROADMAP.en.md` against the `Macmini9,1` (`f13bd89`) measurement record and `027` verification results to separate satisfied items, externally gated items, and remaining open work.
- **Per-volume locking & `30 s` bounded file commands (`028` US2)**: Routed all user file commands (Rename, Move, Copy, Move to Trash, Finder tags, New Folder from Selection, Undo) off the main actor through a bounded worker pool (`FileCommandExecutor`: `8` standing per volume, `16` global) and per-volume `(mountPath, fsID)` locking. Silent volumes show a waiting notice with VoiceOver announcement after `1 s`, stop waiting at `30 s`, and clear that tab's Undo (`⌘Z`) slot when the final file state cannot be verified. Pressing `⌘Q` or `⌘W` waits up to `2 s` before offering **Keep Waiting** (default) or **Quit Anyway** / **Close Anyway**. (An OS kernel call already in flight may still delay relaunch until the volume answers.)

## [2.0.0-alpha.4] - 2026-12-29 (color profile residual risk, manual check results)

Modification notice under GPLv3 §5(a): modified by `Ezenitac-AiService` up to 2026-12-29 under Constitution `v8.1.0`.

### Changed
- **Document color profile residual risk (`027` `T048`)**: Updated [SECURITY.md](SECURITY.md) and [SECURITY.en.md](SECURITY.en.md) to document the accepted residual risk of passing embedded ICC profiles (capped at `1 MB`) from `DecoderService.xpc` to the main app (`DisplayP3` 8-bit gamut clipping vs `ExtendedLinearP3` 16-bit M1 `150 MP` latency). No app code changed.

### Known limits
- The `30 s` time limit does not yet apply to file commands (Rename, Move, Trash, tags, New Folder).
- If you quit while reading a video, thumbnail, or length with `AVFoundation` on a silent volume, while a file command is active, or while an external item is chosen on that volume, the app may not start again immediately until the volume answers.
- Mouse wheel scrolling (up/down) does not turn pages while two pages are shown (`H5`, deferred to a future milestone).
- The page indicator (`1 / 7`) is missing when a single page stands alone in two-page mode (`020` FR-014, deferred to a future milestone).
- In English Settings, the value of `Filename Sort Order` is truncated (`Windows-Compatible…`, deferred to a future milestone).

### Not checked by a person
- `H2`: VoiceOver announces the hint at the first and last picture
- `H4`: Time to open a folder on a real network volume (margin against the `30 s` limit)
- `H9` (VoiceOver): VoiceOver reading the page indicator
- `H10`: VoiceOver in an archive containing animated images
- `H11`: First launch on a clean Mac (or Mac mini) after downloading with a browser
- `H12`: Whether tab commands and fullscreen stay present across `20` openings of the View menu on the Mac mini

## [2.0.0-alpha.3] - 2026-12-29 (non-blocking reads on silent volumes, release and check tools)

Modification notice under GPLv3 §5(a): modified by `Ezenitac-AiService` up to 2026-12-29 under Constitution `v8.1.0`.

### Added
- **Read-only isolated process (`FileReaderService.xpc`, `027`)**: Folder listings and file reads now run in a separate read-only sandboxed process (`FileReaderService.xpc`, `app-sandbox` only), so the main app, other windows, and local folders keep responding when an external disk or network volume stops answering.

### Fixed
- **Wait limit on silent volumes (`027` US1)**: Reading a folder on a volume that stops answering waits up to `30 s`, then stops and shows an error. The previous content, other windows, and local folders keep working, and a notice with Cancel appears after `1 s`. If `FileReaderService.xpc` ends unexpectedly, the app recovers immediately and keeps opening local folders.
- **Keep tag name when adding release records (`027` US2)**: `packaging/verify/release-build.py --add-records` now sends `tag_name` with the release body and verifies the pre-release mark, so records can be added to a draft release without manual repair.
- **Keep display awake during checks (`027` US2)**: `packaging/verify/local-check.py` and `packaging/verify/limits-check.py` now manage `caffeinate -dimsu -w` in a session of their own and clean it up on exit (skipped for `--documents` and `memory`).

### Known limits
- The `30 s` time limit does not yet apply to file commands (Rename, Move, Trash, tags, New Folder).
- If you quit while reading a video, thumbnail, or length with `AVFoundation` on a silent volume, while a file command is active, or while an external item is chosen on that volume, the app may not start again immediately until the volume answers.

### Not checked by a person
- `H2`: VoiceOver announces the hint at the first and last picture
- `H3`: Pointer hides in fullscreen
- `H4`: Time to open a folder on a real network volume (margin against the `30 s` limit)
- `H5`–`H8`: Interactive GUI checks in the packaged app for the four two-page arrangements, Auto When Wide, solo wide/GIF pairing, and per-tab spread settings
- `H9`: Visual truncation check for two-page texts and VoiceOver reading the page indicator
- `H10`: VoiceOver in an archive containing animated images
- `H11`: First launch on a clean Mac (or Mac mini) after downloading with a browser
- `H12`: Whether tab commands and fullscreen stay present across `20` openings of the View menu on the Mac mini

## [2.0.0-alpha.2] - 2026-12-28 (two-page view, `macOS 27.3` or later, and stability fixes)

Modification notice under GPLv3 §5(a): modified by `Ezenitac-AiService` up to 2026-12-28 under Constitution `v6.1.0`–`v8.0.0`.

### Added
- **Two-page spread view (`020`)**: Supports Single Page, Two-Page Spread, and Auto When Wide modes. Offers all 4 combinations of Left-to-Right (LTR) / Right-to-Left (RTL) reading direction and Odd+Even (`1–2`, `3–4`) / Even+Odd (Cover `1`, `2–3`) pairing, with `⌥⌘P` to shift page pairing by one. Wide landscape images, animated images, and videos are shown solo, and spread state is kept independently per tab.

### Changed
- **Moving with `↑`/`↓` and a horizontal wheel**: On an image that is not zoomed in, `↑`/`↓` go to the previous/next item. On a zoomed image they move the image up and down as before. When the wheel changes images, a horizontal mouse wheel does so too. Right-to-left reading also turns the direction of `←`/`→`, edge clicks, and the horizontal wheel around.
- **Needs `macOS 27.3` or later**: `macOS 27.0`–`27.2` are no longer supported, because the app opens images from strangers and Apple corrected vulnerabilities in reading images in 27.2 and 27.3. An update of `macOS` is recommended; without it you can keep `2.0.0-alpha.1`.
- **Named target Macs**: The app is made for the MacBook Pro 14-inch (M5), the MacBook Air (M5), the MacBook Neo, and the Mac mini (M1), and is checked on the MacBook Pro and the Mac mini. The MacBook Neo is checked only when it is available. It is not checked on a MacBook Air or any other Mac with Apple Silicon.
- **One line in the system log**: After the first picture of something opened from Finder or another app, the app writes "first picture drawn" once into the log of macOS, for the automated check before a release. It holds no file name or path and is sent nowhere.
- **Order of restoring windows and tabs**: The first image of the front window comes first (after `1 s` at the latest), and the other windows and tabs are made after it. With many tabs the first image appears sooner.
- **Symbolic links rejected**: Images and archives opened through symbolic links are now rejected for security reasons (`OrdinaryFile.open`, `O_NOFOLLOW`, `T151`), matching the existing behavior for videos. For an archive the message says that it is corrupted or not supported, so open the original file itself.

### Fixed
- While the question before an address opens, Rename, New Folder, a Trash confirmation, or the archive password was shown, commands such as `⌘G`, Slideshow, Sidebar, Filter, zoom, and rotation still ran, and some of them closed the question. They are now off until the prompt is closed.
- While one of these prompts was open, VoiceOver could press the toolbar and the QR code marks behind it, and the fields of Rename and of the archive password had no name for VoiceOver.
- `Esc` did not close the question before an address opens and the Trash confirmation of one image when they had lost the keyboard focus.
- "Opened" was also shown and announced when moving on to the next folder or archive was cancelled or failed. It now appears only when the folder or archive is shown.
- When a file command was refused while the list of a returned tab was being updated, the message said that another window was changing files. It now gives the real reason.
- Something that had started before one of these prompts opened went on behind it. When a move to the next folder or the opening of an archive ended late, it closed the Rename prompt, and with the confirmation of the Trash turned off, the next keys could put a file into the Trash that nobody chose. When a prompt opens, a waiting move or opening is now given up and a message says so, a slideshow stops, and no video starts behind it. The password prompt that comes back by itself after a wrong password cancels nothing and waits until the opening has ended.
- Moving or trashing a file while the next folder was looked for could not be undone with `⌘Z` afterwards, and an archive opened meanwhile lost to the next folder.
- The question before an address opens stayed when another folder or archive could not be opened.
- Messages went away for reasons that had nothing to do with them. When a picture that was still loading appeared or the slideshow went on, the message of a failed file action was lost, so you could miss that a copy had left files behind. A message now stays until you open another picture, use another command, or press its close button.
- The error of a damaged picture that was deleted in another tab stayed over the next picture.
- In fullscreen no message could be seen while the toolbar was hidden. The text is also easier to read, a button closes the message, and VoiceOver reads it.
- In fullscreen the toolbar disappeared when the pointer went up to the menu bar. It now moves down with the menu bar and the title bar of the window, stays visible, and can be used. It lies over the picture, which no longer gets smaller each time the toolbar comes.
- The app could hang when a keyboard shortcut was pressed and had to be forced to quit. `2.0.0-alpha.1` has this fault too.
- A tab that waits for its location did not say what it waits for. It now names the location on screen and for VoiceOver.
- Paths with Korean letters or spaces could appear whole in a message, and a file name with characters that turn the order of the text around looked like another name.
- A damaged list of saved windows and tabs could end the app at every start or hold it for a long time.
- After something that is no ordinary file (a named pipe) was opened, its tab showed no other picture either. A message now says that the format is not supported.
- Quitting could hang while a tab was on a network volume that did not answer. It now waits at most `2 s`.
- Reading a QR code or text while moving to the next picture of an archive could show the result of the next picture over the one before. While two pages are shown side by side, recognition is not offered.
- An address of a QR code whose site is written as a number that hides the real target, such as `http://127.1/`, was also offered for opening. It can now only be copied.
- When Trash, Move, or Rename failed while a picture was still loading, the picture before it stayed on screen, and an animated picture stopped moving.
- Animated images (GIF, WebP, and others) inside a `.zip` or `.cbz` showed only their first frame for a moment and then disappeared with an error (`021`). They now keep playing, also in an encrypted archive, and text recognition and QR code reading use the frame that is shown.
- When a later frame of an animated image was damaged, the whole picture disappeared (`021`). The last frame that could be read now stays, playback stops, and a message gives the error.
- The start of a WebP file is checked more strictly (`021`). A file that has only the WebP label and no image data is refused before it is decoded.
- The length of a video was read from any file with the extension of a video, without a look at its content. The format is now checked first, as for playing and thumbnails, and a format that would not play, or a symbolic link, shows no length.
- When Rename or the Trash confirmation was cancelled while a video was shown, the video disappeared and did not return until another item or tab was chosen.
- The thumbnail of an image that could not be moved to the Trash stayed on its loading sign until another image was chosen.
- The thumbnails in the strip kept their failure sign after the password of an archive had been entered.
- In the question before an address opens, VoiceOver did not say which button `Tab` had moved to. Without a look at the screen you could open the address without knowing it.

### Known limits
- When an external disk or a network volume stops answering while the list of a folder is read, the whole app stops until it answers again. It is to be corrected after this release, and `2.0.0-alpha.1` has it too.

## [2.0.0-alpha.1] - 2026-12-25 (Apple Silicon macOS-native Swift 6 cutover & features `008`–`019`)

Modification notice under GPLv3 §5(a): modified by `Ezenitac-AiService` up to 2026-12-25 under Constitution `v4.1.0`–`v6.1.0`.

### Added
- **Isolated XPC decoder (`009`)**: Standalone minimal-sandbox `DecoderService.xpc` (`app-sandbox` only) with zero-CPU-copy `IOSurface` handoff, kernel-property cross-check, `15s` timeout, and `0` same-file retries.
- **Core viewer UX & thumbnail strip (`008`, `010`)**: `MetalImageRenderer` (linear-light mipmaps), zoom/pan, slideshow transitions, EXIF rotation, Info HUD (`⌘I`), sidebar (`⌘L`), immersive fullscreen (`⌃⌘F`), and persistent `84 pt` bottom thumbnail strip (`alwaysShow` default, `⌥⌘T`).
- **Reversible Trash deletion (`011`)**: `Delete`/`⌘⌫` in-window confirmation (`←`/`→`) and `⌘Z` restore.
- **Read-only archive viewer (`012`)**: Random-access `.zip`/`.cbz` streaming (`64 KB` raw DEFLATE, `CWE-409` defense), `ZipCrypto` + WinZip `AES` `AE-2`, `CP949`/`CP932` fallback, and 5-rule natural sort.
- **Grid/Waterfall browser & folder navigation (`013`)**: `⌘G` browser toggle (Grid / multi-column `LazyVStack` Waterfall), sibling folder jump (`⌥←`/`⌥→` and mouse side buttons), and optional recursive subfolder mode (off by default).
- **HDR/EDR & extended formats (`014`)**: `JXL`, `EXR`, `PSD`, `DDS`, `HDR/Radiance` support and Metal HDR/EDR toggle (default ON).
- **Finder integration & color tags (`015`, Constitution `v4.4.0`)**: Reveal in Finder, Copy File/Image (PNG), extension-preserving Rename (2-step APFS case-only rollback), atomic same-volume Move/Copy, unified single-slot `⌘Z` Undo, and 7-color Finder tags (custom preserved, OR filter).
- **Native video media (`016`)**: Async `.mp4`/`.mov`/`.m4v` thumbnails (`image(at:)`) and inline playback (muted autoplay + loop default), context-sensitive `Space` (play/pause vs slideshow), and `⌘O` archive routing fix.
- **Gestures, view locks & multi-select (`018`)**: Hold-to-zoom (`100%` / fit), rotation and zoom locks (`⌥⌘R`/`⌥⌘Z`), optional right-drag gestures and `W`/`S`, wheel mode, sensitivity, edge-click, and tooltip settings, browser multi-select with batch Trash, Move, Copy, and tags (one `⌘Z` restores all), New Folder from Selection, and a Show Info popover. Batches show progress and Cancel after `1 s` and roll back fully on cancel or failure. Batches include folders and archives, and Show Info lists camera EXIF fields (model, lens, exposure, aperture, ISO), also for images inside an archive. The menu-bar file commands (Trash, Reveal, Copy File, Rename, Move, Copy, Tags) act on the browser selection. Right-drag gestures also work on videos.
- **Independent windows (`019`)**: Every window keeps its own folder, zoom, rotation, locks, sort, layout, card size, filter, selection, and history. Opening a folder or file from Finder opens a new window and leaves the open ones alone. Several items at once each get a window (up to `10`), and a notice gives the number not opened. A file change made in one window appears at once in other windows on the same folder. While one window changes files, the file commands of the others are off and say why, and `⌘Z` undoes only the last operation of the front window. When the folder on screen was moved or put in the Trash from another window, the window says so and offers the parent folder.
- **Tabs (`019`)**: Folders, archives, and images open as tabs of one window. The card menu, a wheel click, `⌥⌘`-click, and the sidebar and favorites menus open tabs behind the current one (up to `10` at once), and `⌘T` opens the same place in a new tab. `⌘⇧T` reopens closed tabs with their item and view mode, newest first, up to `10`. Hidden tabs pause videos and slideshows and release large images from memory. A setting chooses whether items from Finder open in a new window or a new tab.
- **Restore windows and tabs (`019`)**: When turned on in Settings (off by default), the windows and tabs of a normal quit open again at the next start. Up to `40` tabs are saved, and a notice gives the number not restored. Nothing is restored after a crash.
- **Always on Top (`019`)**: Turned on per window in the View menu. It applies to every tab of the window and is off at each start.
- **Recognize Text (`019`)**: `⇧⌘E` or the context menu of the image reads the Korean and English text of the image on screen. The text is marked on the image; select it by dragging or with `⌘A`, and copy it with `⌘C`. Images inside archives work as well. Everything happens on the Mac and nothing is sent anywhere. The first recognition after installing takes a while, because macOS prepares it; `Esc` cancels.
- **Read QR Code (`019`)**: `⇧⌘K` finds every QR code in the image, shows its complete content, and copies it. Only `http` and `https` addresses can be opened, in the default browser, after a question that shows the complete address and the site name. For a code whose content is not text, a notice says so. Nothing is opened or copied by itself.
- **App icon & repository visual assets**: Transparent `ImageViewer.png` (`1024×1024` RGBA), `packaging/macos/AppIcon.icns` (wired into `Info.plist.in` and `package-macos.sh`), `docs/assets/github-banner.png`, and `docs/assets/web-hero.png`.

### Fixed
- Photos taken upright (EXIF orientation `6` and `8`) were shown upside down, and photos with orientation `7` as an empty picture.
- In the light appearance, the message shown without an image was black on black and could not be seen.
- Rotation (`⌘R`/`⇧⌘R` and the rotation lock) did not appear on screen for images from the isolated decoder. It now runs on the GPU.
- `A`/`D`/`W`/`S`/`F` and the browser `⌘A` did not work while a Korean input source was active.
- Some thumbnails kept the failure icon (⚠︎) or the previous folder's picture after a folder change or Undo.
- With subfolders included, files with equal names showed each other's thumbnail.
- The app crashed when many items disappeared from the thumbnail browser at once.
- The app froze while undoing or tagging many items. It now shows progress after `1 s` and blocks other file actions until it is done.
- Some file commands still ran while a confirmation or prompt was open.
- Confirming a Trash question or a New Folder prompt after opening another folder moved the files of that folder with the same names. Opening something else now closes the prompt.
- The New Folder and Rename prompts opened from a context menu sometimes ignored typing.
- After opening a single video, `⌘Z` put an image of the earlier folder into the video's list.
- Turning subfolders on or off went back to the first image and dropped the selection and `⌘Z`. The current item, the selection, and `⌘Z` now stay.
- When a move or New Folder failed and some files could not be put back, `⌘Z` or the selection could later apply to another file that got the same name.
- A file that was trashed or moved stayed selected, so another file that later got its name could be moved to the Trash.
- After New Folder from Selection the new folder was not highlighted, and file commands stayed off until another card was chosen.
- A file operation started, or a folder opened, while an archive was being opened got mixed up with the archive. The last opening now wins, and after `1 s` a notice with Cancel is shown.
- When a folder or an archive could not be opened, the window lost the access to its present folder, the archive password, and `⌘Z`.
- With subfolders included, files moved or copied into a subfolder did not appear in the list, and after `⌘Z` files that no longer exist stayed in it.
- Tags, size, and dates of another file, or of a file with the same name in another folder, were shown. The tag filter now also finds tags that were given in Finder before.
- The order by capture date was never finished when a folder was trashed while the dates were being read.
- Turning a filter on for the first time in a folder with many files stopped the app for a moment.
- A folder copy that failed midway left a partial folder behind. The partial copy now goes to the Trash.
- `⌘F` did not focus the filter field, and `⌘Z` did nothing in text fields.
- Quitting during a batch (`⌘Q` or closing the last window) left some files moved. Trash, Move, Copy, and New Folder now roll back fully, and Undo and tagging finish, before the app quits. If a rollback fails, the app stays open and says so. The window that runs an operation closes after the operation has ended safely.
- Rolling back a batch showed no progress, and the rollback-failure message showed untranslated error names and left out the file name.
- The app paused while copying many files with Copy File. Copying again before it ends leaves only the newest copy on the clipboard.
- With two or more windows open, `⌘F` could focus the filter field of another window.
- A change of the recursive-subfolders setting during a file operation did not reach the list. It now applies when the operation ends.
- The sidebar (`⌘L`) closed every time another folder or archive was opened.
- Choosing a folder by name in the sidebar did not show its subfolders, and expanding a subfolder folded the whole tree.
- The folder tree in the sidebar did not change when a folder or archive was created, moved, sent to the Trash, or restored.
- The window body stayed blank when a folder or file was opened while the app was not running.
- Renaming a video turned it into an image entry.
- The view stayed without the video when moving it to the Trash was cancelled or refused.
- Wheel zoom from Actual Size (`⌘1`) made the image jump, and the zoom lock did not remember Actual Size or fit.
- The language setting changed only error messages. Menus, tooltips, prompts, Settings, sizes and dates, and messages already on screen now follow it in every window at once, without a restart. What macOS itself shows keeps the system language: the Open panel, the Services submenu, and the window tiling, Writing Tools, AutoFill, dictation, and emoji items. Finder tag names saved to files also keep the system language.
- The menu bar had two View menus. They are now one.
- The lower part of the Settings window, with the language setting, could not be reached on small screens. The window now fits the screen height and scrolls.
- The Info HUD (`⌘I`) covered the lock indicator.
- A Trash confirmation went ahead even when its files had changed while it was open. It now asks again with the items that are left.
- The pictures on a folder card came in a different order each time, and did not change when an image was moved into that folder or back.
- A video that got the name of a trashed one showed the duration of the trashed one, and video cards kept showing `--:--` after a folder was moved or trashed.
- Reopening a folder, archive, or file without read permission with `⌘⇧T`, or restoring it at the start, left an empty tab. Now no tab is made, and a message gives the reason or the tab is counted as not restored. A location that cannot be found, one that cannot be opened, and one that is not reachable right now have different messages.
- A tab on a network volume that does not answer could hold up the start of the app. Now the other tabs open first, and that tab stays and opens when an answer comes or when it is shown again. The start connects no volumes.
- The message of an archive that could not be opened stayed on screen after opening a folder without images.

### Changed
- **Sort, layout, card size, and view locks (`019`)**: These now apply only to the window they are changed in, and the last choice is the starting value of a new window. Changes in the Settings window, and the thumbnail strip, HDR, and filename sort order, apply to every window.
- **Native macOS Swift 6 cutover**: Archived the prior Rust workspace under immutable tag `legacy-rust-v1.1.0-alpha.2`, removed it from `main`, and cut over to a zero-external-dependency `SwiftPM` architecture (`ImageViewerCore` + `ImageViewerMacApp` + `ImageViewerDecoderService`).
- **Target platform retirement**: Removed `Linux Ubuntu Desktop`, `Android`, and Intel `x86_64` `macOS` from `main` to focus on **Apple Silicon `arm64` `macOS 27+`** (`iOS` remains unsupported).
- **Version of the app**: The bundle uses only numbers, as Apple requires (`2.0.0`, build `2.0.101`). The About window shows the name of the release, such as `2.0.0-alpha.1`.
- **Minimum OS `macOS 27` (`018`, `019`, Constitution `v6.0.0`)**: Dropped `macOS 26 Tahoe` and `macOS 15 Sequoia`. Raised `LSMinimumSystemVersion` and `Package.swift` to `27.0`, and moved CI and release workflows to the `xcode-27` runner only, which runs on `macOS 27`. Building it yourself needs Swift 6.4 or later. The release bundle version now comes from the tag.
- **Security hardening (`v4.4.0`)**: Enforced least-privilege App Sandbox (`user-selected.read-write` restricted to explicit user-initiated Trash movement, Rename/Move/Copy, and Finder color tag writes; `DecoderService.xpc` remains strictly zero-write; `bookmarks.app-scope`; no network entitlement) + Hardened Runtime, one-shot concrete leaf-UTI `CGImageSourceSetAllowableTypes`, `kCGImageSourceShouldCache: false`, and atomic bounded `64 KB` JSON settings in `Application Support`.

## [1.1.0-alpha.2] - Unreleased (launch reliability refactor & platform tier realignment)

Fixes `v1.1.0-alpha.1` being unusable on macOS and realigns platform support tiers under Constitution `v3.0.0`. Modification notice under GPLv3 §5(a): modified by `Ezenitac-AiService` on 2026-11-16–17 and 2026-11-24.

### Fixed
- **macOS**: the window did not respond to input and the downloaded app appeared "damaged". The hand-written window and rendering code was replaced with `eframe`, and the whole bundle is ad-hoc signed and shipped as a universal Apple Silicon and Intel file.
- Startup failures exited silently. The app now shows a window explaining the cause and writes a diagnostic record.
- A race in which concurrent settings saves from several instances could fail.
- A folder change jumped back to the first image that was opened.

### Changed
- **Platform Tier Realignment (2026-11-24, Constitution v3.0.0)**:
  - **Top Priority (build-result and launch verified)**: `macOS` (`aarch64` & `x86_64`) is the active verified target; `iOS` (`arm64`) follows in feature `007` (planned).
  - **Lower Priority (build-only, unverified)**: `Linux` (`x86_64`) retains CI compilation/unit checks and ships a build-only tarball with zero runtime/launch verification (`Android` planned build-only follows in `007`).
  - **Excluded**: removed `Windows` targets, packaging, launch checks, and Windows-only dependencies (`windows`, `winreg`, `winresource`) from active builds (pre-cutover Windows C#/.NET `v1.0.6` remains archived at `legacy-v1.0.6`).
- This version ships verified capabilities only ([capability register](docs/CAPABILITIES.en.md)). Update checks, extended formats, OS codecs, shell registration, and the thumbnail strip are excluded, and the app makes no network connections.
- File formats are identified from content rather than extension, and files over 512 MB are refused before they are read.
- The first launch follows the OS language (Korean or English); the language can be changed in Settings.
- macOS Finder "Open With" is supported.
- Diagnostic record timestamps are UTC.

### Security
- Upgraded to `zip` 9 (4 advisories), `lru` 0.19 (2 unsoundness advisories), and `notify` 8 (removes an unmaintained dependency).
- Releases are started and checked on top-priority targets (`macOS`), and no draft is created if `cargo deny` detects any known vulnerability.

## [1.1.0-alpha.1] - 2026-11-16 (Independent Cross-Platform Rust Fork — Alpha Pre-release)

### Changed
- **Independent Fork Separation**: Separated `Ezenitac-AiService/ImageViewer` as an independent cross-platform fork derived from [edith2580/ImageViewer](https://github.com/edith2580/ImageViewer) (`v1.0.6`).
- **Cross-Platform Rust Rewrite**: Replaced the Windows-only C#/.NET codebase with a 4-crate Rust workspace (`iv-core`, `iv-media`, `iv-platform`, `iv-app`) targeting Windows, macOS, and Linux.
- **License Harmonization**: Standardized Cargo workspace metadata to `GPL-3.0-only` matching the root `LICENSE` (GNU GPLv3), added `NOTICE` (`NOTICE.en.md`), `THIRD_PARTY_NOTICES.md` (`THIRD_PARTY_NOTICES.en.md`), and `deny.toml` (`cargo-deny` license gate).
- **Update & Identity Isolation**: Isolated auto-update feeds to `Ezenitac-AiService/ImageViewer` with OS-matching release asset selection and updated macOS bundle identifier to `com.ezenitac.imageviewer` while preserving the `ImageViewer` config folder name for `settings.json` continuity.
- **Legacy Archival**: Preserved the pre-cutover Windows C#/.NET `v1.0.6` baseline under immutable git tag `legacy-v1.0.6`.

## [1.0.6] - Upstream Legacy Baseline

- Original Windows C#/.NET release by `edith2580` (`edith2580/ImageViewer`), archived at git tag `legacy-v1.0.6`.
