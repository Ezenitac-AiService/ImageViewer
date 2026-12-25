"""The copy of the app that the launch check starts (019 T159). Needs `codesign` and `plutil`, so it runs only on a Mac (T146)."""

from __future__ import annotations

import os
import pathlib
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from unittest import mock

FOLDER = pathlib.Path(__file__).resolve().parent
MACOS = FOLDER.parent / "macos"
SCRIPT = FOLDER / "check-copy.sh"


def run(*command: object, ok: bool = True) -> subprocess.CompletedProcess:
    result = subprocess.run([str(part) for part in command], capture_output=True)
    if ok and result.returncode != 0:
        raise AssertionError(result.stderr.decode())
    return result


def rights(bundle: pathlib.Path) -> dict:
    return plistlib.loads(run("codesign", "-d", "--entitlements", "-", "--xml", bundle).stdout)


def files(folder: pathlib.Path) -> dict:
    return {str(path.relative_to(folder)): path.read_bytes() for path in sorted(folder.rglob("*")) if path.is_file()}


class CheckCopyTests(unittest.TestCase):
    def setUp(self) -> None:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        # As `package-macos.sh` makes it, with a small program of macOS in place of the app and of its helper.
        self.app = pathlib.Path(folder.name) / "ImageViewer.app"
        self.copy = pathlib.Path(folder.name) / "ImageViewer Check.app"
        self.helper = "Contents/XPCServices/DecoderService.xpc"
        for bundle, template, program, name in [(self.app / self.helper, "DecoderService.Info.plist.in", "ImageViewerDecoderService", "DecoderService"),
                                                (self.app, "Info.plist.in", "ImageViewerMacApp", "ImageViewer")]:
            (bundle / "Contents/MacOS").mkdir(parents=True)
            shutil.copy("/usr/bin/true", bundle / "Contents/MacOS" / program)
            text = (MACOS / template).read_text(encoding="utf-8").replace("@SHORT_VERSION@", "1.2.3").replace("@BUILD_VERSION@", "1.2.301")
            (bundle / "Contents/Info.plist").write_text(text, encoding="utf-8")
            run("codesign", "--force", "--options", "runtime", "--sign", "-", "--entitlements", MACOS / f"{name}.entitlements", bundle)
        self.before = files(self.app)

    def test_the_copy_differs_only_in_its_name_and_identifier(self) -> None:
        run("bash", SCRIPT, self.app, self.copy)
        run("codesign", "--verify", "--deep", "--strict", self.copy)
        old, new = [plistlib.loads((app / "Contents/Info.plist").read_bytes()) for app in (self.app, self.copy)]
        self.assertEqual({key for key in {*old, *new} if old.get(key) != new.get(key)}, {"CFBundleIdentifier", "CFBundleName"})
        self.assertEqual(new["CFBundleIdentifier"], old["CFBundleIdentifier"] + ".check")
        self.assertIn("Identifier=com.ezenitac.imageviewer.check\n", run("codesign", "-dvv", self.copy).stderr.decode())
        self.assertIn("runtime", run("codesign", "-dvv", self.copy).stderr.decode())
        self.assertEqual(rights(self.copy), rights(self.app))
        self.assertTrue(rights(self.copy)["com.apple.security.app-sandbox"])
        changed = {name for name, data in files(self.copy).items() if self.before.get(name) != data}
        self.assertEqual(changed, {"Contents/Info.plist", "Contents/MacOS/ImageViewerMacApp"})

    def test_the_app_itself_does_not_change(self) -> None:
        run("bash", SCRIPT, self.app, self.copy)
        self.assertEqual(files(self.app), self.before)
        run("codesign", "--verify", "--deep", "--strict", self.app)

    def test_refuses_to_write_over_something(self) -> None:
        for target in (self.app, self.copy):
            target.mkdir(exist_ok=True)
            self.assertNotEqual(run("bash", SCRIPT, self.app, target, ok=False).returncode, 0)
        self.assertEqual(files(self.app), self.before)

    def test_refuses_an_app_with_a_broken_signature(self) -> None:
        """Signing the copy again would hide it."""
        with (self.app / "Contents/Info.plist").open("a", encoding="utf-8") as plist:
            plist.write("<!-- changed -->\n")
        self.assertNotEqual(run("bash", SCRIPT, self.app, self.copy, ok=False).returncode, 0)
        self.assertFalse(self.copy.exists())

    def test_refuses_an_app_without_entitlements(self) -> None:
        run("codesign", "--force", "--sign", "-", self.app)
        self.assertNotEqual(run("bash", SCRIPT, self.app, self.copy, ok=False).returncode, 0)
        self.assertFalse(self.copy.exists())

    def test_a_copy_that_cannot_be_signed_does_not_stay(self) -> None:
        """Its signature would still have the identifier of the app in daily use."""
        programs = self.app.parent / "programs"
        programs.mkdir()
        (programs / "codesign").write_text('#!/bin/sh\ncase " $* " in *" --force "*) exit 1 ;; esac\nexec /usr/bin/codesign "$@"\n', encoding="utf-8")
        (programs / "codesign").chmod(0o755)
        with mock.patch.dict(os.environ, {"PATH": f"{programs}:{os.environ['PATH']}"}):
            self.assertNotEqual(run("bash", SCRIPT, self.app, self.copy, ok=False).returncode, 0)
        self.assertFalse(self.copy.exists())


if __name__ == "__main__":
    unittest.main()
