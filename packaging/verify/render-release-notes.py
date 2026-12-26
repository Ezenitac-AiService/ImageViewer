#!/usr/bin/env python3
"""Fill packaging/release-notes.md.in from the launch records of the checked Macs (019 T133, T148).

Usage: render-release-notes.py <version> <records-dir> <output.md>

Each Mac has a record of its own (release_parts.CHECKED_MACS), which release-check.py writes. Without one the notes say that this
Mac is not checked yet, as in the first draft, or that it was not checked, once the records that a release needs are there. Only a record that proves every part reads as passed.
"""

import pathlib
import re
import sys

import release_parts as parts

ROOT = pathlib.Path(__file__).resolve().parents[2]
SIGNING = {"ad-hoc"}


def status(directory: pathlib.Path, model: str, name: str) -> str:
    path = directory / name
    if not path.exists():
        needed = [file for mac, (_, file) in parts.CHECKED_MACS.items() if mac != parts.NOT_REQUIRED]
        if model == parts.NOT_REQUIRED and all((directory / file).exists() for file in needed):
            return "확인하지 않음 / not checked"
        return "아직 확인하지 않음 / not checked yet"
    try:
        record = parts.read_json(path)
    except parts.Refused:
        return "NOT VERIFIED (unreadable record)"
    if parts.launch_problems(record) or record["mac_model"] != model:
        return "NOT VERIFIED (failed or incomplete record)"
    return f"통과 / pass, macOS {record['os_version']} (창, 이미지, 정상 종료 / window, picture, clean end)"


def main() -> int:
    if len(sys.argv) != 4:
        print(__doc__)
        return 2
    version, directory, output = sys.argv[1], pathlib.Path(sys.argv[2]), pathlib.Path(sys.argv[3])
    if not re.fullmatch(parts.VERSION, version, re.ASCII):
        print("FAIL: this is no version of a release", file=sys.stderr)
        return 1
    for _, name in parts.CHECKED_MACS.values():
        try:
            record = parts.read_json(directory / name)
        except parts.Refused:
            continue
        if isinstance(record, dict) and str(record.get("signing_mode", "ad-hoc")) not in SIGNING:
            print("FAIL: release-notes.md.in and FIRST_LAUNCH describe an ad-hoc app, but a record says something else. Correct them first.", file=sys.stderr)
            return 1
    checks = "\n".join(f"  - {title}: `{status(directory, model, name)}`" for model, (title, name) in parts.CHECKED_MACS.items())
    fills = {"@VERSION@": version, "@LAUNCH_CHECKS@": checks}
    text = (ROOT / "packaging" / "release-notes.md.in").read_text(encoding="utf-8")
    # In one pass, so that no value is filled in itself.
    text = re.sub("|".join(fills), lambda match: fills[match.group()], text)
    output.write_text(text, encoding="utf-8")
    print(text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
