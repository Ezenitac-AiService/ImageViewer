# Phase 0 Research: HDR/EDR Presentation & Extended Formats (`014-hdr-and-extended-formats`)

**Date**: 2026-12-21

## Key Evidence-Based Decisions

1. **Empirical `ImageIO` Support (`macOS 27.3` Host Probe, `Q1: A`)**
   - Direct probe via `CGImageSourceCopyTypeIdentifiers()`: `public.jpeg-xl` (`true`), `com.ilm.openexr-image` (`true`), `com.adobe.photoshop-image` (`true`), `com.microsoft.dds` (`true`), `public.radiance` (`true`).
   - `.pcx` remains `Unavailable` (not supported by Apple `ImageIO`; zero external packages).
   - `FormatAllowlist.allowedUTIs` intersects dynamically with `CGImageSourceCopyTypeIdentifiers()` at runtime so older `macOS 15.x` builds fail closed cleanly.

2. **HDR / Extended Dynamic Range (EDR) (`Q2: A`, `H1`)**
   - macOS EDR rendering requires all 3 conditions simultaneously:
     1. `CAMetalLayer.wantsExtendedDynamicRangeContent = true`
     2. `.rgba16Float` pixel format
     3. Extended linear color space (`CGColorSpace.extendedLinearDisplayP3` / `CGColorSpace.extendedLinearSRGB`)
   - Only enable when `hdrDisplayEnabled == true`, active `NSScreen.maximumExtendedDynamicRangeColorComponentValue > 1.0`, and frame fits strictly within `<= 512 MB`.

3. **Magic Byte Signatures (`H2`, `H3`)**
   - Reject scriptable/document payloads (`<svg`, `<?xml`, `%pdf-`, `%!ps`, `<!doctype html`, `<html`, `push graphic-context`) **first**.
   - `JXL`: `FF 0A` codestream OR `00 00 00 0C 4A 58 4C 20 0D 0A 87 0A` ISOBMFF container.
   - `EXR`: `76 2F 31 01`.
   - `PSD`: `38 42 50 53` (`8BPS`).
   - `DDS`: `44 44 53 20` (`DDS `).
   - `HDR`: case-sensitive ASCII `#?RADIANCE` or `#?RGBE`.
