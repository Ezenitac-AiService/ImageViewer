# Daily-use Mac: release check for 2.0.0-alpha.1

Done by the user on 2026-12-25 and written down from their report.

- Commit: `8193d6c`
- Mac: MacBook Neo, A18 Pro
- Memory: 8 GB
- macOS: 27.3.1

| Check | App | Result |
|-------|-----|--------|
| `assert-macos-bundle.sh` | `dist/ImageViewer.app` | pass |
| `launch-check.sh` with `reference.png` | `dist/ImageViewer.app` | pass |
| `e2e-acceptance-check.py` on the record of the launch | `dist/ImageViewer.app` | pass |
| Memory of the app with 10 tabs, more than with one (SC-003, at most `150 MB`) | a copy, see below | pass: `+138 MB` |

## Memory

`185 MB` with one tab and `323 MB` with 10 tabs, 5 seconds after each tab had been viewed once. The pictures were JPEG files of 6000×4000 pixels.
Each tab showed a folder of its own with two of them. Only the bundle identifier and the name of the copy differ from `dist/ImageViewer.app`, so
that the settings of the user stayed as they were.

Before T114 the difference was `+141` to `+147 MB` on this Mac ([macbook-neo-1e01911.md](./macbook-neo-1e01911.md)).

## Not checked here

- The tests and their time limits. They last ran on this Mac for `881c991` ([macbook-neo-881c991.md](./macbook-neo-881c991.md)). `Sources`, `Tests`, and
  `Package.swift` are the same in both commits.
- The disk image of the release, and opening a downloaded app that is not notarized. Both need the draft of the release.
