"""The real packaging and the real check of the bundle, with two small programs in place of the app and its helper (019 T165).
They need `clang`, `strip`, `codesign`, and `hdiutil`, so these tests run only on the development Mac (T146)."""

from __future__ import annotations

import os
import pathlib
import shutil
import subprocess
import tempfile
import unittest
from unittest import mock

ROOT = pathlib.Path(__file__).resolve().parents[2]
APP, HELPER = "Contents/MacOS/ImageViewerMacApp", "Contents/XPCServices/DecoderService.xpc/Contents/MacOS/ImageViewerDecoderService"
READER = "Contents/XPCServices/FileReaderService.xpc/Contents/MacOS/ImageViewerFileReaderService"
# In place of `swift build`: programs with debug information, as the real ones have it.
SWIFT = """#!/bin/bash
set -e
case " $* " in *" --show-bin-path "*) echo "$PWD/built"; exit 0 ;; esac
mkdir -p built
echo 'int a_function_of_the_app(void) { return 0; } int main(void) { return a_function_of_the_app(); }' > built/a.c
clang -arch arm64 -g -c built/a.c -o built/a.o
for name in ImageViewerMacApp ImageViewerDecoderService ImageViewerFileReaderService; do clang -arch arm64 -g built/a.o -o "built/$name"; done
"""


def small_project(folder: pathlib.Path) -> pathlib.Path:
    """What the packaging needs of this project, and a `swift` that builds the small programs."""
    root = folder / "project"
    shutil.copytree(ROOT / "packaging", root / "packaging", ignore=shutil.ignore_patterns("__pycache__"))
    for language in ("ko.lproj", "en.lproj"):
        shutil.copytree(ROOT / "Sources/ImageViewerMacApp/Resources" / language, root / "Sources/ImageViewerMacApp/Resources" / language)
    programs = folder / "programs"
    programs.mkdir()
    (programs / "swift").write_text(SWIFT, encoding="utf-8")
    (programs / "swift").chmod(0o755)
    return root


class BundleTests(unittest.TestCase):
    def setUp(self) -> None:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = pathlib.Path(folder.name).resolve()
        self.root = small_project(self.folder)
        self.app = self.root / "dist/ImageViewer.app"

    def run_there(self, *command: object) -> subprocess.CompletedProcess:
        environment = {**os.environ, "PATH": f"{self.folder}/programs:{os.environ['PATH']}"}
        return subprocess.run([str(part) for part in command], cwd=self.root, env=environment, capture_output=True, text=True, errors="replace")

    def check(self) -> subprocess.CompletedProcess:
        return self.run_there("bash", "packaging/verify/assert-macos-bundle.sh", self.app)

    def sign(self) -> None:
        for bundle, name in (
            (self.app / "Contents/XPCServices/DecoderService.xpc", "DecoderService"),
            (self.app / "Contents/XPCServices/FileReaderService.xpc", "FileReaderService"),
            (self.app, "ImageViewer"),
        ):
            result = self.run_there("codesign", "--force", "--options", "runtime", "--sign", "-", "--entitlements", f"packaging/macos/{name}.entitlements", bundle)
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_the_packaged_programs_hold_no_path_of_this_mac(self) -> None:
        result = self.run_there("bash", "packaging/macos/package-macos.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        for name in (APP, HELPER, READER):
            built = (self.root / "built" / pathlib.Path(name).name).read_bytes()
            packaged = (self.app / name).read_bytes()
            # Without this the test would prove nothing.
            self.assertIn(os.fsencode(self.folder), built)
            self.assertNotIn(os.fsencode(self.folder), packaged)
            # A crash report still names the functions.
            self.assertIn(b"a_function_of_the_app", packaged)
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_refuses_a_bundle_with_a_path_of_the_mac_that_built_it(self) -> None:
        result = self.run_there("bash", "packaging/macos/package-macos.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        note = self.app / "Contents/Resources/note"
        for text in ("/Users/someone/project", "/private/var/folders/aa/bb/T/project", "/var/folders/aa", "/private/tmp/project", f"{self.root}/a.o", f"{pathlib.Path.home()}/a"):
            note.write_bytes(b"\0a" + os.fsencode(text) + b"\0")
            self.sign()
            # Without the correction, this setting would make every search end without a result.
            with mock.patch.dict(os.environ, {"GREP_OPTIONS": "--exclude=*"}):
                result = self.check()
            self.assertNotEqual(result.returncode, 0, text)
            self.assertIn("Contents/Resources/note", result.stderr)
            # The message can go into a public record.
            self.assertNotIn(str(pathlib.Path.home()), result.stderr)
        note.unlink()
        for name in (APP, HELPER, READER):
            shutil.copy(self.root / "built" / pathlib.Path(name).name, self.app / name)
            self.sign()
            self.assertNotEqual(self.check().returncode, 0, name)

    def test_refuses_bad_file_reader_service(self) -> None:
        result = self.run_there("bash", "packaging/macos/package-macos.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        reader_xpc = self.app / "Contents/XPCServices/FileReaderService.xpc"
        reader_plist = reader_xpc / "Contents/Info.plist"
        original_plist = reader_plist.read_text(encoding="utf-8")

        # Wrong LSMinimumSystemVersion
        reader_plist.write_text(original_plist.replace("27.3", "27.2"), encoding="utf-8")
        self.sign()
        self.assertNotEqual(self.check().returncode, 0)
        reader_plist.write_text(original_plist, encoding="utf-8")

        # Forbidden entitlement on FileReaderService.xpc
        bad_ent = self.root / "bad.entitlements"
        bad_ent.write_text(
            '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>'
            '<key>com.apple.security.app-sandbox</key><true/>'
            '<key>com.apple.security.files.user-selected.read-write</key><true/>'
            '</dict></plist>',
            encoding="utf-8",
        )
        res = self.run_there("codesign", "--force", "--options", "runtime", "--sign", "-", "--entitlements", bad_ent, reader_xpc)
        self.assertEqual(res.returncode, 0, res.stderr)
        res = self.run_there("codesign", "--force", "--options", "runtime", "--sign", "-", "--entitlements", "packaging/macos/ImageViewer.entitlements", self.app)
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertNotEqual(self.check().returncode, 0)

        # Missing FileReaderService.xpc
        shutil.rmtree(reader_xpc)
        res = self.run_there("codesign", "--force", "--options", "runtime", "--sign", "-", "--entitlements", "packaging/macos/ImageViewer.entitlements", self.app)
        self.assertEqual(res.returncode, 0, res.stderr)
        self.assertNotEqual(self.check().returncode, 0)


if __name__ == "__main__":
    unittest.main()
