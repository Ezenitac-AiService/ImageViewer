# Quickstart Verification Guide (`012-archive-viewer`)

1. Run unit, security (Zip Slip, zip bomb, `AE-2` `CRC-32 == 0`, `NaturalFilenameComparator` 5 rules + Strict Weak Ordering + 25-digit IDs), layout-bounds (`1280 pt` / `640 pt`), and fault-injection tests:
   ```bash
   swift test
   ```
2. Run isolated sanitizers:
   ```bash
   swift test --scratch-path .build-tsan --sanitize=thread
   swift test --scratch-path .build-asan --sanitize=address
   ```
3. Package, verify entitlements, `Info.plist.in` `Alternate` `.zip`/`.cbz`, and `otool -L`:
   ```bash
   packaging/macos/package-macos.sh
   packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app
   ```
4. Launch Services E2E and governance:
   ```bash
   packaging/verify/launch-check.sh dist/ImageViewer.app packaging/verify/reference.png /tmp/launch-012.json
   python3 packaging/verify/e2e-acceptance-check.py /tmp/launch-012.json
   python3 packaging/verify/verify-repo-governance.py
   ```
5. Manual check: open a Korean/Japanese `.cbz` archive (including `1.jpg`, `1.2.jpg`, `1.10.jpg`, `01권 03화.jpg`, `1권 02화.jpg`, `１권.jpg`, and an encrypted `.zip`), confirm ordering, thumbnail strip lazy loading, and password prompt (`Enter` / `Esc`).
