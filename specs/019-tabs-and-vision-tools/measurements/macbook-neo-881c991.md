# Daily-use Mac: PASS

- Commit: 881c991588524d0a18ed8fd48a3b728ebbf68bb0
- Mac: Mac17,5, Apple A18 Pro
- Memory: 8 GB
- macOS: 27.3.1 (26C91)
- Swift: Apple Swift version 6.4.4 (swiftlang-6.4.4.3.6 clang-2100.5.3.3)
- Power: adapter
- Total time: 5.7 min

| Part | Result | Tests | Time |
|------|--------|-------|------|
| Build, normal | pass |  | 68 s |
| Text recognition, normal | pass | 21 | 16 s |
| Timing tests, normal | pass | 31 | 109 s |
| All other tests, normal | pass | 680 | 87 s |
| Packaging | pass |  | 60 s |

Measured values (normal build):

| Value | Best | Limit | All attempts | Limit met at attempt |
|-------|------|-------|--------------|----------------------|
| filter 10,000 items, per keystroke | 6.88 ms | 100 ms | 6.88 | 1 |
| first screen of 10,000 entries | 627 ms | 1000 ms | 627 | 1 |
| justified layout of 10,000 items, 5 widths | 29.6 ms | 1000 ms | 29.6 | 1 |
| 10,000 cache operations | 18.7 ms | 1000 ms | 18.7 | 1 |
| 10,000 PNG headers | 8.09 ms | 1000 ms | 8.09 | 1 |
| recognition of 12 MP | 1230 ms | 3000 ms | 1230 | 1 |
| main actor blocked, recognition of 12 MP | 7.86 ms | 100 ms | 7.86 | 1 |
| main actor blocked, removal of 5,000 items | 28 ms | 100 ms | 28 | 1 |
| 5,000 items listed again | 520 ms | 1000 ms | 520 | 1 |
| main actor blocked, 5,000 items listed again | 28 ms | 100 ms | 28 | 1 |
| main actor blocked, removal of a selection | 50.1 ms | 100 ms | 50.1 | 1 |
| main actor blocked, change with a prompt and an Undo step | 48.1 ms | 100 ms | 48.1 | 1 |
| main actor blocked, subfolder option | 56.5 ms | 100 ms | 56.5 | 1 |
| main actor blocked, own batch with a selection | 45.2 ms | 100 ms | 45.2 | 1 |
| main actor blocked, Undo from a listed subfolder | 61.9 ms | 100 ms | 61.9 | 1 |
| main actor blocked, tag filter and a change | 32.7 ms | 100 ms | 32.7 | 1 |
| Show Info of 1,000 files | 15.2 ms | 1000 ms | 15.2 | 1 |
| New Folder from 500 files | 108 ms | 5000 ms | 108 | 1 |
| range selection of 10,000 items | 5.17 ms | 100 ms | 5.17 | 1 |
| lookup of 10,000 items | 9.26 ms | 100 ms | 9.26 | 1 |
| main actor blocked, 10,000 items: tags | 46.9 ms | 100 ms | 46.9 | 1 |
| main actor blocked, 10,000 items: group validation | 19.3 ms | 100 ms | 19.3 | 1 |
| main actor blocked, 10,000 items: trash | 50.5 ms | 100 ms | 50.5 | 1 |
| main actor blocked, 10,000 items: undo | 46.2 ms | 100 ms | 46.2 | 1 |
| main actor blocked, 10,000 items: move | 27 ms | 100 ms | 27 | 1 |
| main actor blocked, 10,000 items: copy | 25 ms | 100 ms | 25 | 1 |
| main actor blocked, 10,000 items: new folder prompt | 58 ms | 100 ms | 58 | 1 |
| main actor blocked, 10,000 items: new folder | 25.4 ms | 100 ms | 25.4 | 1 |
| main actor blocked, 10,000 items: new folder undo | 48.7 ms | 100 ms | 48.7 | 1 |
| main actor blocked, 10,000 items: copy file | 2.59 ms | 100 ms | 2.59 | 1 |
| main actor blocked, 10,000 items: overlapping copies, files after 0 ms | 2.09 ms | 100 ms | 2.09 | 1 |
| main actor blocked, 10,000 items: overlapping copies, image after 0 ms | 0.524 ms | 100 ms | 0.524 | 1 |
| main actor blocked, 10,000 items: overlapping copies, files after 20 ms | 2.11 ms | 100 ms | 2.11 | 1 |
| main actor blocked, 10,000 items: overlapping copies, image after 20 ms | 2.58 ms | 100 ms | 2.58 | 1 |
| main actor blocked, 10,000 items: overlapping copies, files after 100 ms | 2.09 ms | 100 ms | 2.09 | 1 |
| main actor blocked, 10,000 items: overlapping copies, image after 100 ms | 2.59 ms | 100 ms | 2.59 | 1 |
| main actor blocked, 10,000 items: show info | 8.38 ms | 100 ms | 8.38 | 1 |
| main actor blocked, 10,000 items: reveal | 2.14 ms | 100 ms | 2.14 | 1 |
| main actor blocked, 10,000 items: menus | 0.712 ms | 100 ms | 0.712 | 1 |
| main actor blocked, 10,000 items: menu trash | 74 ms | 100 ms | 74 | 1 |
| slowest switch between 10 tabs | 0.0957 ms | 200 ms | 0.0957 | 1 |
| pictures of 10 tabs, more than of one | 39.3 MB | 150 MB | 39.3 | 1 |
| main actor blocked, 10,000 items: change with 5 hidden tabs | 48.1 ms | 100 ms | 48.1 | 1 |
| main actor blocked, 10,000 items: return of a hidden tab | 16.5 ms | 100 ms | 16.5 | 1 |
| tag filter on 1,000 entries | 1.03 ms | 100 ms | 1.03 | 1 |
| hold applies its zoom | 0.00317 ms | 100 ms | 0.00317 | 1 |
| restoring 20 tabs delays the first image | 412 ms | 500 ms | 412 | 1 |
| 39 silent locations delay the first image | 24.1 ms | 500 ms | 24.1 | 1 |
| main actor blocked beside 39 silent locations | 18 ms | 100 ms | 18 | 1 |

## In the packaged app

Not repeated for this commit. This run was made for T127, which needs the delay of restoring 20 tabs (SC-004a): `412 ms` of `500 ms`, met at the first attempt. Before T114 it was
`403–463 ms` on this Mac. The results of the six steps, for commit `1e01911`, are in [macbook-neo-1e01911.md](./macbook-neo-1e01911.md).

State of the Mac: quiet, 3.5 hours after its start. Safari, Gemini, RunCat, and Activity Monitor were open.
