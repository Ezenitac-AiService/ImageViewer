#!/usr/bin/env python3
"""Checks the files of a draft release on one of the two checked Macs, and writes the record of this Mac (019 T148, T164).

    python3 packaging/verify/release-check.py <folder>

The folder holds the files of the draft, or dist/release-try. Run it from the checked-out commit of the tag, in a terminal; over SSH
with `ssh -t`. It needs no login. The checksums come from the same draft as the image, so they prove only that these files belong together. It starts the released app itself, not a copy with another identifier, and that can lose the saved
windows and tabs of the app in daily use. So it asks first in a terminal, and only a person
may answer, never a script or an agent.
"""

from __future__ import annotations

import argparse
import contextlib
import json
import os
import pathlib
import platform
import subprocess
import sys
import tempfile
from typing import Iterator

import release_parts as parts
from release_parts import BUILD, IMAGE, SUMS, Refused

local = parts.load("local-check")

APP, PROGRAM = "ImageViewer.app", b"/Contents/MacOS/ImageViewerMacApp"
QUESTION = """
이 확인은 체크섬을 비교한 앱의 임시 복사본을 다운로드 표시 없이 엽니다. 그래서 첫 실행 경고는 확인하지 않습니다. 이 Mac에서 쓰던 ImageViewer의 저장된 창과 탭을 잃을 수 있고, 끝난 뒤에는 확인에 쓴 창이 저장될 수 있습니다.
This starts a temporary copy of the released app, whose checksum was compared, without the mark of a download. So it does not check the
warning at the first opening. The saved windows and tabs of ImageViewer on this Mac can be lost, and the window of the check can be
saved in their place.

계속하려면 yes를 입력하세요 / Type yes to go on: """


def need_closed_app() -> None:
    # Only the name of the program. Others can have it among their arguments.
    if any(line.strip().endswith(PROGRAM) for line in local.programs("comm=").split(b"\n")):
        raise Refused("ImageViewer is open; quit it with ⌘Q first")


def need_yes() -> None:
    """From a person. Without a terminal nobody can have read the question."""
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        raise Refused("run this in a terminal, because it asks a question first; over SSH use `ssh -t`")
    try:
        answer = input(QUESTION)
    except EOFError:
        answer = ""
    if answer.strip().lower() != "yes":
        raise Refused("nothing was started, because the answer was not yes")


@contextlib.contextmanager
def app_of(image: pathlib.Path) -> Iterator[pathlib.Path]:
    """The app of the image, beside it."""
    folder = image.parent
    mounted = folder / "mounted"
    mounted.mkdir()
    subprocess.run(["hdiutil", "attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", str(mounted), str(image)],
                   check=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, start_new_session=True)
    try:
        if [path.name for path in mounted.iterdir() if not path.name.startswith(".")] != [APP] or (mounted / APP).is_symlink():
            raise Refused(f"{IMAGE} holds something else than the app")
        # The app has none. Python can follow one when it removes the copy, and change the rights of a file outside.
        if any(os.path.islink(os.path.join(place, name)) for place, folders, files in os.walk(mounted / APP) for name in folders + files):
            raise Refused(f"the app in {IMAGE} holds a link")
        subprocess.run(["cp", "-R", str(mounted / APP), str(folder / APP)], check=True)
    finally:
        subprocess.run(["hdiutil", "detach", "-force", str(mounted)], check=True, stdout=subprocess.DEVNULL, start_new_session=True)
    try:
        yield folder / APP
    finally:
        local.stop_below(folder)


def check(root: pathlib.Path, folder: pathlib.Path) -> bool:
    with tempfile.TemporaryDirectory(prefix="imageviewer-release-check-") as name:
        # Only this copy is compared and started, so a file exchanged in the folder while the question waits changes nothing. It has the content alone and not
        # the mark of a download. With it macOS would ask a person first, or start the app at another place. The maintainer tries the first
        # opening by hand.
        copy = pathlib.Path(name).resolve()
        for file in (IMAGE, SUMS, BUILD):
            if (folder / file).is_file():
                # Every tool of macOS that copies files, also `shutil`, would bring the mark along.
                (copy / file).write_bytes((folder / file).read_bytes())
        return check_copy(root, folder, copy)


def check_copy(root: pathlib.Path, folder: pathlib.Path, copy: pathlib.Path) -> bool:
    build = parts.files_of_release(copy)
    if local.output(["git", "rev-parse", "HEAD"], root) != build["commit"] or local.changed_files(root):
        raise Refused(f"check out {build['tag'] or build['commit'][:12]} without changes first, because the check has to be the one of this release")
    model = local.output(["sysctl", "-n", "hw.model"])
    if model not in parts.CHECKED_MACS:
        raise Refused("releases are not checked on this Mac")
    path = folder / parts.CHECKED_MACS[model][1]
    if path.exists() or path.is_symlink():
        # It may say that the check has failed.
        raise Refused(f"{path.name} exists already; look at it, and move it away for another check")
    need_closed_app()
    need_yes()
    with app_of(copy / IMAGE) as app:
        subprocess.run(["bash", "packaging/verify/assert-macos-bundle.sh", str(app)], cwd=root, check=True)
        need_closed_app()
        started = app.parent / "launch.json"
        subprocess.run(["bash", "packaging/verify/launch-check.sh", str(app), "packaging/verify/reference.png", str(started)],
                       cwd=root, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
        record = parts.read_json(started)
    if not isinstance(record, dict):
        raise Refused("the launch check left no record")
    record.update({name: build[name] for name in ("tag", "commit", "image_sha256")})
    problems = parts.release_problems(record, build)
    if problems:
        record["status"] = "fail"
    path.write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(record, indent=2))
    for problem in problems:
        print(f"FAIL: {problem}", file=sys.stderr)
    print(f"\n{'PASS' if not problems else 'FAIL'}: the record of this Mac is {path}")
    return not problems


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folder", type=pathlib.Path)
    folder = parser.parse_args().folder.expanduser().resolve()
    local.clean_environment()
    local.end_cleanly()
    try:
        if platform.system() != "Darwin" or platform.machine() != "arm64":
            raise Refused("this needs a Mac with Apple Silicon")
        return 0 if check(pathlib.Path(__file__).resolve().parents[2], folder) else 1
    except Refused as error:
        print(f"REFUSED: {error}", file=sys.stderr)
    except (OSError, subprocess.CalledProcessError) as error:
        print(f"FAIL: {local.harmless(str(error))}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
