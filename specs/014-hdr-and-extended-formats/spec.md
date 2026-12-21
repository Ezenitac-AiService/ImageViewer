# Feature Specification: HDR/EDR Presentation & Extended `ImageIO` Formats

**Feature Branch**: `014-hdr-and-extended-formats`

**Created**: 2026-12-21

**Status**: Draft

**Input**: Step 3 of the approved 5-stage macOS-native roadmap (`main` @ `71a9e30`, Constitution `v4.3.1`). Deliver enhanced **HDR / Extended Dynamic Range (EDR)** image presentation on capable Apple Silicon displays and staged, zero-dependency promotion of native Apple `ImageIO` extended formats (**`JXL`**, **`EXR`**, **`PSD`**, **`DDS`**, **`HDR/Radiance`**), verified empirically on `macOS 15+` / `27.3`.

## Clarifications

### Session 2026-12-21

- Q1: Which extended formats should be promoted in `014`? → A: **All 5 verified native `ImageIO` formats (`JXL`, `EXR`, `PSD`, `DDS`, `HDR`) (Option A)**, dynamically intersected with `CGImageSourceCopyTypeIdentifiers()` in `FormatAllowlist` so older `macOS 15` builds fail closed safely.
- Q2: What should the default value for HDR / EDR mode be? → A: **`true` (enabled by default, Option A)**; activates `wantsExtendedDynamicRangeContent` only on EDR-capable displays (`maximumExtendedDynamicRangeColorComponentValue > 1.0`).

## Empirical Evidence (`macOS 27.3` Host Probe)

Direct `CGImageSourceCopyTypeIdentifiers()` check confirmed native Apple `ImageIO` support (zero external packages):
- `public.jpeg-xl` (`.jxl`) → `true`
- `com.ilm.openexr-image` (`.exr`) → `true`
- `com.adobe.photoshop-image` (`.psd`) → `true`
- `com.microsoft.dds` (`.dds`) → `true`
- `public.radiance` (`.hdr`) → `true`

## User Scenarios & Testing *(mandatory)*

### User Story 1 - HDR / Extended Dynamic Range (EDR) Viewing Toggle (Priority: P1)

As a macOS user viewing HDR photos (`AVIF`/`HEIC`/`JXL`/`EXR` with HDR headroom) on an XDR/EDR-capable display, I want the viewer to render HDR highlights accurately when **HDR (EDR)** mode is enabled, and fall back gracefully to SDR tone-mapping on standard displays or when disabled.

**Why this priority**: Matches modern macOS viewer expectations (`Preview`, `Safari`, `FlowVision`) on Apple Silicon displays.

**Independent Test**: Toggle HDR (EDR) mode in View menu / Settings, verify `CAMetalLayer.wantsExtendedDynamicRangeContent` and pixel format (`rgba16Float`) respond cleanly, verify SDR fallback leaves standard 8-bit images unchanged, and confirm preference persists atomically (`schemaVersion = 1`).

**Acceptance Scenarios**:

1. **Given** an HDR image is displayed on an EDR-capable screen and HDR mode is enabled (default `true`), **When** rendering via Metal, **Then** the layer enables `wantsExtendedDynamicRangeContent` with linear-light `rgba16Float` / `Display P3` / extended color space within `<= 512 MB`.
2. **Given** the user toggles HDR mode off or uses a non-HDR display, **When** rendering, **Then** the viewer disables EDR cleanly with zero clipping, flicker, or crash.
3. **Given** the user restarts the app, **When** `settings.json` loads, **Then** the saved HDR preference is restored safely (legacy JSON defaults to `true`).

---

### User Story 2 - Zero-Dependency Extended Format Support (`JXL`, `EXR`, `PSD`, `DDS`, `HDR`) (Priority: P1)

As a photographer, artist, or developer opening `.jxl`, `.exr`, `.psd`, `.dds`, or `.hdr` files, I want ImageViewer to open them natively inside the isolated `DecoderService.xpc` sandbox without installing external libraries or converters.

**Why this priority**: Expands real-world format coverage using Apple's built-in `ImageIO` codecs while keeping zero external Swift packages.

**Independent Test**: Open fixtures (or sniff magic headers) for `JXL`, `EXR`, `PSD`, `DDS`, and `HDR` in `MagicByteSniffer`, `FormatAllowlist`, `DirectoryEnumerator`, and `ZipArchiveReader`; verify allowlist intersects dynamically with `CGImageSourceCopyTypeIdentifiers()` so unsupported OS builds fail closed cleanly.

**Acceptance Scenarios**:

1. **Given** a valid `.jxl`, `.exr`, `.psd`, `.dds`, or `.hdr` image, **When** opened via File Open, drag-and-drop, folder, or `.zip`/`.cbz`, **Then** it is recognized by magic bytes and concrete leaf UTI and decoded inside `DecoderService.xpc` (`64`-byte aligned `IOSurface`, `<= 512 MB` cap).
2. **Given** a host OS lacks one of the extended UTIs, **When** `FormatAllowlist.concreteLeafUTIs` builds its allowlist, **Then** it intersects dynamically with `CGImageSourceCopyTypeIdentifiers()` so startup never fails and unsupported files fail closed safely.
3. **Given** a disguised scriptable file (`SVG`, `PDF`, `HTML`, `MVG`) renamed to `.jxl`/`.exr`/`.psd`/`.dds`/`.hdr`, **When** opened, **Then** `MagicByteSniffer` rejects it before `ImageIO` runs.

---

### Edge Cases

- **Headless / non-EDR displays**: `wantsExtendedDynamicRangeContent` only enables when both user preference is `true` and the active display/Metal device supports EDR (`maximumExtendedDynamicRangeColorComponentValue > 1.0`).
- **High bit-depth / huge `EXR`/`PSD` memory bombs**: `SurfacePixelFormat.recommended` stays strictly `<= 512 MB` (falling back to `rgb10a2Packed` or `bgra8` when `rgba16Float` would exceed `512 MB`).
- **Multi-layer `PSD` flattened preview**: `ImageIO` reads the flattened composite image safely inside `DecoderService.xpc`.
- **Single-source-of-truth `Info.plist.in`**: Register `public.jpeg-xl`, `com.ilm.openexr-image`, `com.adobe.photoshop-image`, `com.microsoft.dds`, and `public.radiance` as `Alternate` viewer UTIs alongside existing raster formats.
- **No `PCX` in `014`**: `.pcx` is not natively decoded by Apple `ImageIO` — stays `Unavailable` (zero external dependencies).
- **Bilingual parity**: All new HDR labels and format capability rows maintain `100%` `ko`/`en` parity.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: Users MUST be able to toggle **HDR (EDR) Display** mode (default **`true`**) in the View menu and Settings, persisted atomically in `AppSettings` (`schemaVersion = 1`, legacy JSON defaults to `true`).
- **FR-002**: `MetalImageRenderer` MUST enable **`wantsExtendedDynamicRangeContent = true` + `.rgba16Float` pixel format + extended linear color space (`extendedLinearDisplayP3` / `extendedLinearSRGB`) together** only when HDR mode is enabled, the current screen reports EDR capability (`maximumExtendedDynamicRangeColorComponentValue > 1.0`), and the decoded frame uses `.rgba16Float`, falling back cleanly to SDR otherwise and staying strictly within `<= 512 MB` (`H1`).
- **FR-003**: `ImageFormat`, `FormatAllowlist`, `MagicByteSniffer`, `DirectoryEnumerator`, and `Info.plist.in` MUST add **`JXL`**, **`EXR`**, **`PSD`**, **`DDS`**, and **`HDR/Radiance`** as **concrete leaf UTIs** intersected dynamically with `CGImageSourceCopyTypeIdentifiers()`.
- **FR-004**: `MagicByteSniffer` MUST reject scriptable/document payloads first (`H2`) and then verify authentic magic byte signatures for `JXL` (`FF 0A` codestream / `00 00 00 0C 4A 58 4C 20 0D 0A 87 0A` container), `EXR` (`76 2F 31 01`), `PSD` (`38 42 50 53`), `DDS` (`44 44 53 20`), and `HDR` (case-sensitive ASCII `#?RADIANCE` / `#?RGBE`, `H3`).
- **FR-005**: Extended formats MUST decode strictly inside `DecoderService.xpc` (`64`-byte aligned `IOSurface`, `effectiveCS` RGB/`sRGB` fallback, `0` same-file retries).
- **FR-006**: All new UI strings, capability docs (`docs/CAPABILITIES*.md`), and release checks MUST maintain `100%` `ko`/`en` parity, zero external packages, TDD, passing isolated `TSan`/`ASan`, bundle/entitlement verification, Launch Services E2E, and Constitution `v4.3.1`.

### Key Entities

- **Extended Image Formats**: `ImageFormat.jxl`, `.exr`, `.psd`, `.dds`, `.hdr`.
- **AppSettings.hdrDisplayEnabled**: Optional boolean (default `true`, `schemaVersion = 1`).

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: HDR/EDR toggle updates `MetalImageRenderer` cleanly and persists across launches (`legacy JSON → true`).
- **SC-002**: 100% of authentic `JXL`/`EXR`/`PSD`/`DDS`/`HDR` magic header tests pass and 100% of disguised scriptable payloads fail closed.
- **SC-003**: All `014` additions stay strictly within `<= 512 MB`, zero external packages, and `DecoderService.xpc` zero-write sandbox.
- **SC-004**: `swift test`, isolated `TSan`/`ASan`, bundle/entitlement checks, Launch Services E2E, and `ko`/`en` governance checks all pass cleanly.

## Assumptions

- Built on top of merged `main` @ `71a9e30` (`013-waterfall-and-folder-nav`, Constitution `v4.3.1`).
- `.pcx` remains `Unavailable` (not supported by Apple `ImageIO`).
- Remaining planned milestones stay out of scope for `014`: Step 4 (`015-finder-organize-and-tags`), Step 5 (`016-video-media`).
