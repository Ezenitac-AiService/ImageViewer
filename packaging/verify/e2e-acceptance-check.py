#!/usr/bin/env python3
"""Checks the records that launch-check.sh writes (Constitution "Launch Verification Gate", 019 T164).

A record passes only when a window was on screen, a picture was shown, and the app ended cleanly, all three. What needs a person,
such as VoiceOver, is no part of it.
"""

from __future__ import annotations

import pathlib
import sys

import release_parts as parts


def verify_record(path: pathlib.Path) -> list[str]:
    try:
        return [f"{path}: {problem}" for problem in parts.launch_problems(parts.read_json(path))]
    except parts.Refused as error:
        return [str(error)]


def main() -> int:
    if len(sys.argv) < 2:
        print("Usage: e2e-acceptance-check.py <launch-verification.json> [...]", file=sys.stderr)
        return 2
    errors = [error for name in sys.argv[1:] for error in verify_record(pathlib.Path(name))]
    for error in errors:
        print(f"FAIL: {error}", file=sys.stderr)
    if not errors:
        print("OK: a window, a picture, and a clean end.")
    return 1 if errors else 0


if __name__ == "__main__":
    raise SystemExit(main())
