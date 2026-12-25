# Daily-use Mac: PASS

- Commit: 732dae00878df248b82db205cd28b5ad7f294450
- Mac: Mac17,5, Apple A18 Pro
- Memory: 8 GB
- macOS: 27.3.1 (26C91)
- Swift: Apple Swift version 6.4.4 (swiftlang-6.4.4.3.6 clang-2100.5.3.3)
- Power: adapter
- Total time: 3.7 min

| Part | Result | Tests | Time |
|------|--------|-------|------|
| Build, normal | pass |  | 2 s |
| Text recognition, normal | pass | 20 | 15 s |
| Timing tests, normal | pass | 30 | 112 s |
| All other tests, normal | pass | 669 | 77 s |
| Packaging | pass |  | 15 s |

Measured values (normal build):

| Value | Best | Limit | All attempts | Limit met at attempt |
|-------|------|-------|--------------|----------------------|
| filter 10,000 items, per keystroke | 6.78 ms | 100 ms | 6.78 | 1 |
| first screen of 10,000 entries | 599 ms | 1000 ms | 599 | 1 |
| justified layout of 10,000 items, 5 widths | 30.8 ms | 1000 ms | 30.8 | 1 |
| 10,000 cache operations | 20.9 ms | 1000 ms | 20.9 | 1 |
| 10,000 PNG headers | 10.3 ms | 1000 ms | 10.3 | 1 |
| recognition of 12 MP | 1261 ms | 3000 ms | 1261 | 1 |
| main actor blocked, recognition of 12 MP | 10.4 ms | 100 ms | 10.4 | 1 |
| main actor blocked, removal of 5,000 items | 30.8 ms | 100 ms | 30.8 | 1 |
| 5,000 items listed again | 531 ms | 1000 ms | 531 | 1 |
| main actor blocked, 5,000 items listed again | 28.5 ms | 100 ms | 28.5 | 1 |
| main actor blocked, removal of a selection | 51.6 ms | 100 ms | 51.6 | 1 |
| main actor blocked, change with a prompt and an Undo step | 50.1 ms | 100 ms | 50.1 | 1 |
| main actor blocked, subfolder option | 57.3 ms | 100 ms | 57.3 | 1 |
| main actor blocked, own batch with a selection | 55.3 ms | 100 ms | 55.3 | 1 |
| main actor blocked, Undo from a listed subfolder | 65.5 ms | 100 ms | 65.5 | 1 |
| main actor blocked, tag filter and a change | 35.3 ms | 100 ms | 35.3 | 1 |
| Show Info of 1,000 files | 17.4 ms | 1000 ms | 17.4 | 1 |
| New Folder from 500 files | 112 ms | 5000 ms | 112 | 1 |
| range selection of 10,000 items | 5.39 ms | 100 ms | 5.39 | 1 |
| lookup of 10,000 items | 9.01 ms | 100 ms | 9.01 | 1 |
| main actor blocked, 10,000 items: tags | 50.9 ms | 100 ms | 50.9 | 1 |
| main actor blocked, 10,000 items: group validation | 18.2 ms | 100 ms | 18.2 | 1 |
| main actor blocked, 10,000 items: trash | 52.8 ms | 100 ms | 52.8 | 1 |
| main actor blocked, 10,000 items: undo | 52.2 ms | 100 ms | 52.2 | 1 |
| main actor blocked, 10,000 items: move | 28.8 ms | 100 ms | 28.8 | 1 |
| main actor blocked, 10,000 items: copy | 28.6 ms | 100 ms | 28.6 | 1 |
| main actor blocked, 10,000 items: new folder prompt | 62.1 ms | 100 ms | 62.1 | 1 |
| main actor blocked, 10,000 items: new folder | 26.4 ms | 100 ms | 26.4 | 1 |
| main actor blocked, 10,000 items: new folder undo | 55.8 ms | 100 ms | 55.8 | 1 |
| main actor blocked, 10,000 items: copy file | 2.1 ms | 100 ms | 2.1 | 1 |
| main actor blocked, 10,000 items: overlapping copies, files after 0 ms | 2.1 ms | 100 ms | 2.1 | 1 |
| main actor blocked, 10,000 items: overlapping copies, image after 0 ms | 2.05 ms | 100 ms | 2.05 | 1 |
| main actor blocked, 10,000 items: overlapping copies, files after 20 ms | 2.09 ms | 100 ms | 2.09 | 1 |
| main actor blocked, 10,000 items: overlapping copies, image after 20 ms | 2.11 ms | 100 ms | 2.11 | 1 |
| main actor blocked, 10,000 items: overlapping copies, files after 100 ms | 2.1 ms | 100 ms | 2.1 | 1 |
| main actor blocked, 10,000 items: overlapping copies, image after 100 ms | 2.11 ms | 100 ms | 2.11 | 1 |
| main actor blocked, 10,000 items: show info | 9.18 ms | 100 ms | 9.18 | 1 |
| main actor blocked, 10,000 items: reveal | 2.14 ms | 100 ms | 2.14 | 1 |
| main actor blocked, 10,000 items: menus | 2.44 ms | 100 ms | 2.44 | 1 |
| main actor blocked, 10,000 items: menu trash | 78.3 ms | 100 ms | 78.3 | 1 |
| slowest switch between 10 tabs | 0.124 ms | 200 ms | 0.124 | 1 |
| pictures of 10 tabs, more than of one | 39.3 MB | 150 MB | 39.3 | 1 |
| main actor blocked, 10,000 items: change with 5 hidden tabs | 50.8 ms | 100 ms | 50.8 | 1 |
| main actor blocked, 10,000 items: return of a hidden tab | 17.8 ms | 100 ms | 17.8 | 1 |
| tag filter on 1,000 entries | 0.995 ms | 100 ms | 0.995 | 1 |
| hold applies its zoom | 0.00346 ms | 100 ms | 0.00346 | 1 |
| restoring 20 tabs delays the first image | 418 ms | 500 ms | 418 | 1 |

## In the packaged app

Since commit `1e01911` the app differs only in the message on the empty canvas (T129). It was seen in a copy of the packaged app with its own bundle ID, with an empty folder in
the light appearance. The six steps were not repeated; their results, and what was not checked, are in [macbook-neo-1e01911.md](./macbook-neo-1e01911.md).
