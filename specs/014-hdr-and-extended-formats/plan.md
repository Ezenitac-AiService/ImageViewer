# Implementation Plan: HDR/EDR Presentation & Extended Formats (`014-hdr-and-extended-formats`)

**Branch**: `014-hdr-and-extended-formats` | **Date**: 2026-12-21 | **Spec**: [spec.md](./spec.md)

## Summary

Add **HDR / EDR display toggle** (default `true`, enabling `wantsExtendedDynamicRangeContent` + `.rgba16Float` + `extendedLinearDisplayP3`/`extendedLinearSRGB` together when screen EDR > `1.0`, `H1`) and promote the 5 empirically verified zero-dependency native Apple `ImageIO` extended formats (**`JXL`**, **`EXR`**, **`PSD`**, **`DDS`**, **`HDR/Radiance`**) with dynamic `CGImageSourceCopyTypeIdentifiers()` allowlist intersection, authentic magic byte sniffing (`H2`, `H3`), and `Info.plist.in` `Alternate` registration.

## Technical Context

**Language/Version**: Swift 6 (`swift-tools-version: 6.0`, strict concurrency; Apple Silicon `arm64`, `macOS 15.0+` only)

**Primary Dependencies**: Zero external Swift packages (Apple system frameworks only)

**Storage**: Backward-compatible `AppSettings` (`schemaVersion = 1`) adding optional `hdrDisplayEnabled: Bool` (default `true`)

**Testing**: `Swift Testing`, isolated `--scratch-path .build-tsan` / `.build-asan`, `assert-macos-bundle.sh`, `launch-check.sh`, `verify-repo-governance.py`

## Constitution Check (`v4.3.1`)

| Principle | Status | Notes |
|-----------|--------|-------|
| I–VIII | PASS | Zero external deps, `DecoderService.xpc` isolation, `ko`/`en` 100% parity |

*Post-Design Re-Check*: **PASS**

## Project Structure

```text
Sources/
├── ImageViewerCore/
│   ├── Domain/CoreTypes.swift                   # Add jxl, exr, psd, dds, hdr + HDRDisplayPolicy
│   ├── Security/FormatAllowlist.swift           # Dynamic intersection with CGImageSourceCopyTypeIdentifiers()
│   ├── Security/MagicByteSniffer.swift          # Authentic JXL/EXR/PSD/DDS/HDR signatures (H2, H3)
│   ├── Session/DirectoryEnumerator.swift        # Add jxl, exr, psd, dds, hdr extensions
│   └── Persistence/SettingsStore.swift          # Optional hdrDisplayEnabled (default true)
└── ImageViewerMacApp/
    ├── Rendering/MetalImageRenderer.swift       # H1 3-part EDR activation & SDR fallback
    ├── Rendering/ImageCanvasView.swift          # Thread hdrDisplayEnabled into renderer
    ├── App/ImageViewerApp.swift                 # HDR toggle command + Settings checkbox
    └── Resources/{ko,en}.lproj/Localizable.strings

packaging/macos/Info.plist.in                    # Add 5 extended UTIs as Alternate viewers
Tests/ImageViewerCoreTests/Security/ExtendedFormatsAndHDRTests.swift
```

## Complexity Tracking

> Zero constitutional violations require exceptions.
