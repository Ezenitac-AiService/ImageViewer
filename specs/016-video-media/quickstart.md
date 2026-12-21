# Quickstart Validation Guide: `016-video-media`

## Automated Validation Commands

1. **Unit, Security & Layout Tests**:
   ```bash
   swift test
   ```
   Verify:
   - `VideoMagicByteSniffer` accepts valid `isom`/`mp42`/`qt  `/`M4V ` headers, rejects disguised SVG/HTML/PDF and `heic`/`avif` image brands.
   - `DirectoryEnumerator.videoExtensions` stays separate from `candidateExtensions` (`ZipArchiveReader` ignores `.mp4` inside `.zip`/`.cbz`).
   - `AppSettings` legacy JSON falls back to `videoAutoplayEnabled = true`, `videoMutedByDefault = true`, `videoLoopEnabled = true`.
   - `⌘O` archive routing helper dispatches `.zip`/`.cbz` to `openArchive`.
   - `Space` toggles play/pause for video entries and slideshow for image entries.

2. **Sanitizers, Packaging, Launch Services E2E & Governance**:
   ```bash
   swift test --scratch-path .build-tsan --sanitize=thread
   swift test --scratch-path .build-asan --sanitize=address
   packaging/macos/package-macos.sh
   packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app
   packaging/verify/launch-check.sh dist/ImageViewer.app packaging/verify/reference.png /tmp/launch-016.json
   python3 packaging/verify/e2e-acceptance-check.py /tmp/launch-016.json
   python3 -m unittest packaging/verify/test_verify_repo_governance.py
   python3 packaging/verify/verify-repo-governance.py
   ```

## Manual Verification Disclosure (Principle VI)
- Interactive video audio/visual playback, live scrubbing, fullscreen floating controls, and real H.264/HEVC `.mp4`/`.mov`/`.m4v` files require manual desktop verification.
