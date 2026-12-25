# Quickstart Validation Guide: Two-Page Spread View

**Feature**: `020-two-page-spread-view`
**Date**: 2026-12-26

## Prerequisites

- macOS with Swift 6.4 toolchain (`swift --version`).
- Repository checked out on branch `020-two-page-spread-view`.

## 1. Run Unit & Layout-Bounds Tests

```bash
swift test --filter SpreadPlannerTests
swift test --filter EdgeClickZoneSpreadTests
swift test --filter WheelInputSpreadTests
swift test --filter SpreadSettingsTests
swift test --filter SpreadFlowTests
swift test --filter SpreadSettingsLayoutTests
swift test --filter MenuShortcutUniquenessTests
swift test --filter LocalizationParityTests
```

Expected: All tests pass with zero skipped or disabled tests.

## 2. Full Suite & Isolated Sanitizer Checks (Per Constitution Principle III)

```bash
swift test
swift test --sanitize=thread --scratch-path .build-tsan
swift test --sanitize=address --scratch-path .build-asan
```

Expected: Zero failures, zero data races, zero address errors.

## 3. Manual / Packaged-App Verification (Disposable Fixtures)

Prepare a disposable folder with numbered portrait images (`01.png`–`07.png`), one wide landscape image (`04_wide.png`), and one animated GIF (`05_anim.gif`).

1. **Verify all 4 combinations** on a wide window (`width / height >= 1.2`):
   - LTR + Odd+Even: `[1 | 2]`, `[3 | 4]`, `[5 | 6]`
   - LTR + Shifted Even+Odd: `[1]` (cover), `[2 | 3]`, `[4 | 5]`
   - RTL + Odd+Even: `[2 | 1]`, `[4 | 3]`, `[6 | 5]`
   - RTL + Shifted Even+Odd: `[1]` (cover), `[3 | 2]`, `[5 | 4]`
2. **Verify navigation rules**:
   - In LTR: `←` / left edge = previous spread, `→` / right edge = next spread.
   - In RTL: `←` / left edge = next spread, `→` / right edge = previous spread.
   - At fit zoom in both LTR and RTL: `↑` / vertical wheel up = previous, `↓` / vertical wheel down = next.
   - Press `⌥⌘P` (`Shift Page Pairing`): anchor page stays visible while pairing shifts by 1.
3. **Verify Auto When Wide resize**:
   - Enable `Auto When Wide`, resize window below `1.2` aspect ratio → collapses to single page keeping anchor visible.
   - Resize above `1.2` → restores paired spread.
4. **Verify solo fallbacks**:
   - Navigate across `04_wide.png` → displayed alone, subsequent portrait pages resume pairing cleanly.
   - Navigate across `05_anim.gif` → displayed alone.
5. **Verify tab isolation, localization & VoiceOver**:
   - Open two tabs; switch Tab A to RTL Shifted while Tab B stays Single Page.
   - Switch language between `ko` and `en` in Settings and confirm no clipping or missing keys.
   - Confirm status indicator shows `1–2 / 7` (LTR), `2–1 / 7` (RTL), or `1 / 7` (solo).

## References

- [Data Model](./data-model.md)
- [Contracts](./contracts/spread-layout-contract.md)
- [Research Decisions](./research.md)
