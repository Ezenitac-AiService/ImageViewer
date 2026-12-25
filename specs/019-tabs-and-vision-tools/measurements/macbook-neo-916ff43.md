# Daily-use Mac: PASS

- Commit: 916ff434aa8790ecf8f4adfbdeb7b1ab759ca0f3
- Mac: Mac17,5, Apple A18 Pro
- Memory: 8 GB
- macOS: 27.3.1 (26C91)
- Swift: Apple Swift version 6.4.4 (swiftlang-6.4.4.3.6 clang-2100.5.3.3)
- Power: adapter
- Total time: 3.7 min

| Part | Result | Tests | Time |
|------|--------|-------|------|
| Build, normal | pass |  | 2 s |
| Text recognition, normal | pass | 20 | 14 s |
| Timing tests, normal | pass | 30 | 110 s |
| All other tests, normal | pass | 667 | 77 s |
| Packaging | pass |  | 15 s |

Measured values (normal build):

| Value | Best | Limit | All attempts | Limit met at attempt |
|-------|------|-------|--------------|----------------------|
| filter 10,000 items, per keystroke | 6.51 ms | 100 ms | 6.51 | 1 |
| first screen of 10,000 entries | 614 ms | 1000 ms | 614 | 1 |
| justified layout of 10,000 items, 5 widths | 30.2 ms | 1000 ms | 30.2 | 1 |
| 10,000 cache operations | 15.6 ms | 1000 ms | 15.6 | 1 |
| 10,000 PNG headers | 7.38 ms | 1000 ms | 7.38 | 1 |
| recognition of 12 MP | 1231 ms | 3000 ms | 1231 | 1 |
| main actor blocked, recognition of 12 MP | 10.2 ms | 100 ms | 10.2 | 1 |
| main actor blocked, removal of 5,000 items | 29.2 ms | 100 ms | 29.2 | 1 |
| 5,000 items listed again | 515 ms | 1000 ms | 515 | 1 |
| main actor blocked, 5,000 items listed again | 28.9 ms | 100 ms | 28.9 | 1 |
| main actor blocked, removal of a selection | 49.9 ms | 100 ms | 49.9 | 1 |
| main actor blocked, change with a prompt and an Undo step | 48.3 ms | 100 ms | 48.3 | 1 |
| main actor blocked, subfolder option | 56.3 ms | 100 ms | 56.3 | 1 |
| main actor blocked, own batch with a selection | 48.6 ms | 100 ms | 48.6 | 1 |
| main actor blocked, Undo from a listed subfolder | 62.3 ms | 100 ms | 62.3 | 1 |
| main actor blocked, tag filter and a change | 33.8 ms | 100 ms | 33.8 | 1 |
| Show Info of 1,000 files | 17.7 ms | 1000 ms | 17.7 | 1 |
| New Folder from 500 files | 111 ms | 5000 ms | 111 | 1 |
| range selection of 10,000 items | 5.04 ms | 100 ms | 5.04 | 1 |
| lookup of 10,000 items | 8.54 ms | 100 ms | 8.54 | 1 |
| main actor blocked, 10,000 items: tags | 52 ms | 100 ms | 52 | 1 |
| main actor blocked, 10,000 items: group validation | 18.6 ms | 100 ms | 18.6 | 1 |
| main actor blocked, 10,000 items: trash | 54.4 ms | 100 ms | 54.4 | 1 |
| main actor blocked, 10,000 items: undo | 52.9 ms | 100 ms | 52.9 | 1 |
| main actor blocked, 10,000 items: move | 28.5 ms | 100 ms | 28.5 | 1 |
| main actor blocked, 10,000 items: copy | 25.2 ms | 100 ms | 25.2 | 1 |
| main actor blocked, 10,000 items: new folder prompt | 60.7 ms | 100 ms | 60.7 | 1 |
| main actor blocked, 10,000 items: new folder | 26.2 ms | 100 ms | 26.2 | 1 |
| main actor blocked, 10,000 items: new folder undo | 56.8 ms | 100 ms | 56.8 | 1 |
| main actor blocked, 10,000 items: copy file | 2.17 ms | 100 ms | 2.17 | 1 |
| main actor blocked, 10,000 items: overlapping copies, files after 0 ms | 1.11 ms | 100 ms | 1.11 | 1 |
| main actor blocked, 10,000 items: overlapping copies, image after 0 ms | 2.13 ms | 100 ms | 2.13 | 1 |
| main actor blocked, 10,000 items: overlapping copies, files after 20 ms | 2.09 ms | 100 ms | 2.09 | 1 |
| main actor blocked, 10,000 items: overlapping copies, image after 20 ms | 2.09 ms | 100 ms | 2.09 | 1 |
| main actor blocked, 10,000 items: overlapping copies, files after 100 ms | 2.12 ms | 100 ms | 2.12 | 1 |
| main actor blocked, 10,000 items: overlapping copies, image after 100 ms | 2.61 ms | 100 ms | 2.61 | 1 |
| main actor blocked, 10,000 items: show info | 8.42 ms | 100 ms | 8.42 | 1 |
| main actor blocked, 10,000 items: reveal | 2.1 ms | 100 ms | 2.1 | 1 |
| main actor blocked, 10,000 items: menus | 0.752 ms | 100 ms | 0.752 | 1 |
| main actor blocked, 10,000 items: menu trash | 77 ms | 100 ms | 77 | 1 |
| slowest switch between 10 tabs | 0.13 ms | 200 ms | 0.13 | 1 |
| pictures of 10 tabs, more than of one | 39.3 MB | 150 MB | 39.3 | 1 |
| main actor blocked, 10,000 items: change with 5 hidden tabs | 52.5 ms | 100 ms | 52.5 | 1 |
| main actor blocked, 10,000 items: return of a hidden tab | 15.8 ms | 100 ms | 15.8 | 1 |
| tag filter on 1,000 entries | 1.14 ms | 100 ms | 1.14 | 1 |
| hold applies its zoom | 0.00329 ms | 100 ms | 0.00329 | 1 |
| restoring 20 tabs delays the first image | 403 ms | 500 ms | 403 | 1 |

## In the packaged app

Not repeated. The app has not changed since commit `1e01911`, only `local-check.py`, its tests, and the records. The results of the six steps, and what
was not checked, are in [macbook-neo-1e01911.md](./macbook-neo-1e01911.md).

State of the Mac: about 25 minutes after its start and quiet. Restoring 20 tabs, the value with the least reserve among the timing tests, took `403 ms` here and
`463 ms` in the earlier run, of `500 ms`.
