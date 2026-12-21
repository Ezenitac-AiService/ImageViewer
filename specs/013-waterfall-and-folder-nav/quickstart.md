# Quickstart Verification Guide (`013-waterfall-and-folder-nav`)

1. Run unit, security (symlink-loop rejection, `depth <= 8`, `<= 10,000`, `R1` parent boundary), layout-bounds (`1280 pt` / `640 pt`), and sanitizer tests:
   ```bash
   swift test
   swift test --scratch-path .build-tsan --sanitize=thread
   swift test --scratch-path .build-asan --sanitize=address
   ```
2. Package & verify bundle, Launch Services E2E, and governance:
   ```bash
   packaging/macos/package-macos.sh
   packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app
   packaging/verify/launch-check.sh dist/ImageViewer.app packaging/verify/reference.png /tmp/launch-013.json
   python3 packaging/verify/e2e-acceptance-check.py /tmp/launch-013.json
   python3 packaging/verify/verify-repo-governance.py
   ```
3. Manual check: open a parent folder containing `vol1/`, `vol2/`, press `⌘G` to toggle Grid/Waterfall, click a card to open, test `⌥←` / `⌥→` and mouse Back/Forward buttons, and toggle Recursive mode.
