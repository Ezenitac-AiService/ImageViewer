# Daily-use Mac: FAIL

- Commit: 1e01911bf4aeb1022d4f59a66002a9a9682c8ed0
- Mac: Mac17,5, Apple A18 Pro
- Memory: 8 GB
- macOS: 27.3.1 (26C91)
- Swift: Apple Swift version 6.4.4 (swiftlang-6.4.4.3.6 clang-2100.5.3.3)
- Power: adapter
- Total time: 4.6 min

| Part | Result | Tests | Time |
|------|--------|-------|------|
| Build, normal | pass |  | 34 s |
| Text recognition, normal | **FAIL** | 20 | 15 s |
| Timing tests, normal | **FAIL** | 30 | 115 s |
| All other tests, normal | **FAIL** | 667 | 77 s |
| Packaging | pass |  | 36 s |

Problems:

- Text recognition, normal: no usable test report: [Errno 2] No such file or directory: '.build/local-check/text-recognition-normal-swift-testing.xml'
- Timing tests, normal: no usable test report: [Errno 2] No such file or directory: '.build/local-check/timing-tests-normal-swift-testing.xml'
- All other tests, normal: no usable test report: [Errno 2] No such file or directory: '.build/local-check/all-other-tests-normal-swift-testing.xml'

Measured values (normal build):

| Value | Best | Limit | All attempts | Limit met at attempt |
|-------|------|-------|--------------|----------------------|
| filter 10,000 items, per keystroke | 9.97 ms | 100 ms | 9.97 | 1 |
| first screen of 10,000 entries | 648 ms | 1000 ms | 648 | 1 |
| justified layout of 10,000 items, 5 widths | 32.6 ms | 1000 ms | 32.6 | 1 |
| 10,000 cache operations | 17.5 ms | 1000 ms | 17.5 | 1 |
| 10,000 PNG headers | 10.4 ms | 1000 ms | 10.4 | 1 |
| recognition of 12 MP | 1516 ms | 3000 ms | 1516 | 1 |
| main actor blocked, recognition of 12 MP | 10.5 ms | 100 ms | 10.5 | 1 |
| main actor blocked, removal of 5,000 items | 34.3 ms | 100 ms | 34.3 | 1 |
| 5,000 items listed again | 646 ms | 1000 ms | 646 | 1 |
| main actor blocked, 5,000 items listed again | 30.5 ms | 100 ms | 30.5 | 1 |
| main actor blocked, removal of a selection | 51.4 ms | 100 ms | 51.4 | 1 |
| main actor blocked, change with a prompt and an Undo step | 49.6 ms | 100 ms | 49.6 | 1 |
| main actor blocked, subfolder option | 66.2 ms | 100 ms | 66.2 | 1 |
| main actor blocked, own batch with a selection | 51 ms | 100 ms | 51 | 1 |
| main actor blocked, Undo from a listed subfolder | 64 ms | 100 ms | 64 | 1 |
| main actor blocked, tag filter and a change | 34.5 ms | 100 ms | 34.5 | 1 |
| Show Info of 1,000 files | 17.1 ms | 1000 ms | 17.1 | 1 |
| New Folder from 500 files | 114 ms | 5000 ms | 114 | 1 |
| range selection of 10,000 items | 5.32 ms | 100 ms | 5.32 | 1 |
| lookup of 10,000 items | 9.41 ms | 100 ms | 9.41 | 1 |
| main actor blocked, 10,000 items: tags | 49.2 ms | 100 ms | 49.2 | 1 |
| main actor blocked, 10,000 items: group validation | 18.9 ms | 100 ms | 18.9 | 1 |
| main actor blocked, 10,000 items: trash | 51.6 ms | 100 ms | 51.6 | 1 |
| main actor blocked, 10,000 items: undo | 48.7 ms | 100 ms | 48.7 | 1 |
| main actor blocked, 10,000 items: move | 28.8 ms | 100 ms | 28.8 | 1 |
| main actor blocked, 10,000 items: copy | 23.3 ms | 100 ms | 23.3 | 1 |
| main actor blocked, 10,000 items: new folder prompt | 56.6 ms | 100 ms | 56.6 | 1 |
| main actor blocked, 10,000 items: new folder | 26.2 ms | 100 ms | 26.2 | 1 |
| main actor blocked, 10,000 items: new folder undo | 52.9 ms | 100 ms | 52.9 | 1 |
| main actor blocked, 10,000 items: copy file | 2.11 ms | 100 ms | 2.11 | 1 |
| main actor blocked, 10,000 items: overlapping copies, files after 0 ms | 2.14 ms | 100 ms | 2.14 | 1 |
| main actor blocked, 10,000 items: overlapping copies, image after 0 ms | 0.719 ms | 100 ms | 0.719 | 1 |
| main actor blocked, 10,000 items: overlapping copies, files after 20 ms | 2.12 ms | 100 ms | 2.12 | 1 |
| main actor blocked, 10,000 items: overlapping copies, image after 20 ms | 3.17 ms | 100 ms | 3.17 | 1 |
| main actor blocked, 10,000 items: overlapping copies, files after 100 ms | 2.1 ms | 100 ms | 2.1 | 1 |
| main actor blocked, 10,000 items: overlapping copies, image after 100 ms | 2.11 ms | 100 ms | 2.11 | 1 |
| main actor blocked, 10,000 items: show info | 8.81 ms | 100 ms | 8.81 | 1 |
| main actor blocked, 10,000 items: reveal | 2.07 ms | 100 ms | 2.07 | 1 |
| main actor blocked, 10,000 items: menus | 0.776 ms | 100 ms | 0.776 | 1 |
| main actor blocked, 10,000 items: menu trash | 74.4 ms | 100 ms | 74.4 | 1 |
| slowest switch between 10 tabs | 0.147 ms | 200 ms | 0.147 | 1 |
| pictures of 10 tabs, more than of one | 39.3 MB | 150 MB | 39.3 | 1 |
| main actor blocked, 10,000 items: change with 5 hidden tabs | 51.8 ms | 100 ms | 51.8 | 1 |
| main actor blocked, 10,000 items: return of a hidden tab | 16.3 ms | 100 ms | 16.3 | 1 |
| tag filter on 1,000 entries | 1.13 ms | 100 ms | 1.13 | 1 |
| hold applies its zoom | 0.00329 ms | 100 ms | 0.00329 | 1 |
| restoring 20 tabs delays the first image | 463 ms | 500 ms | 463 | 1 |

## In the packaged app (fill in)

Open `dist/ImageViewer.app`. Read the memory with `python3 packaging/verify/neo-check.py memory`.

| # | Do | Expect | Result |
|---|----|--------|--------|
| 1 | First of all: `⇧⌘E` on an image with text | "Preparing…" after `3 s`, a result within `60 s` (SC-005) | Pass. "Recognizing text…" was there when looked at after about `1 s`, "Preparing…" after about `4 s`, all four lines after about `19 s` |
| 2 | `⇧⌘E` on a 12 MP image with text, then read the memory | The highest memory of the helper (R12, no limit) | `279 MB` at most (`102 MB` before it), read once in a newly started app with only this page. 60 of 60 lines in about `1.6 s` |
| 3 | Show large photos: read the memory with one tab, then with 10 tabs 5 seconds after the last switch | At most `150 MB` more for the app (SC-003) | Pass, with little reserve. Folders of `24 MP` photos: `181–184 MB` with one tab, `325 MB` 5 seconds after the last switch through all ten, so about `+141 MB`. Right after opening them as tabs `+131 MB`, and after opening ten windows and merging them into tabs `+147 MB` |
| 4 | With a text result visible open an empty folder, then an encrypted `.zip` | The old picture and the text are gone (T115) | Pass, in the same window from the sidebar. Behind the password prompt there is no picture and no text. Cancelling it goes back to the folder before, with the picture and without the text |
| 5 | `⇧⌘K` on a code with a web address, "Open in Browser…", confirm | The page opens in the default browser (T117) | Pass. The question shows the site and the address with Cancel marked, Safari (the default browser here) came to the front, and no failure notice appeared |
| 6 | `⇧⌘E` on an animated GIF | The frame stands still while the result is visible (T118) | Pass. The frame stood still for more than `3 s`, and the animation went on after `Esc` |

Not checked:

- Steps 1–6 with `dist/ImageViewer.app` itself. They were done with a copy of it under other bundle IDs, so that the settings of the
  user stay as they are and the decoder is new to the system. With the ID that this Mac already knew, the first recognition took `0.6 s` without
  any preparation, which would say nothing about step 1. Only the IDs and the signature differ.
- That the web page itself was loaded (step 5), and an unlocked archive (step 4): the password field accepts no automation.
- VoiceOver, and real photos and scans. The pictures were made for this check.

## How to read this record

**Every limit was met at the first attempt.** `FAIL` comes from the check itself, not from a test. All 717 tests ran and passed. The
`swift test` of the Command Line Tools writes all results into the file named by `--xunit-output`. `local-check.py` only looks for a second
file, `*-swift-testing.xml`, which this Mac does not get. Its own `compare` finds no missing, repeated, skipped, or failed test in the three files
that were written, and every timing test left a value. The generated part above is unchanged, except that the
paths in it are shortened.

`local-check.py` was corrected afterwards, and the next run on this Mac says `PASS`: [macbook-neo-916ff43.md](./macbook-neo-916ff43.md).

State of the Mac: about 7 minutes after its start, when it had become quiet. Safari, Gemini, RunCat, Activity Monitor, and Terminal were open. They
can only make the values worse.

Least reserve: restoring 20 tabs (`463` of `500 ms`), memory of ten tabs (`+141` to `+147` of `150 MB`), and a removal from the menu with 10,000 items (`74` of
`100 ms`).

Found on the way, not changed here:

- An empty folder shows only a black area. Its message is there for VoiceOver, but it is drawn in dark gray on black in the light appearance.
- With several windows, a command from the menu bar went to another window than the front one while the app itself was in the background and controlled
  by automation. Not checked with a person using the app.
