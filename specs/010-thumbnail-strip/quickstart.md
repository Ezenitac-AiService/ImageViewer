# Quickstart & Validation Guide: `010-thumbnail-strip`

**Feature**: `010-thumbnail-strip` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## Validation Steps

### 1. Core, Cache, XPC & Layout Tests (`Swift Testing`)
```bash
swift test
swift test --scratch-path .build-tsan --sanitize=thread
swift test --scratch-path .build-asan --sanitize=address
```
Expected: All unit, LRU (`<= 64` entries / `<= 16 MB`), `AppSettings` backward-compatibility (`alwaysShow` fallback), idle prefetch local-only gating (`nil`/`false` → OFF), fault-isolation, `DecoderXPCInterface.make()` thumbnail `IOSurface` allowlist, and `NSHostingView` layout-bounds tests (landscape `1280 pt` & narrow portrait `640 pt`) pass with zero races/memory errors.

### 2. Packaging, Inside-Out Signing, Entitlements & `otool -L`
```bash
packaging/macos/package-macos.sh
packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app
```

### 3. Governance & Bilingual Parity
```bash
python3 -m unittest packaging/verify/test_verify_repo_governance.py
python3 packaging/verify/verify-repo-governance.py
```

### 4. Launch Services E2E Check
```bash
packaging/verify/launch-check.sh dist/ImageViewer.app packaging/verify/reference.png /tmp/launch-010.json
python3 packaging/verify/e2e-acceptance-check.py /tmp/launch-010.json
```
