# Implementation Plan: Two-Page Spread View

**Branch**: `020-two-page-spread-view` | **Date**: 2026-12-26 | **Spec**: [spec.md](./spec.md)
**Input**: Feature specification from `/specs/020-two-page-spread-view/spec.md`

## Summary

Add a two-page spread reading view for wide viewports supporting all four combinations of Reading Direction (`LTR` / `RTL`) × Page Pairing Offset (`Odd + Even` / `Shifted Even + Odd`), plus a third automatic mode (`Auto When Wide`, threshold `viewportWidth / viewportHeight >= 1.2`). The design keeps `Single Page` as the default, introduces a pure deterministic `SpreadPlanner` in `ImageViewerCore`, reuses the existing sandboxed XPC decoder / `IOSurface` validation / bounded `LRUDecodedCache` (`<= 8` entries), stores spread options per window/tab in `SessionViewOptions` with backward-compatible `AppSettings` JSON defaults, and unifies directional navigation (`←`/`→`/edge clicks/horizontal wheel follow reading direction; `↑`/`↓` at fit zoom and vertical wheel stay consistent regardless of direction).

## Technical Context

**Language/Version**: Swift 6 (`-swift-version 6`, `swift-tools-version: 6.4`, strict concurrency checking)
**Primary Dependencies**: Apple system frameworks only — SwiftUI, AppKit, CoreGraphics, ImageIO, Metal/MetalKit (no external Swift packages)
**Storage**: Atomic validated JSON `AppSettings` inside App Sandbox Application Support (`<= 64 KB`, no `UserDefaults`) + in-memory per-window/tab `SessionViewOptions`
**Testing**: Swift Testing (`import Testing`) + `ContinuousClock`, `NSHostingView` layout-bounds checks, isolated TSan/ASan runs
**Target Platform**: macOS (`Package.swift` `.macOS(.v27)` toolchain; App Sandbox + Hardened Runtime)
**Project Type**: Native macOS desktop application (`ImageViewerCore` library + `ImageViewerMacApp` executable + `ImageViewerDecoderService` XPC helper)
**Performance Goals**: Spread toggle/direction swap `<= 100 ms` when cached (SC-003); zero idle GPU loop (on-demand rendering preserved); bounded decoded cache `<= 8` entries
**Constraints**: Zero new entitlements; zero in-process unrestricted image decoding; zero test-only bypass flags; complete `ko`/`en` localization and VoiceOver parity; zero skipped tests
**Scale/Scope**: Single-image reading canvas only (browser grid/waterfall/justified modes unchanged); no custom gutter presets, independent per-page zoom/pan, or merged-spread export in v1

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle | Status | Verification / Compliance Note |
|-----------|--------|-------------------------------|
| I. Korean Communication & GitHub Docs | PASS | User-facing summaries and commits in Korean; no root `*.md` GitHub docs modified unless release notes updated later |
| II. English-First Specs & Code | PASS | All `specs/020-two-page-spread-view/` artifacts and new Swift symbols/comments in English; UI strings localized in both `ko` and `en` + VoiceOver |
| III. Test-Driven Development (NON-NEGOTIABLE) | PASS | `SpreadPlanner`, `EdgeClickZone`, `WheelInputRouter`, `SessionViewOptions`, `AppSettings`, `MenuShortcutUniquenessTests`, `LocalizationParityTests`, and `NSHostingView` layout bounds will have failing tests written before implementation |
| IV. Zero Hardcoding / Mocking / Bypass | PASS | Pure deterministic value types and domain logic; no mocks, no `#if DEBUG` bypasses; Swift 6 `Sendable` / `@MainActor` isolation throughout |
| V. Evidence-Based Research & Verification | PASS | Existing codebase touchpoints (`SessionViewOptions`, `LRUDecodedCache`, `ShortcutGate`, `EdgeClickZone`, `WheelInputRouter`, `ViewerCommands`, `ImageViewerApp`) directly inspected and cited in `research.md` |
| VI. Skeptical Verification & Fallibility | PASS | Edge cases explicitly modeled (stale async decode generation check, animated `frameCount > 1` solo, wide merged spread solo + resume pairing, video solo, odd counts, single-file mode, resize transitions) |
| VII. Zero Trust Security | PASS | Reuses standalone sandboxed XPC decoder, `IOSurface` validation, format allowlist, and bounded `<= 64 KB` JSON settings; zero new entitlements or attack surface |

**Post-design re-check**: PASS — No principle violations or waivers required.

## Project Structure

### Documentation (this feature)

```text
specs/020-two-page-spread-view/
├── plan.md                                # This file
├── research.md                            # Phase 0 architectural & heuristic decisions
├── data-model.md                          # Phase 1 domain entities, validation, state transitions
├── quickstart.md                          # Phase 1 runnable validation scenarios
├── contracts/
│   └── spread-layout-contract.md          # Pure planner, navigation, rendering & persistence contracts
└── checklists/
    └── requirements.md                    # Spec quality checklist (16/16 passing)
```

### Source Code (repository root)

```text
Sources/ImageViewerCore/
├── Domain/
│   └── PageSpread.swift                   # NEW: PageLayoutMode, ReadingDirection, SpreadPairingOffset,
│                                          #      SpreadItemDescriptor, PageSpread, SpreadPlanner
├── Input/
│   ├── EdgeClickZone.swift                # UPDATE: RTL-aware readingDirection overload/parameter
│   └── WheelInputRouter.swift             # UPDATE: horizontal scroll delta routing by readingDirection
├── Persistence/
│   └── SettingsStore.swift                # UPDATE: 3 new AppSettings fields with decodeIfPresent defaults
└── Session/
    └── SessionViewOptions.swift           # UPDATE: per-window/tab spread options overlay & adopt

Sources/ImageViewerMacApp/
├── App/
│   ├── GallerySettingsSection.swift       # UPDATE: SpreadSettingsSection in Settings
│   ├── ImageViewerApp.swift               # UPDATE: spread state, secondary decode, SpreadCanvasView wiring,
│   │                                      #         page indicator, VoiceOver announcements
│   └── ViewerCommands.swift               # UPDATE: View -> Page Spread submenu, directional ←/→, vertical ↑/↓
├── Rendering/
│   └── SpreadCanvasView.swift             # NEW: Side-by-side paired spread layout wrapping two ImageCanvasViews
│                                          #      with unified fit scaling, zoom/pan/rotation & edge-click overlay
└── Resources/
    ├── en.lproj/Localizable.strings       # UPDATE: English spread labels, hints & VoiceOver strings
    └── ko.lproj/Localizable.strings       # UPDATE: Korean spread labels, hints & VoiceOver strings

Tests/
├── ImageViewerCoreTests/
│   ├── Domain/
│   │   └── SpreadPlannerTests.swift       # NEW: All 4 cases, odd/even, cover, wide-spread resume, animated/video solo
│   ├── Input/
│   │   ├── EdgeClickZoneSpreadTests.swift # NEW: LTR vs RTL outer edge flip
│   │   └── WheelInputSpreadTests.swift    # NEW: Vertical consistent vs horizontal direction-aware wheel
│   └── Persistence/
│       └── SpreadSettingsTests.swift      # NEW: Round-trip & legacy JSON fallback defaults
└── ImageViewerMacAppTests/
    ├── SpreadFlowTests.swift              # NEW: Tab isolation, shift pairing, arrow nav, generation race safety
    ├── SpreadSettingsLayoutTests.swift    # NEW: NSHostingView fittingSize / no-clipping check
    ├── MenuShortcutUniquenessTests.swift  # EXISTING: Re-run to verify new shortcut uniqueness
    └── LocalizationParityTests.swift      # EXISTING: Re-run to verify ko/en key parity
```

**Structure Decision**: Follow the existing `ImageViewerCore` (pure Swift 6 domain logic, zero AppKit/UI dependencies) + `ImageViewerMacApp` (AppKit/SwiftUI views, commands, XPC client orchestration) split. All spread math and navigation rules live in `ImageViewerCore` so they are 100% headlessly unit-testable.

## Complexity Tracking

No Constitution violations requiring justification.
