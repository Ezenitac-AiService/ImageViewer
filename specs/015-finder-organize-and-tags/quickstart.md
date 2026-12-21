# Quickstart Validation Guide: `015-finder-organize-and-tags`

## Prerequisites
- Apple Silicon `arm64`, `macOS 15+` (verified on `macOS 27.3`), Swift 6 toolchain.
- Constitution `v4.4.0` in `.specify/memory/constitution.md`.

## Automated Validation Commands

1. **Unit & Security Tests**:
   ```bash
   swift test
   ```
   Verify new `015` suites pass:
   - `FinderColorTag` ko/en alias mapping, custom tag preservation (`Q7: A`), and `TagFilterState` OR matching (`Q5: A`).
   - `RenameFilenameValidator` extension preservation (`Q6: A`), traversal/reserved-char rejection, and collision checks.
   - `MacViewerModel` unified single-slot Undo (`Q4: A`), archive read-only guards (`Q3: A`), and `NSHostingView` layout bounds with new UI controls.

2. **Sanitizer Passes**:
   ```bash
   swift test --scratch-path .build-tsan --sanitize=thread
   swift test --scratch-path .build-asan --sanitize=address
   ```

3. **Bundle, Entitlements, Launch Services E2E & Governance**:
   ```bash
   packaging/macos/package-macos.sh
   packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app
   packaging/verify/launch-check.sh dist/ImageViewer.app packaging/verify/reference.png /tmp/launch-015.json
   python3 packaging/verify/e2e-acceptance-check.py /tmp/launch-015.json
   python3 -m unittest packaging/verify/test_verify_repo_governance.py
   python3 packaging/verify/verify-repo-governance.py
   ```

## Manual Verification Disclosure (Principle VI)
- Interactive Finder selection focus (`activateFileViewerSelecting`), live `NSOpenPanel` folder destination picker under sandbox, and cross-app clipboard paste (`Cmd+V`) require manual desktop verification.
