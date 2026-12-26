#!/usr/bin/env python3
"""Fill packaging/release-notes.md.in from Apple Silicon macOS launch-verification records.

Usage: render-release-notes.py <version> <records-dir> <output.md>

Reads `status` from `launch-verification-macos-27-arm64.json` produced by `launch-check.sh`
(the launch check of the development Mac).
"""

import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]


def load_records(directory: pathlib.Path) -> dict:
    records = {}
    for path in sorted(directory.glob("launch-verification-macos-*-arm64.json")):
        key = path.stem.removeprefix("launch-verification-")
        try:
            records[key] = json.loads(path.read_text(encoding="utf-8-sig"))
        except (OSError, json.JSONDecodeError) as err:
            records[key] = {"status": f"unreadable ({err.__class__.__name__})"}
    return records


def status_label(records: dict, key: str) -> str:
    record = records.get(key)
    if not record:
        return "not run (unverified)"
    raw = record.get("status", "missing")
    if raw == "pass":
        signing = record.get("signing_mode", "ad-hoc")
        return f"pass (Launch Services open -a, {signing}, pending clean-device check)"
    return f"NOT VERIFIED ({raw})"


def main() -> int:
    if len(sys.argv) != 4:
        print(__doc__)
        return 2
    version, records_dir, output = sys.argv[1], pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
    records = load_records(records_dir)
    signing = {record.get("signing_mode", "ad-hoc") for record in records.values()}
    if signing - {"ad-hoc"}:
        print(f"FAIL: release-notes.md.in and FIRST_LAUNCH describe an ad-hoc app, but the record says {sorted(signing)}. Correct them first.", file=sys.stderr)
        return 1
    fills = {
        "@VERSION@": version,
        "@MACOS_VERSION@": str((records.get("macos-27-arm64") or {}).get("os_version") or "unknown"),
        "@LAUNCH_STATUS@": status_label(records, "macos-27-arm64"),
    }
    text = (ROOT / "packaging" / "release-notes.md.in").read_text(encoding="utf-8")
    for key, value in fills.items():
        text = text.replace(key, value)
    output.write_text(text, encoding="utf-8")
    print(text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
