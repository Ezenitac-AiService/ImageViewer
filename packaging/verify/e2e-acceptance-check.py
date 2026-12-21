#!/usr/bin/env python3
"""TCC-free E2E & acceptance record verifier (Constitution v4.1.0, R4-01).

Validates launch-verification JSON records emitted by `launch-check.sh` without
relying on headless-blocked kTCCServiceAccessibility (`AXUIElement`/AppleScript).
Interactive VoiceOver/AXUIElement/XCUITest checks are executed on clean Mac devices.
"""

from __future__ import annotations

import json
import pathlib
import sys


def verify_record(path: pathlib.Path) -> list[str]:
    errors: list[str] = []
    if not path.exists():
        return [f"Missing launch verification record: {path}"]
    data = json.loads(path.read_text(encoding="utf-8"))
    if data.get("arch") != "arm64":
        errors.append(f"Expected arm64 arch in {path}, got {data.get('arch')}")
    if data.get("launch_method") != "launch_services_open_a":
        errors.append(f"Expected launch_services_open_a in {path}")
    if data.get("window_onscreen") is not True:
        errors.append(f"Expected window_onscreen=true in {path}")
    if data.get("status") != "pass":
        errors.append(f"Expected status=pass in {path}, got {data.get('status')}")
    return errors


def main() -> int:
    if len(sys.argv) < 2:
        print("Usage: e2e-acceptance-check.py <launch-verification.json> [...]", file=sys.stderr)
        return 2
    all_errors: list[str] = []
    for arg in sys.argv[1:]:
        all_errors.extend(verify_record(pathlib.Path(arg)))
    if all_errors:
        for err in all_errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1
    print("OK: TCC-free E2E Launch Services acceptance checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
