"""The launch check of limits-check.py starts a copy, never the app in daily use (019 T164). The copy needs a signature, so these tests run
only on the development Mac (T146)."""

from __future__ import annotations

import os
import pathlib
import subprocess
import tempfile
import unittest
from unittest import mock

import release_parts as parts
import stand_ins

ROOT = pathlib.Path(__file__).resolve().parents[2]
limits = parts.load("limits-check")
# A small signed app in place of the real packaging.
PACKAGE = """#!/usr/bin/env bash
set -e
app=dist/ImageViewer.app/Contents
rm -rf dist/ImageViewer.app
mkdir -p "$app/MacOS"
cp /usr/bin/true "$app/MacOS/ImageViewerMacApp"
sed -e 's/@SHORT_VERSION@/1.2.3/' -e 's/@BUILD_VERSION@/1.2.301/' packaging/macos/Info.plist.in > "$app/Info.plist"
codesign --force --options runtime --sign - --entitlements packaging/macos/ImageViewer.entitlements dist/ImageViewer.app
"""
LAUNCH = """#!/usr/bin/env bash
echo "$1 $(plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist")" >> "$STARTED"
echo '{}' > "$3"
exit "$LAUNCH_ENDS"
"""


class LimitsLaunchTests(unittest.TestCase):
    def test_starts_only_the_copy_and_a_failed_launch_fails_the_record(self) -> None:
        with tempfile.TemporaryDirectory() as name:
            folder = pathlib.Path(name).resolve()
            project = stand_ins.Project(folder)
            real = {path: (ROOT / path).read_text(encoding="utf-8") for path in
                    ("packaging/verify/check-copy.sh", "packaging/macos/Info.plist.in", "packaging/macos/ImageViewer.entitlements")}
            commit = project.commit({**real, "packaging/macos/package-macos.sh": PACKAGE, "packaging/verify/launch-check.sh": LAUNCH})
            started = folder / "started"
            with mock.patch.dict(os.environ, {**project.environment, "STARTED": str(started), "LAUNCH_ENDS": "0"}), mock.patch("builtins.print"):
                self.assertTrue(limits.measure(project.root, {"Commit": commit, "Mac": "Macmini9,1, stand-in"}))
                # The second run finds the copy of the first one.
                os.environ["LAUNCH_ENDS"] = "1"
                self.assertFalse(limits.measure(project.root, {"Commit": commit, "Mac": "Macmini9,1, stand-in"}))
            self.assertEqual(started.read_text(encoding="utf-8").splitlines(), ["dist/ImageViewer Check.app com.ezenitac.imageviewer.check"] * 2)
            app = project.root / "dist/ImageViewer.app"
            subprocess.run(["codesign", "--verify", "--strict", str(app)], check=True)
            shown = subprocess.run(["codesign", "-dvv", str(app)], capture_output=True, text=True).stderr
            self.assertIn("Identifier=com.ezenitac.imageviewer\n", shown)
            records = sorted((project.root / limits.RECORDS).glob("*.md"), key=lambda path: len(path.name))
            self.assertEqual([path.read_text(encoding="utf-8").splitlines()[0] for path in records], ["# Mac mini (M1): PASS", "# Mac mini (M1): FAIL"])

    def test_real_caffeinate_ends_after_sigkill_via_limits_check(self) -> None:
        import signal
        import sys
        import time

        code = (
            "import importlib.util, pathlib, sys, time\n"
            f"sys.path.insert(0, {str(ROOT / 'packaging/verify')!r})\n"
            "import release_parts as parts\n"
            "limits = parts.load('limits-check')\n"
            "with limits.local.keep_display_on() as proc:\n"
            "    print(proc.pid, flush=True)\n"
            "    time.sleep(60)\n"
        )
        child = subprocess.Popen([sys.executable, "-c", code], stdout=subprocess.PIPE, text=True)
        try:
            caffeinate_pid = int(child.stdout.readline().strip())
            os.kill(caffeinate_pid, 0)
            os.kill(child.pid, signal.SIGKILL)
            child.wait(timeout=10)
            for _ in range(100):
                try:
                    os.kill(caffeinate_pid, 0)
                    time.sleep(0.05)
                except ProcessLookupError:
                    break
            else:
                os.kill(caffeinate_pid, signal.SIGKILL)
                self.fail("caffeinate did not exit after SIGKILL of watched process")
        finally:
            if child.stdout is not None:
                child.stdout.close()
            if child.poll() is None:
                child.kill()
                child.wait()


if __name__ == "__main__":
    unittest.main()
