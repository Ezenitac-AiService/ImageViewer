# Quickstart: Verifying `019`

Contracts: [contracts/session-recognition-contracts.md](./contracts/session-recognition-contracts.md).
Data: [data-model.md](./data-model.md).

## Prerequisites

- Apple Silicon Mac with `macOS 26` or later and the Swift 6 toolchain.
- Use disposable copies of files only. The app checks move files to the Trash.

## Automated checks (every pull request)

```bash
swift test -Xswiftc -swift-version -Xswiftc 6
swift test --scratch-path .build-tsan -Xswiftc -swift-version -Xswiftc 6 --sanitize=thread
swift test --scratch-path .build-asan -Xswiftc -swift-version -Xswiftc 6 --sanitize=address
python3 -m unittest packaging/verify/test_verify_repo_governance.py
python3 packaging/verify/verify-repo-governance.py
bash packaging/macos/package-macos.sh
```

Expected: all pass, no skipped test, and unchanged entitlements for the app and the helper.

## Fixtures

- Folders `A` and `B` with 12 images each, equal file names, different pictures.
- Folder `Many` with 6,000 small files.
- One `.zip` with images and one encrypted `.zip`.
- `clip.mp4`, a short playable video with sound.
- `text-ko-en.png` (Korean and English), `blank.png`.
- `qr-web.png`, `qr-text.png`, `qr-unsafe.png` (`javascript:`), `qr-four.png`, `qr-small.png`.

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
| 15 | In window 1 make a new folder from two images, open that folder in window 2, then `⌘Z` in window 1 | Window 2 shows the missing state; both images are back in window 1 |
| 16 | Open the encrypted `.zip` in window 2 so that it asks for the password, Trash it in window 1, then `⌘Z` | The prompt closes and the missing state shows, then the app asks for the password again |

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

## Checks that need a person

- **M1**: VoiceOver reads tabs, notices, recognized text, and the QR confirmation.
- **M2**: Wheel click and tab dragging feel right with a real mouse.
- **M3**: Text quality on real photos and scans.
