# Quickstart Verification Guide (`014-hdr-and-extended-formats`)

1. Run unit, security (`JXL`/`EXR`/`PSD`/`DDS`/`HDR` magic bytes + spoof rejection), HDR policy, layout-bounds, and sanitizer tests:
   ```bash
   swift test
   swift test --scratch-path .build-tsan --sanitize=thread
   swift test --scratch-path .build-asan --sanitize=address
   ```
2. Package & verify bundle (`Info.plist.in`, `v4.3.1`, `otool -L`), Launch Services E2E, and governance:
   ```bash
   packaging/macos/package-macos.sh
   packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app
   packaging/verify/launch-check.sh dist/ImageViewer.app packaging/verify/reference.png /tmp/launch-014.json
   python3 packaging/verify/e2e-acceptance-check.py /tmp/launch-014.json
   python3 packaging/verify/verify-repo-governance.py
   ```
