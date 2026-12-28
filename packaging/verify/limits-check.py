#!/usr/bin/env python3
"""Checks the time and memory limits of this version on the Mac mini (M1), which decides about them, or on the MacBook Neo when it is
there (019 T119, T175, Constitution "Limits check").

    python3 packaging/verify/limits-check.py           all tests of the normal build, the timing tests alone, and the start of the packaged app
    python3 packaging/verify/limits-check.py memory    the memory of the running app and its helper, now and at most

It needs only the Command Line Tools. It uses the parts of local-check.py: every test runs once, a failed one is never
repeated, and no limit is wider than on the development Mac. Each run leaves a record of its own, also when it fails, and the record names its Mac.
While measuring, it keeps the display awake with `caffeinate -dimsu -w <pid>` without changing Mac settings; closing the lid,
locking the screen, or turning the display off manually is not covered.
"""

from __future__ import annotations

import argparse
import os
import pathlib
import platform
import re
import shutil
import subprocess
import sys
import time
from typing import Dict, List, Optional, Sequence, Set, Tuple

import release_parts as parts

RECORDS = pathlib.Path("specs/019-tabs-and-vision-tools/measurements")
PROCESSES = {"App": "ImageViewerMacApp", "Helper": "ImageViewerDecoderService", "Reader": "ImageViewerFileReaderService"}
BY_HAND = """
## In the packaged app (fill in)

Open `dist/ImageViewer.app`. Read the memory with `python3 packaging/verify/limits-check.py memory`.

| # | Do | Expect | Result |
|---|----|--------|--------|
| 1 | First of all: `⇧⌘E` on an image with text | "Preparing…" after `3 s`, a result within `60 s` (SC-005) | |
| 2 | `⇧⌘E` on a 12 MP image with text, then read the memory | The highest memory of the helper (R12, no limit) | |
| 3 | Show large photos: read the memory with one tab, then with 10 tabs 5 seconds after the last switch | At most `150 MB` more for the app (SC-003) | |
| 4 | With a text result visible open an empty folder, then an encrypted `.zip` | The old picture and the text are gone (T115) | |
| 5 | `⇧⌘K` on a code with a web address, "Open in Browser…", confirm | The page opens in the default browser (T117) | |
| 6 | `⇧⌘E` on an animated GIF | The frame stands still while the result is visible (T118) | |

Not checked:
"""


local = parts.load("local-check")


def name_of(mac: str) -> Optional[Tuple[str, str]]:
    """The title of this Mac and the beginning of the names of its records. Nothing for a Mac on which no limit is checked: the development
    Mac is faster, so a record of it would prove nothing."""
    title, record = parts.CHECKED_MACS.get(mac.split(", ")[0], ("", ""))
    slug = record[len("launch-verification-"):-len(".json")]
    return None if slug in ("", "macbook-pro-m5") else (title, slug)


def parse_foreground_apps(text: str) -> List[Tuple[str, str, int]]:
    """Foreground apps from `lsappinfo list` output as `(name, bundle_id, pid)` tuples."""
    headers = list(re.finditer(r'^\s*\d+\)\s+"([^"]+)"\s+ASN:', text, re.MULTILINE))
    apps: List[Tuple[str, str, int]] = []
    for index, header in enumerate(headers):
        end = headers[index + 1].start() if index + 1 < len(headers) else len(text)
        body = text[header.end():end]
        type_match = re.search(r'type="([^"]+)"', body)
        pid_match = re.search(r"\bpid\s*=\s*(\d+)", body)
        if not type_match or type_match.group(1) != "Foreground" or not pid_match:
            continue
        bundle_match = re.search(r'bundleID="([^"]+)"', body)
        apps.append((header.group(1), bundle_match.group(1) if bundle_match else "", int(pid_match.group(1))))
    return apps


def ancestor_pids(pid: int) -> Set[int]:
    """Parent PIDs of `pid` up to launchd (1), bounded to stop safely on cycles or errors."""
    ancestors: Set[int] = set()
    current = pid
    for _ in range(64):
        if current <= 1:
            break
        try:
            parent = int(local.output(["ps", "-o", "ppid=", "-p", str(current)]).strip())
        except (OSError, subprocess.CalledProcessError, ValueError):
            break
        if parent <= 1 or parent == current or parent in ancestors:
            break
        ancestors.add(parent)
        current = parent
    return ancestors


def open_apps() -> List[Tuple[str, str, int]]:
    """Currently open foreground apps."""
    return parse_foreground_apps(local.output(["/usr/bin/lsappinfo", "list"]))


def other_open_apps(apps: Sequence[Tuple[str, str, int]], ancestors: Set[int]) -> List[str]:
    """Foreground apps other than Finder and the terminal that launched this run."""
    return [name for name, bundle_id, pid in apps if bundle_id != "com.apple.finder" and pid not in ancestors]


def machine(root: pathlib.Path, apps: Optional[Sequence[Tuple[str, str, int]]] = None) -> Dict[str, str]:
    """As in the local full run, but without Xcode, and with the state of the battery, which can change the speed."""
    power = local.output(["pmset", "-g", "batt"]).splitlines()[0]
    if apps is None:
        apps = open_apps()
    return {
        "Commit": local.output(["git", "rev-parse", "HEAD"], root),
        "Mac": f"{local.output(['sysctl', '-n', 'hw.model'])}, {local.output(['sysctl', '-n', 'machdep.cpu.brand_string'])}",
        "Memory": f"{int(local.output(['sysctl', '-n', 'hw.memsize'])) >> 30} GB",
        "macOS": f"{local.output(['sw_vers', '-productVersion'])} ({local.output(['sw_vers', '-buildVersion'])})",
        "Swift": local.output(["swift", "--version"]).splitlines()[0],
        "Power": "adapter" if "AC Power" in power else "battery",
        "Open apps": ", ".join(name for name, _, _ in apps) or "none",
    }


def other_changes(changed: Sequence[str]) -> List[str]:
    """Uncommitted files, without the records of earlier runs."""
    return [line for line in changed if not line[3:].startswith(f"{RECORDS}/")]


def next_record(folder: pathlib.Path, slug: str, commit: str) -> pathlib.Path:
    """A file that does not exist yet, so that no earlier result is lost."""
    number = 1
    while True:
        path = folder / f"{slug}-{commit[:7]}{'' if number == 1 else f'-{number}'}.md"
        if not path.exists():
            return path
        number += 1


def memory(text: str) -> Dict[str, str]:
    """The two values of `footprint` for one process."""
    names = {"phys_footprint": "now", "phys_footprint_peak": "at most"}
    return {names[key]: value.strip() for key, value in re.findall(r"^\s*(phys_footprint(?:_peak)?):(.*)$", text, re.MULTILINE)}


def show_memory() -> int:
    found = False
    for title, name in PROCESSES.items():
        pids = subprocess.run(["pgrep", "-x", name], capture_output=True, text=True).stdout.split()
        for pid in pids:
            values = memory(subprocess.run(["footprint", "-p", pid], capture_output=True, text=True).stdout)
            if values:
                found = True
                print(f"{title} ({pid}): " + ", ".join(f"{key} {value}" for key, value in values.items()))
    if not found:
        print("ImageViewer is not running.", file=sys.stderr)
    return 0 if found else 1


def measure(root: pathlib.Path, mac: Dict[str, str]) -> bool:
    """Runs the checks and leaves a record. Apart from `main`, so that a test needs no Mac."""
    local.VARIANTS = {"normal": []}
    run = local.Run(root)
    local.new_logs(root)
    started = time.monotonic()
    if run.build():
        for part in ["recognition", "timing", "other"]:
            run.test(part, ["normal"])
    # The launch check starts the copy with an identifier of its own, so the app in daily use keeps its saved windows and tabs (019 T164).
    shutil.rmtree(root / local.CHECK_COPY, ignore_errors=True)
    run.packaging(governance=False)
    mac["Total time"] = f"{(time.monotonic() - started) / 60:.1f} min"
    passed = all(result.ok for result in run.results)
    text = local.record(mac, run.results, run.values).split("\n", 1)[1]
    title, slug = name_of(mac["Mac"])
    path = next_record(root / RECORDS, slug, mac["Commit"])
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(f"# {title}: {'PASS' if passed else 'FAIL'}\n{text}{BY_HAND}", encoding="utf-8")
    print(f"\n{text}\nThe record is in {path.relative_to(root)}. Fill in its second part in the packaged app, dist/ImageViewer.app.")
    return passed


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("what", nargs="?", choices=["memory"])
    if parser.parse_args().what == "memory":
        return show_memory()
    root = pathlib.Path(__file__).resolve().parents[2]
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        print("This needs a Mac with Apple Silicon.", file=sys.stderr)
        return 2
    if name_of(local.output(["sysctl", "-n", "hw.model"])) is None:
        print("The limits are checked on the Mac mini (M1) or the MacBook Neo, not on this Mac.", file=sys.stderr)
        return 2
    changed = other_changes(local.changed_files(root))
    if changed:
        print("Commit or remove these changes first; the record names a commit:", *changed, sep="\n  ", file=sys.stderr)
        return 2
    apps = open_apps()
    mac = machine(root, apps)
    print(*(f"{key}: {value}" for key, value in mac.items()), sep="\n")
    if mac["Power"] != "adapter":
        print("Connect the power adapter first: a Mac on battery can be slower.", file=sys.stderr)
        return 2
    blocking = other_open_apps(apps, ancestor_pids(os.getpid()))
    if blocking:
        print(f"Close these apps first: {', '.join(blocking)}.", file=sys.stderr)
        return 2
    print("Please close other apps, and leave the Mac alone until the end.\n", flush=True)
    # Also when the connection to this Mac ends.
    local.end_cleanly()
    with local.keep_display_on():
        return 0 if measure(root, mac) else 1


if __name__ == "__main__":
    sys.exit(main())
