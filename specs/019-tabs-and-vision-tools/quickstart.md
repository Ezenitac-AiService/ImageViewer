# Quickstart: Verifying `019`

Contracts: [contracts/session-recognition-contracts.md](./contracts/session-recognition-contracts.md).
Data: [data-model.md](./data-model.md).

## Prerequisites

- Apple Silicon Mac with `macOS 27` or later and full Xcode (Swift 6.4 or later). The full run happens on the development Mac.
- For time and memory limits also the daily-use Mac, the MacBook Neo (section "Daily-use Mac"). The Swift toolchain of the Command Line Tools is enough there.
- Use disposable copies of files only. The app checks move files to the Trash.

## Automated checks (every pull request)

One command does everything below, in about 9 minutes, and prints the record for the pull request. It needs a tree without uncommitted changes:

```bash
python3 packaging/verify/local-check.py
```

It works in this order. The separation matters: recognition can fail when several new builds prepare it at the same time (R16), and timing tests need a quiet Mac.

| Part | How |
|------|-----|
| 1. Build: normal, TSan, ASan | side by side, each with its own scratch path |
| 2. `ImageRecognizerTests` and `AccurateImageRecognizerTests` in all three variants | one after another. GitHub leaves out the second one (R17), so only this run proves it |
| 3. Timing suites (`*PerfTests`, every test with a limit) in all three variants | one after another, nothing else running |
| 4. All other tests in all three variants | side by side |
| 5. Governance tests and checks, packaging, bundle and launch check | one after another |

The logs and the record are in `.build/local-check`. The command never repeats a failed test. Without it, or to look at a single variant, the same tests run one after another:

```bash
swift test --no-parallel -Xswiftc -swift-version -Xswiftc 6
swift test --no-parallel --scratch-path .build-tsan -Xswiftc -swift-version -Xswiftc 6 --sanitize=thread
swift test --no-parallel --scratch-path .build-asan -Xswiftc -swift-version -Xswiftc 6 --sanitize=address
python3 -m unittest discover -s packaging/verify -p 'test_*.py'
python3 packaging/verify/verify-repo-governance.py
bash packaging/macos/package-macos.sh
```

Expected: all pass, every test ran once in every variant, no skipped test, and unchanged entitlements for the app and the helper.

## Fixtures

- Folders `A` and `B` with 12 images each, equal file names, different pictures. `A` also has a subfolder with two images.
- Folder `Many` with 6,000 small files.
- A folder with 400 subfolders (step 26 of PR ①).
- One `.zip` with images and one encrypted `.zip`.
- `clip.mp4`, a short playable video with sound, and `long.mp4`, a playable video at least `2 s` longer.
- `text-ko-en.png` (Korean and English), `blank.png`.
- `qr-web.png`, `qr-text.png`, `qr-unsafe.png` (`javascript:`), `qr-four.png`, `qr-small.png`, `qr-bytes.png` (the bytes `FF FE 80 00 9C 41`), `animated.gif`.
- A folder `Locked` with two images (`chmod 000` in the steps, `chmod 700` afterwards), an empty folder, and a `.zip` without images.
- A large `.zip` that takes more than `1 s` to open, and a small `.zip` with images to damage, both in one folder with other folders (PR ⑥).
- An image whose name turns the order of the text around: `cp a.png "$(printf 'x\xe2\x80\xaegnp.png')"` in `zsh` (PR ⑦).

## Daily-use Mac (time and memory limits)

On the MacBook Neo, with the same commit as the full run, other apps closed, and the power adapter connected:

```bash
python3 packaging/verify/neo-check.py
```

It runs the recognition tests and the timing tests alone, then all other tests, and packages the app. The record is in `measurements/`, one file for each run, also for a
failed one. Its second part is filled in by hand; `python3 packaging/verify/neo-check.py memory` shows the memory of the app and the helper.

Then in the packaged app: PR ② step 9 (memory, SC-003), PR ③ step 1 (first recognition), and the highest memory of the helper while it reads a 12 MP page
(`footprint` on its process, R12). Record the Mac (MacBook Neo, 8 GB), its
`macOS`, Swift, the commit, every `PERF` value with its limit and attempt, and the memory. Expected: every original limit is met, without a wider limit. Look at the
delay of restoring 20 tabs in particular (SC-004a, limit `500 ms`), because it has little reserve.

## PR ① Independent windows (packaged app)

| # | Do | Expect |
|---|----|--------|
| 1 | With the app closed, `open -a <app> A` | One window with `A`, picture visible |
| 2 | `open -a <app> B` | Second window with `B`; the first still shows `A` |
| 3 | In window 2 zoom, sort, change layout, select, filter, lock zoom | Window 1 does not change |
| 4 | Show `A` in both, Trash one image in window 1 | Window 2 updates within `1 s` |
| 5 | `⌘Z` in window 2, then in window 1 | Nothing happens, then the image returns |
| 6 | Move all of `Many` in window 1, open the File menu in window 2 | File commands disabled with a reason; browsing works |
| 7 | Close window 1 during step 6 | Files are rolled back, then the window closes; window 2 stays |
| 8 | Quit during a move | Files are rolled back, then the app quits |
| 9 | Settings: change language and wheel mode | Both windows follow |
| 10 | Fullscreen in window 1 | Window 2 is not affected |
| 11 | Show `A` in both, ask to Trash three images in window 1, Trash one of them in window 2, then confirm in window 1 | The app asks again with two images |
| 12 | Show `A` in both, open Rename for an image in window 1, Trash that image in window 2 | The prompt closes with a message; no other file is renamed |
| 13 | Show the folder in window 1, and open one image and `clip.mp4` in their own windows. In window 1 Trash the image, then `⌘Z`. Do the same with the clip | Each window shows the missing state, then the same image or the playable video |
| 14 | Show a folder with one playing video in both, Trash the video in window 2 | Picture and sound stop in window 1 |
| 15 | In window 1 make a new folder from two images with the card's context menu and type a name at once, open that folder in window 2, then `⌘Z` in window 1 | The folder has the typed name; window 2 shows the missing state; both images are back in window 1 |
| 16 | Open the encrypted `.zip` in window 2 so that it asks for the password, Trash it in window 1, then `⌘Z` | The prompt closes and the missing state shows, then the app asks for the password again |
| 17 | Show `A`, ask to Trash two images, then drop `B` into the window. Do the same with New Folder from Selection, and with "Open…" | The prompt closes; no file in `A` or `B` moves |
| 18 | Go to the fourth image of `A`, Trash another image, turn the subfolder option on and off in Settings, then `⌘Z`. Turn the option on, open Rename for an image of the subfolder, and turn the option off | The fourth image stays; the other image returns. The Rename prompt closes with a message |
| 19 | Show `A` at its fourth image in window 1 and Trash another image there. In window 2 show the folder above `A` and Trash `A`. Press `⌘Z` in window 1, then in window 2, then in window 1 | Window 1 shows the missing state and its `⌘Z` does nothing. Then `A` returns at the fourth image, and at last the other image returns |
| 20 | Show `A` in both. In window 1 ask to Trash the first and second image. In window 2 Trash the first image and rename the third to its name. Confirm in window 1, then cancel. In window 1 rename the fourth image to `x`, in window 2 Trash `x` and rename the fifth image to `x`, then `⌘Z` in window 1 | Window 1 asks again with one image. `⌘Z` gives a message; the images renamed in window 2 keep their names |
| 21 | Open the first image of `A` alone in window 2, Trash it in window 1, then copy the image with the same name from `B` to `A` in window 3 | Window 2 keeps the missing state |
| 22 | Show `A` in three windows. In window 3 Trash the first image, in window 1 rename the second to its name, and in window 2 Trash that one. Then `⌘Z` in window 3, and `⌘Z` in window 1 | The first image returns. Window 1 gives a message, and the first image keeps its name |
| 23 | Show `A` in two windows and select the card of its subfolder in window 1. In window 2 Trash the subfolder, then make a new folder with the same name from two images | Window 1 shows no selection after the Trash and after the new folder appears |
| 24 | Turn the Trash confirmation off in Settings and show `A` in both. In window 1 select the card of the first image, show it in single view, and Trash it. In window 2 rename the third image to its name. Show the browser in window 1 and press `⌘⌫`. Then turn the confirmation on again | Nothing is selected in window 1 after the first Trash. `⌘⌫` moves the highlighted current image (the second one); the image renamed in window 2 stays |
| 25 | Turn the subfolder option on and show `A` in both. In window 1 move the first image into the subfolder of `A`, then `⌘Z`. Then turn the option off again | Both windows show the image in the subfolder, then at its old place, and only once |
| 26 | Show the folder with 400 subfolders in both. In window 1 Trash one subfolder and at once another one, five times | Window 2 shows none of the trashed subfolders |
| 27 | Show `A` in both. In window 1 give the first image the red tag, Trash it, and rename the second image to its name. Then open `B` in window 1 and filter by red | The renamed image has no red tag in either window. In `B` no image is found |
| 28 | Show `A` in window 1 and the folder above it in window 2. In window 1 Trash the first image, rename the last image to its name, then `⌘Z`. Trash the first image again, then `⌘Z` | The card of `A` in window 2 always shows the first four images of `A`, in their order |
| 29 | Show `A` with copies of both videos in both windows, in the browser. In window 1 Trash `clip.mp4` and rename `long.mp4` to `clip.mp4`, then `⌘Z`. Then Trash the subfolder of `A`, then `⌘Z` | In both windows every video card always shows the duration of its own file, and none stays at `--:--` |

## PR ② Tabs, restoring, Always on Top (packaged app)

| # | Do | Expect |
|---|----|--------|
| 1 | Menu, `⌥⌘`-click, and wheel click on a folder card | Background tab directly after the current one |
| 2 | Switch tabs, `⌘W`, `⌘⇧T` | State is kept; only the front tab closes; it reopens |
| 3 | Play a video, switch tab, and return | Silent while hidden, continues afterwards |
| 4 | Drag a tab out and merge windows | State is kept |
| 5 | Restore on: 2 windows × 3 tabs, quit, start | Same windows, order, and items |
| 6 | Restore on: kill the process, start | Normal start, nothing restored |
| 7 | Restore off, quit, look at `windows.json` in the container | Missing or an empty list |
| 8 | Always on Top, switch tabs, fullscreen and back | Stays above other apps |
| 9 | 10 tabs on large photos | Memory within SC-003 |
| 10 | Restore on: 41 tabs, quit, start | 40 tabs return, and a notice gives the one not saved |
| 11 | Set "Open items from Finder in" to New Tab, then open a folder from Finder with a window open, and again with none open | A new front tab in the front window, other tabs unchanged; then a new window |
| 12 | Press `⌘T` with a folder open, then in a window with nothing open | A front tab at the same folder; then an empty start view |
| 13 | Show `A` in two tabs, Trash one image in the front tab, then switch to the other tab | The other tab shows the current files before its file commands are enabled |
| 14 | Always on Top in window 1 only: drag one of its tabs out, then merge that tab into window 2 | The new window stays above other apps; after merging, the tab follows window 2 and does not |
| 15 | Open `Locked` in a tab, close it, `chmod 000`, then `⌘⇧T` twice | A notice that `Locked` cannot be opened (not that it cannot be found), and no empty tab; then the tab closed before it |
| 16 | Restore on: quit with `Locked` as one of three tabs, `chmod 000`, start | The other two return, and the notice gives `1` |
| 17 | Restore on: quit with a folder on a disk image as one of two tabs, eject it, and start. Show that tab. If it does not open, attach the image and show the tab again | The start connects nothing and gives no notice, and the tab stays. When shown, it opens if macOS connects the image; otherwise it says that the folder is not reachable now, not that it is missing, and opens after attaching |

## PR ③ Recognition (packaged app)

| # | Do | Expect |
|---|----|--------|
| 1 | First recognition after a fresh install | "Preparing…" after `3 s`, `Esc` works, then a result |
| 2 | `⇧⌘E` on `text-ko-en.png`, select, copy | Korean and English are correct |
| 3 | Zoom, pan, rotate with a result visible | Marks stay on the text |
| 4 | Next image while running | No old result appears |
| 5 | Same inside the plain and the encrypted `.zip` | Works |
| 6 | `⇧⌘K` on each QR image | Actions as in contract C9 |
| 7 | Open in Browser, then `Return` | Cancelled, nothing opens |
| 8 | `nettop -p <pid>` for app and helper during 2 and 6 | No connections |
| 9 | With a text result visible open the empty folder, then again with the encrypted `.zip`, and with the `.zip` without images | The old picture, marks, and text are gone, and the empty folder shows a message that can be read, also in the light appearance. The `.zip` without images is refused with a message, and everything stays |
| 10 | `⇧⌘K` on `qr-bytes.png` | A notice that a code was found but its content is not text; no Copy, no Open |
| 11 | Open in Browser on `qr-web.png`, then confirm (opens a page, so ask the user first) | The page opens in the default browser, also for a site whose own app is installed |
| 12 | `⇧⌘E` several times on `animated.gif` | The frame stands still while a result is visible |

## PR ⑥ Corrections of behavior after `2.0.0-alpha.1` (packaged app)

Disposable files only. A case that cannot be produced by hand is recorded as unverified; the same holds for PR ⑦.

| # | Do | Expect |
|---|----|--------|
| 1 | `⇧⌘K` on `qr-web.png`, Open in Browser. While the question is shown: `⌘G`, open the File, Go, Tags, and View menus, then click beside the question and press `Space` | The question stays. The items named in T137, New Tab, and Reopen Closed Tab are disabled, Open… and Always on Top are not. `Space` activates the marked button, Cancel, and no slideshow starts |
| 2 | The same menus during Rename and during a Trash confirmation, then after each was cancelled | Disabled, then enabled again. `Esc` cancels both prompts |
| 3 | During Rename, look at the window with Accessibility Inspector, and press `Tab` several times with keyboard navigation turned on in System Settings. Then cancel and look again | Only the prompt is reachable, and no control outside it is ever marked. While nothing is marked, keys do nothing and `Esc` cancels. Afterwards the toolbar is reachable again |
| 4 | During Rename, drop a folder into the window | The folder opens, the prompt closes, and no file is renamed |
| 5 | `⌥→` into the large `.zip`, and Cancel in the notice. If it opens before the notice comes, hold the app's helper still with `kill -STOP`, and let it go on with `kill -CONT` after Cancel | The old content stays, and no "Opened" appears |
| 6 | `⌥→` into the `.zip` to damage, go back, cut it short (`truncate -s 1000`), and `⌥→` again | A message says that it cannot be opened, and no "Opened" appears |
| 7 | Open a Trash confirmation in a tab on `Many`, switch to another tab on `Many`, Trash one image there and undo it, return, and confirm at once (the app does not watch what Finder changes; with some 40,000 files the update takes about `2 s`) | If it is refused, the reason is that the list is being updated |

## PR ⑦ Corrections of messages after `2.0.0-alpha.1` (packaged app)

| # | Do | Expect |
|---|----|--------|
| 1 | In fullscreen with the toolbar hidden, step 6 of "PR ⑥" again, with the Info HUD shown | The message can be read without moving the pointer to the top, over a bright and a dark picture. The toolbar stays hidden, the picture does not move, and the Info HUD is not covered |
| 2 | Move the pointer to the top edge and away, then close the message with its button | The toolbar appears and goes, and the message is gone |
| 3 | The same message in a normal window, in the light and the dark appearance | It can be read and closed |
| 4 | Step 17 of "PR ②" with the location on a disk image or a network volume that answers slowly | While the tab waits, a text names the location and can be read in the light and the dark appearance |
| 5 | Show the image whose name turns the text around: its card, the window title, and its Trash confirmation, then cancel | The name reads `xgnp.png` everywhere. The file on the disk keeps its name |

## Checks that need a person

- **M1**: VoiceOver reads tabs, notices, recognized text, the QR confirmation, the messages of the message bar, and the text of a tab that waits. During a prompt it reaches only the prompt.
- **M2**: Wheel click and tab dragging feel right with a real mouse.
- **M3**: Text quality on real photos and scans.
