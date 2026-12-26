"""Tests for packaging/verify/release-check.py with a real disk image (019 T148, T164). They need `hdiutil`, so they run only on the
development Mac (T146). The start of the app is a stand-in; mac_test_launch_check.py tests the real one."""

from __future__ import annotations

import contextlib
import io
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

import release_parts as parts
import stand_ins

check = parts.load("release-check")
LAUNCH = """#!/usr/bin/env bash
echo "$1" >> "$STARTED"
xattr -r "$1" >> "$STARTED"
if [[ -n "${LEAVES:-}" ]]; then
  ln -s /bin/sleep "$(dirname "$1")/left"
  "$(dirname "$1")/left" 50 > /dev/null 2>&1 &
  echo $! > "$LEAVES"
fi
cat "$1/Contents/program" >> "$STARTED"
cp "$RECORD" "$3"
"""
RECORD = {"os_version": "27.3.1", "mac_model": "Mac17,2", "arch": "arm64", "signing_mode": "ad-hoc", "launch_method": "launch_services_open_a", "window_onscreen": True,
          "picture_shown": True, "clean_end": True, "bookmark_persists_across_updates": False, "status": "pass"}


class Terminal(io.StringIO):
    def isatty(self) -> bool:
        return True


class Waiting(Terminal):
    """A person who takes a moment, in which something happens."""

    def __init__(self, meanwhile) -> None:
        super().__init__("yes\n")
        self.meanwhile = meanwhile

    def readline(self, *size: int) -> str:
        self.meanwhile()
        return super().readline(*size)


class ReleaseCheckTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        folder = tempfile.TemporaryDirectory()
        cls.addClassCleanup(folder.cleanup)
        cls.images = pathlib.Path(folder.name).resolve()
        for name, extra in (("good", False), ("other", True), ("link", False), ("inside", False)):
            app = cls.images / name / "ImageViewer.app/Contents"
            app.mkdir(parents=True)
            (app / "program").write_text("the program\n", encoding="utf-8")
            if extra:
                (cls.images / name / "Another.app").mkdir()
            if name == "link":
                shutil.move(str(cls.images / name / "ImageViewer.app"), str(cls.images / "elsewhere.app"))
                (cls.images / name / "ImageViewer.app").symlink_to(cls.images / "elsewhere.app")
            if name == "inside":
                # Python follows the link when it removes a folder that cannot be written.
                (cls.images / "outside").write_text("1", encoding="utf-8")
                (cls.images / "outside").chmod(0o600)
                (app / "locked").mkdir()
                (app / "locked/link").symlink_to(cls.images / "outside")
                (app / "locked").chmod(0o500)
                cls.addClassCleanup((app / "locked").chmod, 0o700)
            subprocess.run(["hdiutil", "create", "-quiet", "-srcfolder", str(cls.images / name), "-volname", "T", str(cls.images / f"{name}.dmg")], check=True)
            # As a browser marks a download.
            subprocess.run(["xattr", "-w", "com.apple.quarantine", "0083;676d0000;Safari;", str(cls.images / f"{name}.dmg")], check=True)

    def setUp(self) -> None:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = pathlib.Path(folder.name).resolve()
        self.project = stand_ins.Project(self.folder)
        self.commit = self.project.commit({"packaging/verify/launch-check.sh": LAUNCH,
                                           "packaging/verify/assert-macos-bundle.sh": 'cat "$1/Contents/program" > "$BUNDLE"\nexit "${BUNDLE_CHECK_ENDS:-0}"\n'})
        self.started, self.record = self.folder / "started", self.folder / "record"
        self.record.write_text(json.dumps(RECORD), encoding="utf-8")
        self.files = self.folder / "files"
        self.release()

    def release(self, image: str = "good", **changes: str) -> None:
        shutil.rmtree(self.files, ignore_errors=True)
        self.files.mkdir()
        subprocess.run(["cp", str(self.images / f"{image}.dmg"), str(self.files / parts.IMAGE)], check=True)
        build = {"tag": "v1.2.3", "version": "1.2.3", "commit": self.commit, "macos": "27.3", "xcode": "27.3 (27C47)", "swift": "6.4.4", "mac_model": "Mac17,2",
                 "image_sha256": parts.sha256(self.files / parts.IMAGE), **changes}
        (self.files / parts.BUILD).write_text(json.dumps(build), encoding="utf-8")
        (self.files / parts.SUMS).write_text("".join(f"{parts.sha256(self.files / name)}  {name}\n" for name in (parts.IMAGE, parts.BUILD)), encoding="utf-8")

    def run_command(self, answer: str = "yes\n", terminal: bool = True, model: str = "Mac17,2", program: str = "/nobody has this", stdin: object = None,
                    **environment: str) -> tuple:
        out = Terminal() if terminal else io.StringIO()
        real = check.local.output
        with contextlib.ExitStack() as stack:
            for patch in (mock.patch.object(check, "__file__", str(self.project.root / "packaging/verify/release-check.py")), mock.patch.object(check, "PROGRAM", program.encode()),
                          mock.patch.object(check.local, "output", lambda command, *rest: model if command[0] == "sysctl" else real(command, *rest)),
                          mock.patch.object(check.local, "end_cleanly"), mock.patch.object(sys, "argv", ["release-check.py", str(self.files)]),
                          mock.patch.object(sys, "stdin", stdin or Terminal(answer) if terminal else io.StringIO(answer)), mock.patch.object(tempfile, "tempdir", str(self.folder)),
                          mock.patch.dict(os.environ, {**self.project.environment, "STARTED": str(self.started), "RECORD": str(self.record),
                                                       "BUNDLE": str(self.folder / "bundle"), **environment}),
                          contextlib.redirect_stdout(out), contextlib.redirect_stderr(out)):
                stack.enter_context(patch)
            code = check.main()
        self.assertEqual(list(self.folder.glob("imageviewer-release-check-*")), [])
        self.assertNotIn(str(self.folder), subprocess.run(["mount"], capture_output=True, text=True).stdout)
        return code, out.getvalue()

    def refuses(self, reason: str, **values: object) -> None:
        code, text = self.run_command(**values)
        self.assertEqual(code, 1, text)
        self.assertIn(f"REFUSED: {reason}", text)
        self.assertFalse(self.started.exists(), text)
        self.assertEqual(list(self.files.glob("launch-*")), [])

    def test_writes_the_record_of_this_mac(self) -> None:
        for model, name in (("Mac17,2", "macbook-pro-m5"), ("Macmini9,1", "mac-mini-m1"), ("Mac17,5", "macbook-neo")):
            self.started.unlink(missing_ok=True)
            self.record.write_text(json.dumps({**RECORD, "mac_model": model}), encoding="utf-8")
            code, text = self.run_command(model=model)
            self.assertEqual(code, 0, text)
            record = json.loads((self.files / f"launch-verification-{name}.json").read_text(encoding="utf-8"))
            build = json.loads((self.files / parts.BUILD).read_text(encoding="utf-8"))
            self.assertEqual(parts.release_problems(record, build), [])
            started = self.started.read_text(encoding="utf-8")
            self.assertIn("the program", started)
            # macOS would stop and ask with it.
            self.assertNotIn("com.apple.quarantine", started)
        # The download itself keeps its mark.
        shown = subprocess.run(["xattr", str(self.files / parts.IMAGE)], capture_output=True, text=True).stdout
        self.assertIn("com.apple.quarantine", shown)

    def test_a_failed_check_is_kept_and_not_replaced(self) -> None:
        self.record.write_text(json.dumps({**RECORD, "picture_shown": False}), encoding="utf-8")
        code, text = self.run_command()
        self.assertEqual(code, 1, text)
        path = self.files / "launch-verification-macbook-pro-m5.json"
        self.assertEqual(json.loads(path.read_text(encoding="utf-8"))["status"], "fail")
        self.record.write_text(json.dumps(RECORD), encoding="utf-8")
        code, text = self.run_command()
        self.assertEqual(code, 1, text)
        self.assertIn("exists already", text)

    def test_no_record_and_a_damaged_one_are_no_success(self) -> None:
        for content in ("", "[]", '{"status": "pass"}'):
            self.record.write_text(content, encoding="utf-8")
            code, text = self.run_command()
            self.assertEqual(code, 1, text)
            for path in self.files.glob("launch-*"):
                self.assertEqual(json.loads(path.read_text(encoding="utf-8"))["status"], "fail")
                path.unlink()

    def test_starts_nothing_without_the_yes_of_a_person(self) -> None:
        for answer in ("", "\n", "y\n", "no\n", "yes please\n"):
            self.refuses("nothing was started", answer=answer)
        self.refuses("run this in a terminal", terminal=False)

    def test_another_program_that_names_the_app_is_not_the_app(self) -> None:
        with subprocess.Popen(["/bin/sh", "-c", "sleep 50; exit", "/Contents/MacOS/StandInForTheApp"], start_new_session=True) as running:
            try:
                code, text = self.run_command(program="/Contents/MacOS/StandInForTheApp")
            finally:
                check.local.stop(running)
        self.assertEqual(code, 0, text)

    def test_refuses_while_the_app_is_open(self) -> None:
        program = self.folder / "Some.app/Contents/MacOS/StandInForTheApp"
        program.parent.mkdir(parents=True)
        program.symlink_to("/bin/sleep")
        with subprocess.Popen([str(program), "50"]) as running:
            try:
                self.refuses("ImageViewer is open", program="/Contents/MacOS/StandInForTheApp")
            finally:
                running.kill()

    def test_refuses_files_that_are_not_those_of_the_release(self) -> None:
        with (self.files / parts.IMAGE).open("ab") as image:
            image.write(b"x")
        self.refuses("the files do not have the checksums")
        self.release(image_sha256="a" * 64)
        self.refuses(f"{parts.IMAGE} is not the file")
        for changes in ({"tag": "v9.9.9"}, {"commit": "main"}, {"more": "a"}):
            self.release(**changes)
            self.refuses(parts.BUILD)
        for name in (parts.IMAGE, parts.SUMS, parts.BUILD):
            self.release()
            (self.files / name).unlink()
            self.refuses(f"{name} is missing")
        for image in ("other", "link"):
            self.release(image=image)
            self.refuses(f"{parts.IMAGE} holds something else than the app")

        self.release(image="inside")
        self.refuses(f"the app in {parts.IMAGE} holds a link")
        self.assertEqual((self.images / "outside").stat().st_mode & 0o777, 0o600)

    def test_writes_no_record_behind_a_link(self) -> None:
        elsewhere = self.folder / "elsewhere.json"
        path = self.files / "launch-verification-macbook-pro-m5.json"
        path.symlink_to(elsewhere)
        code, text = self.run_command()
        self.assertEqual((code, self.started.exists(), elsewhere.exists()), (1, False, False), text)
        self.assertIn("exists already", text)

    def test_starts_the_image_that_was_compared(self) -> None:
        def exchange() -> None:
            shutil.copyfile(self.images / "other.dmg", self.files / parts.IMAGE)

        before = parts.sha256(self.files / parts.IMAGE)
        code, text = self.run_command(stdin=Waiting(exchange))
        self.assertEqual(code, 0, text)
        self.assertNotEqual(parts.sha256(self.files / parts.IMAGE), before)
        self.assertEqual(json.loads((self.files / "launch-verification-macbook-pro-m5.json").read_text(encoding="utf-8"))["image_sha256"], before)

    def test_checks_the_bundle_before_the_start(self) -> None:
        code, text = self.run_command(BUNDLE_CHECK_ENDS="1")
        self.assertEqual((code, self.started.exists(), list(self.files.glob("launch-*"))), (1, False, []), text)
        self.assertEqual((self.folder / "bundle").read_text(encoding="utf-8"), "the program\n")

    def test_looks_again_for_the_open_app_and_leaves_nothing(self) -> None:
        with mock.patch.object(check, "need_closed_app", side_effect=[None, parts.Refused("ImageViewer is open")]):
            self.refuses("ImageViewer is open")
        code, text = self.run_command(LEAVES=str(self.folder / "left"))
        self.assertEqual(code, 0, text)
        with self.assertRaises(ProcessLookupError):
            for _ in range(20):
                os.kill(int((self.folder / "left").read_text(encoding="utf-8")), 0)
                time.sleep(0.1)

    def test_refuses_another_commit_and_another_mac(self) -> None:
        self.refuses("releases are not checked on this Mac", model="Mac17,3")
        self.project.commit({"source": "two\n"})
        self.refuses("check out v1.2.3")
        self.project.git("checkout", "--quiet", self.commit)
        (self.project.root / "source").write_text("changed", encoding="utf-8")
        self.refuses("check out v1.2.3")


if __name__ == "__main__":
    unittest.main()
