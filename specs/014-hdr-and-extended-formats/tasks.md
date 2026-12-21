---

description: "Actionable TDD-ordered task list for 014-hdr-and-extended-formats"
---

# Tasks: HDR/EDR Presentation & Extended Formats (`014-hdr-and-extended-formats`)

**Input**: Design documents from `specs/014-hdr-and-extended-formats/`

**Prerequisites**: `plan.md`, `spec.md`, `research.md`, `data-model.md`, `contracts/hdr-format-contracts.md`, `quickstart.md`, Constitution `v4.3.1`

**Tests**: **MANDATORY** per Constitution Principle III (Red-Green-Refactor TDD).

---

## Phase 1: Core Formats, Dynamic Allowlist, Magic Bytes & HDR Policy (TDD)

### Tests (Red — Write First)

- [X] T001 [P] Write unit and negative security tests for `JXL`/`EXR`/`PSD`/`DDS`/`HDR` magic bytes (`H2`, `H3`), spoof rejection, `FormatAllowlist.supportedUTIs(availableSystemUTIs:)` dynamic intersection, `HDRDisplayPolicy`, and `AppSettings.hdrDisplayEnabled` legacy fallback (`true`) in `Tests/ImageViewerCoreTests/Security/ExtendedFormatsAndHDRTests.swift`

### Implementation (Green)

- [X] T002 [P] Add `jxl`, `exr`, `psd`, `dds`, `hdr` cases to `ImageFormat` and `HDRDisplayPolicy` helper in `Sources/ImageViewerCore/Domain/CoreTypes.swift`
- [X] T003 Intersect `FormatAllowlist.allowedUTIs` dynamically with `CGImageSourceCopyTypeIdentifiers()` in `Sources/ImageViewerCore/Security/FormatAllowlist.swift` (depends on T002)
- [X] T004 Add authentic `JXL`, `EXR`, `PSD`, `DDS`, `HDR` signatures (scriptable rejection first, `H2`, `H3`) in `Sources/ImageViewerCore/Security/MagicByteSniffer.swift` (depends on T002)
- [X] T005 Add `jxl`, `exr`, `psd`, `dds`, `hdr` to `DirectoryEnumerator.candidateExtensions` in `Sources/ImageViewerCore/Session/DirectoryEnumerator.swift`
- [X] T006 Add backward-compatible optional `hdrDisplayEnabled: Bool` (default `true`, `schemaVersion = 1`) in `Sources/ImageViewerCore/Persistence/SettingsStore.swift`

---

## Phase 2: Metal EDR Integration, `Info.plist.in`, UI & Localization (Priority: P1)

- [X] T007 Update `MetalImageRenderer` to activate `wantsExtendedDynamicRangeContent = true` + `.rgba16Float` + `extendedLinearDisplayP3` / `extendedLinearSRGB` together (`H1`) when `HDRDisplayPolicy.shouldEnableEDR(...)` is `true`, and thread `hdrDisplayEnabled` through `ImageCanvasView.swift`
- [X] T008 Wire HDR toggle menu command, `SettingsView` checkbox, and `Info.plist.in` 5 extended UTIs (`Alternate`) in `Sources/ImageViewerMacApp/App/ImageViewerApp.swift` and `packaging/macos/Info.plist.in`
- [X] T009 [P] Add synchronized `ko`/`en` keys (`menu.hdrDisplay`, `settings.hdrDisplay`) in `Sources/ImageViewerMacApp/Resources/ko.lproj/Localizable.strings` and `Sources/ImageViewerMacApp/Resources/en.lproj/Localizable.strings`

---

## Phase 3: Full Verification & Release Readiness

- [X] T010 Run `swift test`, isolated `--scratch-path .build-tsan --sanitize=thread`, and `--scratch-path .build-asan --sanitize=address` (`SC-001`–`SC-004`)
- [X] T011 Run `packaging/macos/package-macos.sh`, `packaging/verify/assert-macos-bundle.sh dist/ImageViewer.app`, `launch-check.sh`, `e2e-acceptance-check.py`, and `verify-repo-governance.py`
- [X] T012 Update `docs/CAPABILITIES.md` and `docs/CAPABILITIES.en.md` to promote `JXL`/`EXR`/`PSD`/`DDS`/`HDR` + HDR/EDR (`Core` / `Extended`) and keep `PCX` `Unavailable`
