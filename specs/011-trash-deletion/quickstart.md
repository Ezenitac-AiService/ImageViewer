# Quickstart Verification Guide (`011-trash-deletion`)

1. Run unit, security, layout-bounds (`1280 pt` / `640 pt`), and fault-injection tests:
   ```bash
   swift test
   ```
2. Run isolated sanitizer checks:
   ```bash
   swift test --scratch-path .build-tsan --sanitize=thread
   swift test --scratch-path .build-asan --sanitize=address
   ```
3. Package and verify macOS entitlements (main app `read-write`, `DecoderService.xpc` zero write permissions):
   ```bash
   packaging/macos/package-macos.sh
   packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app
   ```
4. Verify Launch Services startup and governance:
   ```bash
   packaging/verify/launch-check.sh dist/ImageViewer.app packaging/verify/reference.png /tmp/launch-011.json
   python3 packaging/verify/e2e-acceptance-check.py /tmp/launch-011.json
   python3 packaging/verify/verify-repo-governance.py
   ```
5. Manual spot check:
   - Open a test folder, press `Delete`/`⌘⌫`, verify **Cancel** is focused by default.
   - Press `→` → `←` (confirm background image does not change), `Tab` → `Space` to toggle **"Remember my choice"**.
   - Confirm **Move to Trash** removes the item, advances to the next image, and moves it recoverably into Trash.
   - Press `⌘Z` to verify Undo restores the file (or displays Finder guidance on restricted volumes).
