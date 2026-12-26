"""What release-build.py, release-check.py, and render-release-notes.py share (019 T148)."""

from __future__ import annotations

import hashlib
import importlib.util
import json
import pathlib
import re
import sys
from typing import Dict, List

IMAGE, SUMS, BUILD = "ImageViewer-macos-arm64.dmg", "SHA256SUMS.txt", "build-record.json"
# The Macs on which a release can be checked (Constitution "Target Devices"), and the name of the record of each.
CHECKED_MACS = {"Mac17,2": ("MacBook Pro 14-inch (M5)", "launch-verification-macbook-pro-m5.json"),
                "Macmini9,1": ("Mac mini (M1)", "launch-verification-mac-mini-m1.json"),
                "Mac17,5": ("MacBook Neo", "launch-verification-macbook-neo.json")}
# No release waits for this one, because it is often taken along (019 T175). When it was not checked, a person has to say so (019 T176).
NOT_REQUIRED = "Mac17,5"
VERSION = r"[0-9]+\.[0-9]+\.[0-9]+(?:-(?:alpha|beta|rc)\.[0-9]+)?"
MACOS = r"[0-9]+(?:\.[0-9]+){1,2}"
# Everything that goes into a public release has one of these forms, and nothing else goes there. An empty tag stands for a trial.
BUILD_FIELDS = {"tag": rf"(?:v{VERSION})?", "version": VERSION, "commit": "[0-9a-f]{40}", "macos": MACOS, "xcode": r"[0-9.]+ \([0-9A-Za-z]+\)",
                "swift": r"[0-9.]+", "mac_model": r"Mac[0-9]+,[0-9]+", "image_sha256": "[0-9a-f]{64}"}
LAUNCH_FIELDS = {"os_version": MACOS, "mac_model": r"Mac(?:mini)?[0-9]+,[0-9]+", "arch": "arm64", "signing_mode": "ad-hoc|developer-id",
                 "launch_method": "launch_services_open_a", "status": "pass|fail"}
LAUNCH_ANSWERS = ("window_onscreen", "picture_shown", "clean_end", "bookmark_persists_across_updates")
# What a check has to prove (Constitution "Launch Verification Gate").
PROVEN = ("window_onscreen", "picture_shown", "clean_end")


class Refused(Exception):
    """Why nothing is built, uploaded, or checked."""


def load(name: str):
    """A command beside this file, whose name has a hyphen."""
    path = pathlib.Path(__file__).with_name(f"{name}.py")
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def sha256(path: pathlib.Path) -> str:
    with path.open("rb") as file:
        found = hashlib.sha256()
        for part in iter(lambda: file.read(1 << 20), b""):
            found.update(part)
    return found.hexdigest()


def wrong_fields(found: object, texts: Dict[str, str], answers: tuple = ()) -> List[str]:
    """The names of the fields that are missing, have another form, or are not known."""
    if not isinstance(found, dict):
        return ["everything"]
    wrong = [name for name, form in texts.items() if not isinstance(found.get(name), str) or not re.fullmatch(form, found[name], re.ASCII)]
    wrong += [name for name in answers if not isinstance(found.get(name), bool)]
    return wrong + (["a field that is not known"] if set(found) - set(texts) - set(answers) else [])


def once(pairs: List[tuple]) -> dict:
    """Python would take the last value of a name that stands twice, and the first one would go into the release unseen."""
    if len(dict(pairs)) != len(pairs):
        raise ValueError("a name stands twice")
    return dict(pairs)


def read_json(path: pathlib.Path) -> object:
    try:
        return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=once)
    except (OSError, ValueError, RecursionError) as error:
        raise Refused(f"{ascii(path.name)[1:-1]} cannot be read: {type(error).__name__}")


def checked_build(found: object) -> Dict[str, str]:
    wrong = wrong_fields(found, BUILD_FIELDS)
    if wrong:
        raise Refused(f"{BUILD} is damaged: {', '.join(wrong)}")
    if found["tag"] not in ("", f"v{found['version']}"):
        raise Refused(f"{BUILD} has a tag of another version")
    return found


def files_of_release(folder: pathlib.Path) -> Dict[str, str]:
    """The build record, after a comparison of all three files with each other."""
    for name in (IMAGE, SUMS, BUILD):
        if not (folder / name).is_file():
            raise Refused(f"{name} is missing")
    expected = "".join(f"{sha256(folder / name)}  {name}\n" for name in (IMAGE, BUILD))
    if (folder / SUMS).read_text(encoding="utf-8", errors="replace") != expected:
        raise Refused(f"the files do not have the checksums of {SUMS}")
    build = checked_build(read_json(folder / BUILD))
    if build["image_sha256"] != sha256(folder / IMAGE):
        raise Refused(f"{IMAGE} is not the file of {BUILD}")
    return build


def launch_problems(record: object) -> List[str]:
    """Why this record does not prove the launch. Empty when it does."""
    release = {name: BUILD_FIELDS[name] for name in ("tag", "commit", "image_sha256") if isinstance(record, dict) and name in record}
    wrong = wrong_fields(record, {**LAUNCH_FIELDS, **release}, LAUNCH_ANSWERS)
    if wrong:
        return [f"damaged: {', '.join(wrong)}"]
    return [f"{name} is not true" for name in PROVEN if record[name] is not True] + ([] if record["status"] == "pass" else ["the status is fail"])


def release_problems(record: object, build: Dict[str, str]) -> List[str]:
    """The same for a record that goes into the release of this build."""
    problems = launch_problems(record)
    if isinstance(record, dict):
        problems += [f"it has another {name}" for name in ("tag", "commit", "image_sha256") if record.get(name) != build[name]]
        if record.get("mac_model") not in CHECKED_MACS:
            problems.append("it is not from a Mac on which releases are checked")
    return problems
