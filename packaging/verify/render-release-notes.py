#!/usr/bin/env python3
"""Fill packaging/release-notes.md.in from Apple Silicon macOS launch-verification records.

Usage: render-release-notes.py <version> <records-dir> <output.md>

Reads `status` from `launch-verification-macos-27-arm64.json` produced by `launch-check.sh`
(the launch check of the development Mac).
"""

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
MACS = {"Mac17,2": "MacBook Pro 14-inch (M5)", "Mac17,5": "MacBook Neo"}


def load_records(directory: pathlib.Path) -> dict:
    records = {}
    for path in sorted(directory.glob("launch-verification-macos-*-arm64.json")):
        key = path.stem.removeprefix("launch-verification-")
        try:
            found = json.loads(path.read_text(encoding="utf-8-sig"))
        except (OSError, ValueError):
            found = None
        records[key] = found if isinstance(found, dict) else {"status": "unreadable"}
    return records


def status_label(records: dict, key: str) -> str:
    record = records.get(key)
    if not record:
        return "not run (unverified)"
    raw = record.get("status", "missing")
    if raw == "pass":
        signing = record.get("signing_mode", "ad-hoc")
        return f"pass (Launch Services open -a, {signing}, pending clean-device check)"
    return f"NOT VERIFIED ({raw if raw in ('fail', 'missing', 'unreadable') else 'unknown status'})"


def main() -> int:
    if len(sys.argv) != 4:
        print(__doc__)
        return 2
    version, records_dir, output = sys.argv[1], pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
    records = load_records(records_dir)
    record = records.get("macos-27-arm64") or {}
    macos = str(record.get("os_version"))
    signing = {record.get("signing_mode", "ad-hoc") for record in records.values()}
    if signing - {"ad-hoc"}:
        print(f"FAIL: release-notes.md.in and FIRST_LAUNCH describe an ad-hoc app, but the record says {sorted(signing)}. Correct them first.", file=sys.stderr)
        return 1
    fills = {
        "@VERSION@": version,
        "@MACOS_VERSION@": macos if re.fullmatch(r"[0-9]+(?:\.[0-9]+){1,2}", macos) else "unknown",
        "@MAC@": MACS.get(str(record.get("mac_model")), "unknown Mac"),
        "@LAUNCH_STATUS@": status_label(records, "macos-27-arm64"),
    }
    text = (ROOT / "packaging" / "release-notes.md.in").read_text(encoding="utf-8")
    # In one pass, so that no value is filled in itself.
    text = re.sub("|".join(fills), lambda match: fills[match.group()], text)
    output.write_text(text, encoding="utf-8")
    print(text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
